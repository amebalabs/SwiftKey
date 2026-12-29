import Foundation
import Testing
@testable import SwiftKeyCore

/// Synthetic windows only: no test reads the windows of this Mac.
@Suite final class WindowSwitchTests {
    private typealias App = WindowSwitchApp
    private typealias Window = WindowSwitchApp.Window

    private let safari = App(pid: 10, bundleID: "com.apple.Safari", name: "Safari",
                             windows: [Window(title: "Apple — Start"), Window(title: "Release notes"),
                                       Window(title: "Old tab", isMinimized: true)])
    private let terminal = App(pid: 20, bundleID: "com.apple.Terminal", name: "Terminal",
                               windows: [Window(title: "ting — zsh"), Window(title: "")])
    private let notes = App(pid: 30, bundleID: "com.apple.Notes", name: "Notes",
                            windows: [Window(title: "Groceries")])
    private let mail = App(pid: 40, bundleID: "com.apple.mail", name: "Mail", windows: [])
    private let hung = App(pid: 50, bundleID: "com.example.hung", name: "Hung", windows: [], answered: false)

    private func list(_ apps: [App], front: [Int32], all: Set<Int32> = []) -> [OpenWindow] {
        WindowSwitch.list(apps: apps, screen: WindowSwitchScreen(frontToBack: front, withWindows: all.union(front)))
    }

    @Test func orderIsAppsFrontToBackThenHiddenAppsThenMinimizedThenOtherSpaces() {
        // Notes is hidden (no window on screen); Mail has windows only on another Space.
        let windows = list([safari, terminal, notes, mail], front: [20, 10, 20, 10], all: [30, 40])
        #expect(windows.map(\.displayTitle) == [
            "ting — zsh", "Terminal",             // Terminal is in front: its windows in AX order
            "Apple — Start", "Release notes",     // then Safari
            "Groceries",                          // then the app with no window on screen
            "Old tab",                            // then minimized windows
            "Mail — on another Space",            // then apps seen only on other Spaces
        ])
        #expect(windows.map(\.id) == ["20:0", "20:1", "10:0", "10:1", "30:0", "10:2", "40:space"])
        #expect(Set(windows.map(\.id)).count == windows.count)
    }

    @Test func untitledWindowShowsTheAppName() {
        let windows = list([terminal], front: [20])
        #expect(windows[1].title == "")
        #expect(windows[1].displayTitle == "Terminal")
        #expect(windows[1].index == 1)
        let blank = list([App(pid: 1, bundleID: nil, name: "Preview", windows: [Window(title: "  ")])], front: [1])
        #expect(blank.map(\.displayTitle) == ["Preview"])
    }

    @Test func minimizedWindowsComeAfterEveryVisibleWindow() {
        let onlyMinimized = App(pid: 60, bundleID: "com.example.min", name: "Minimized",
                                windows: [Window(title: "Down", isMinimized: true)])
        let windows = list([onlyMinimized, safari, notes], front: [10], all: [30, 60])
        // Minimized windows follow the app order: Safari has a window on screen, so it comes first.
        #expect(windows.map(\.displayTitle) == ["Apple — Start", "Release notes", "Groceries", "Old tab", "Down"])
        #expect(windows.filter(\.isMinimized).map(\.displayTitle) == ["Old tab", "Down"])
        // An app with a minimized window is not "on another Space".
        #expect(!windows.contains { $0.isOnOtherSpace })
    }

    @Test func otherSpaceRowOnlyForAnAnsweringAppWithoutVisibleWindows() {
        let windows = list([mail, hung, notes], front: [30], all: [40, 50])
        #expect(windows.map(\.displayTitle) == ["Groceries", "Mail — on another Space"])
        let row = windows[1]
        #expect(row.isOnOtherSpace)
        #expect(row.pid == 40)
        #expect(row.bundleID == "com.apple.mail")
        #expect(row.index == -1)
        // An app without any normal window anywhere (a menu bar app) gets no row.
        #expect(list([mail], front: [], all: []).isEmpty)
    }

    @Test func emptyQueryKeepsTheList() {
        let windows = list([safari, terminal], front: [10, 20])
        #expect(WindowSwitch.filter(windows, query: "") == windows)
        #expect(WindowSwitch.filter(windows, query: "  ") == windows)
    }

    @Test func filterMatchesTitlesAndAppNames() {
        let windows = list([safari, terminal, notes], front: [10, 20, 30])
        #expect(WindowSwitch.filter(windows, query: "release").map(\.displayTitle) == ["Release notes"])
        #expect(WindowSwitch.filter(windows, query: "groc").map(\.displayTitle) == ["Groceries"])
        // The app name finds every window of the app, in list order; an untitled window matches
        // by its app name only, though it shows the app name as its title.
        #expect(WindowSwitch.filter(windows, query: "terminal").map(\.id) == ["20:0", "20:1"])
        #expect(WindowSwitch.filter(windows, query: "zzzz").isEmpty)
    }

    @Test func typosAndTheWrongKeyboardLayoutWorkAsInLauncha() {
        let windows = list([safari, terminal, notes], front: [10, 20, 30])
        // "groceries" with one wrong letter.
        #expect(WindowSwitch.filter(windows, query: "grocaries").map(\.displayTitle) == ["Groceries"])
        // "safari" typed on the Russian layout.
        #expect(WindowSwitch.filter(windows, query: "ыфафкш").map(\.appName).allSatisfy { $0 == "Safari" })
        #expect(!WindowSwitch.filter(windows, query: "ыфафкш").isEmpty)
    }

    @Test func titleMatchBeatsAppNameMatchOfTheSameKind() {
        // "Notes" is the app name of the Notes window and a word of Safari's "Release notes".
        let windows = list([notes, safari], front: [30, 10])
        let found = WindowSwitch.filter(windows, query: "notes")
        // Exact app name beats a word start in a title.
        #expect(found.first?.appName == "Notes")
        // Same kind (prefix): the title match comes first even though its app is further back.
        let mailWindow = App(pid: 70, bundleID: nil, name: "Pages", windows: [Window(title: "Untitled")])
        let pagesTitle = App(pid: 80, bundleID: nil, name: "TextEdit", windows: [Window(title: "Pages draft")])
        let ranked = WindowSwitch.filter(list([mailWindow, pagesTitle], front: [70, 80]), query: "pag")
        #expect(ranked.map(\.displayTitle) == ["Pages draft", "Untitled"])
    }

    @Test func listOrderHoldsAmongEqualMatches() {
        let a = App(pid: 1, bundleID: nil, name: "Editor", windows: [Window(title: "report one"), Window(title: "report two")])
        let b = App(pid: 2, bundleID: nil, name: "Viewer", windows: [Window(title: "report three")])
        let windows = list([a, b], front: [2, 1])
        #expect(WindowSwitch.filter(windows, query: "report").map(\.displayTitle) == ["report three", "report one", "report two"])
    }

    @Test func otherSpaceRowMatchesItsAppName() {
        let windows = list([mail, notes], front: [30], all: [40])
        #expect(WindowSwitch.filter(windows, query: "mail").map(\.id) == ["40:space"])
        // The words of the row text are not a title: "space" finds nothing.
        #expect(WindowSwitch.filter(windows, query: "space").isEmpty)
    }

    @Test func initialSelectionIsThePreviousWindowOnAnEmptyQuery() {
        #expect(WindowSwitch.initialSelection(query: "", count: 5) == 1)
        #expect(WindowSwitch.initialSelection(query: "", count: 1) == 0)
        #expect(WindowSwitch.initialSelection(query: "", count: 0) == nil)
        #expect(WindowSwitch.initialSelection(query: "sa", count: 5) == 0)
        #expect(WindowSwitch.initialSelection(query: "sa", count: 0) == nil)
    }

    @Test func launchaGetsAtMostFiveBestWindowsAndNoneForAnEmptyQuery() {
        let many = App(pid: 9, bundleID: nil, name: "Docs",
                       windows: (1...8).map { Window(title: "Plan \($0)") })
        let windows = list([many], front: [9])
        #expect(WindowSwitch.launchaMatches(windows, query: "").isEmpty)
        #expect(WindowSwitch.launchaMatches(windows, query: "plan").map(\.displayTitle) == (1...5).map { "Plan \($0)" })
    }

    @Test func switchWindowSettingsSearch() {
        #expect(SettingsCatalog.search("switch window").contains { $0.page == .windows })
    }

    @Test func configKeepsTheWindowsPanelAndHotkey() throws {
        var config = LauncherConfig()
        #expect(!config.launcha.windows)
        #expect(config.windowSwitch.hotkey == nil)
        config.windowSwitch.hotkey = Hotkey(string: "ctrl+option+w")
        config.launcha.windows = true
        config.items = [.open("w", "Windows", .windows)]
        let decoded = try LauncherConfigCodec.decode(LauncherConfigCodec.encode(config))
        #expect(decoded == config)
        #expect(decoded.items.first?.action == .open(.windows))
        // A file from before Switch Window gets the defaults.
        let old = try LauncherConfigCodec.decode(Data(#"{"launcha": {"calculator": false}}"#.utf8))
        #expect(!old.launcha.windows)
        #expect(old.windowSwitch == WindowSwitchSettings())
    }

    @Test func hotkeyConflictsLikeEmojja() {
        var config = LauncherConfig()
        config.emojja.hotkey = Hotkey(string: "ctrl+option+e")
        config.windowSwitch.hotkey = Hotkey(string: "ctrl+option+e")
        #expect(HotkeyAssignments(config).issues.contains { $0.kind == .windowSwitchHotkeyConflict })
        #expect(HotkeyAssignments(config).launchers[.windowSwitch] == nil)
        config.windowSwitch.hotkey = Hotkey(string: "ctrl+option+w")
        #expect(HotkeyAssignments(config).launchers[.windowSwitch] == Hotkey(string: "ctrl+option+w"))
        #expect(AppShortcutRules.reservedProblem(for: Hotkey(string: "ctrl+option+w")!, in: config) == .windowSwitch)
        #expect(WindowShortcutRules.problem(for: Hotkey(string: "ctrl+option+w")!, command: .leftHalf, in: config) == .windowSwitch)
    }
}
