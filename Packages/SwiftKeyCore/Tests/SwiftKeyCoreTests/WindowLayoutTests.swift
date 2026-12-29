import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct WindowLayoutTests {
    private func key(_ value: String) -> Hotkey { Hotkey(string: value)! }

    private let display = LayoutDisplay(uuid: "UUID-A", name: "Studio Display", width: 2560, height: 1440)

    private func saved(_ app: String = "com.google.Chrome", title: String, index: Int) -> LayoutWindow {
        LayoutWindow(app: app, title: title, index: index, display: display,
                     frame: LayoutFrame(x: 0, y: 0, width: 0.5, height: 1))
    }

    private func layout(_ name: String, hotkey: Hotkey? = nil) -> WindowLayout {
        WindowLayout(name: name, hotkey: hotkey, windows: [saved(title: "Inbox", index: 0)])
    }

    // MARK: Fractions

    @Test func fractionsAndFramesRoundTripOnAnOffsetVisibleArea() {
        // A display left of and above the main one, with a menu bar and a Dock taken away.
        let visible = WindowRect(originX: -1920, originY: 300, width: 1920, height: 1000)
        let frame = WindowRect(originX: -1440, originY: 500, width: 960, height: 600)
        let fractions = WindowLayoutGeometry.fractions(of: frame, in: visible)
        // y is measured from the top: the window's top is 200 points below the visible top (1300).
        #expect(fractions == LayoutFrame(x: 0.25, y: 0.2, width: 0.5, height: 0.6))
        #expect(WindowLayoutGeometry.frame(for: fractions, in: visible) == frame)
    }

    @Test func fractionsOutsideZeroToOneAreKept() {
        let visible = WindowRect(originX: 0, originY: 0, width: 1000, height: 800)
        let partlyOff = WindowRect(originX: -100, originY: -80, width: 1200, height: 400)
        let fractions = WindowLayoutGeometry.fractions(of: partlyOff, in: visible)
        #expect(fractions.x == -0.1)
        #expect(fractions.y == 0.6)
        #expect(fractions.width == 1.2)
        #expect(WindowLayoutGeometry.frame(for: fractions, in: visible) == partlyOff)

        let above = LayoutFrame(x: 1.5, y: -0.25, width: 0.5, height: 0.5)
        let frame = WindowLayoutGeometry.frame(for: above, in: visible)
        #expect(frame == WindowRect(originX: 1500, originY: 600, width: 500, height: 400))
        #expect(WindowLayoutGeometry.fractions(of: frame, in: visible) == above)
    }

    @Test func sameFractionsOnAnotherDisplayScaleWithIt() {
        let laptop = WindowRect(originX: 0, originY: 0, width: 1512, height: 944)
        let fractions = LayoutFrame(x: 0.5, y: 0, width: 0.5, height: 1)
        #expect(WindowLayoutGeometry.frame(for: fractions, in: laptop)
                == WindowRect(originX: 756, originY: 0, width: 756, height: 944))
    }

    // MARK: Matching

    private func live(_ index: Int, _ title: String) -> LiveWindowInfo { LiveWindowInfo(index: index, title: title) }

    @Test func exactTitleWinsOverIndex() {
        let saved = [saved(title: "Docs", index: 0), saved(title: "Mail", index: 1)]
        let live = [live(0, "Mail"), live(1, "Docs")]
        #expect(Set(WindowLayoutMatcher.match(saved: saved, live: live).map { [$0.saved, $0.live] })
                == [[0, 1], [1, 0]])
    }

    @Test func repeatedTitlesPairInIndexOrderAndEachLiveWindowOnce() {
        let saved = [saved(title: "New Tab", index: 3), saved(title: "New Tab", index: 1)]
        let live = [live(5, "New Tab"), live(2, "New Tab"), live(0, "Other")]
        let matches = WindowLayoutMatcher.match(saved: saved, live: live)
        // Saved index 1 → live index 2, saved index 3 → live index 5; "Other" is left alone.
        #expect(matches == [LayoutMatch(saved: 1, live: 1), LayoutMatch(saved: 0, live: 0)])
    }

    @Test func emptyTitleNeverMatchesByTitle() {
        let saved = [saved(title: "", index: 1), saved(title: "Readme", index: 0)]
        let live = [live(0, ""), live(1, "Readme")]
        let matches = WindowLayoutMatcher.match(saved: saved, live: live)
        // "Readme" pairs by title; the untitled window takes what is left by index.
        #expect(matches == [LayoutMatch(saved: 1, live: 1), LayoutMatch(saved: 0, live: 0)])
    }

    @Test func threeChromeWindowsWithChangedTitlesFallBackToIndexOrder() {
        let saved = [saved(title: "GitHub", index: 2), saved(title: "Gmail", index: 0), saved(title: "Docs", index: 1)]
        let live = [live(1, "Calendar"), live(2, "Hacker News"), live(0, "YouTube")]
        let matches = WindowLayoutMatcher.match(saved: saved, live: live)
        // Ascending index on both sides: 0→0, 1→1, 2→2.
        #expect(matches == [LayoutMatch(saved: 1, live: 2), LayoutMatch(saved: 2, live: 0), LayoutMatch(saved: 0, live: 1)])
    }

    @Test func fewerLiveWindowsThanSavedLeavesTheRestUnmatched() {
        let saved = [saved(title: "A", index: 0), saved(title: "B", index: 1), saved(title: "C", index: 2)]
        let live = [live(0, "C")]
        let matches = WindowLayoutMatcher.match(saved: saved, live: live)
        #expect(matches == [LayoutMatch(saved: 2, live: 0)])
        #expect(WindowLayoutMatcher.match(saved: saved, live: []).isEmpty)
    }

    // MARK: Display choice

    private func screen(_ uuid: String, _ name: String, x: Double, width: Double = 1920, height: Double = 1080,
                        main: Bool = false) -> LayoutScreen {
        let frame = WindowRect(originX: x, originY: 0, width: width, height: height)
        return LayoutScreen(uuid: uuid, name: name, frame: frame,
                            visibleFrame: WindowRect(originX: x, originY: 0, width: width, height: height - 25), isMain: main)
    }

    @Test func displayChoiceTriesUUIDThenNameAndSizeThenMain() {
        let main = screen("MAIN", "Built-in Retina Display", x: 0, width: 1512, height: 982, main: true)
        let sameName = screen("OTHER", "Studio Display", x: 1512, width: 2560, height: 1440)
        let wrongSize = screen("THIRD", "Studio Display", x: 4072, width: 1920, height: 1080)
        let exact = screen("UUID-A", "Renamed", x: 6000)

        #expect(WindowLayoutGeometry.screen(for: display, among: [main, sameName, exact]) == 2)
        // The UUID changed (another port): the same name and size wins, not a same name of another size.
        #expect(WindowLayoutGeometry.screen(for: display, among: [main, wrongSize, sameName]) == 2)
        // Unplugged: the main display.
        #expect(WindowLayoutGeometry.screen(for: display, among: [wrongSize, main]) == 1)
        #expect(WindowLayoutGeometry.screen(for: display, among: []) == nil)
    }

    // MARK: Largest overlap

    @Test func windowBelongsToTheDisplayItOverlapsMost() {
        let left = WindowRect(originX: -1920, originY: 0, width: 1920, height: 1080)
        let right = WindowRect(originX: 0, originY: 0, width: 1512, height: 982)
        let mostlyRight = WindowRect(originX: -300, originY: 100, width: 1000, height: 500)
        let mostlyLeft = WindowRect(originX: -800, originY: 100, width: 1000, height: 500)
        #expect(WindowDisplays.indexOfLargestOverlap(mostlyRight, among: [left, right]) == 1)
        #expect(WindowDisplays.indexOfLargestOverlap(mostlyLeft, among: [left, right]) == 0)
        // Off every display: the first one, as window commands always did.
        let lost = WindowRect(originX: 9000, originY: 9000, width: 100, height: 100)
        #expect(WindowDisplays.indexOfLargestOverlap(lost, among: [left, right]) == 0)
        #expect(WindowDisplays.indexOfLargestOverlap(lost, among: []) == nil)
        #expect(WindowDisplays.overlap(left, right) == 0)
    }

    @Test func captureSavesTheDisplayOfLargestOverlapAndItsFractions() throws {
        let main = screen("MAIN", "Built-in", x: 0, width: 1000, height: 825, main: true)
        let external = screen("EXT", "External", x: 1000, width: 2000, height: 1025)
        let window = CapturedWindow(index: 1, title: "Notes", frame: WindowRect(originX: 900, originY: 0, width: 1000, height: 500))
        let saved = try #require(WindowLayoutCapture.window(app: "com.apple.Notes", window, screens: [main, external]))
        #expect(saved.display == LayoutDisplay(uuid: "EXT", name: "External", width: 2000, height: 1025))
        #expect(saved.frame == LayoutFrame(x: -0.05, y: 0.5, width: 0.5, height: 0.5))
        #expect(saved.index == 1 && saved.title == "Notes" && saved.app == "com.apple.Notes")

        let onScreen = [WindowRect(originX: 901, originY: 1, width: 1000, height: 500)]
        #expect(WindowLayoutCapture.isOnScreen(window.frame, among: onScreen))
        #expect(!WindowLayoutCapture.isOnScreen(window.frame, among: [WindowRect(originX: 0, originY: 0, width: 1000, height: 500)]))
    }

    // MARK: LauncherConfig

    @Test func layoutsRoundTripAndAreWrittenOnlyWhenPresent() throws {
        var config = LauncherConfig()
        config.windowManagement.layouts = [
            WindowLayout(name: "work-laptop", hotkey: key("ctrl+option+1"), windows: [
                saved(title: "Inbox", index: 0),
                LayoutWindow(app: "com.apple.dt.Xcode", title: "", index: 2, display: display,
                             frame: LayoutFrame(x: 0.5, y: 0.25, width: 0.5, height: 0.75)),
            ]),
            WindowLayout(name: "home", windows: []),
        ]
        config.items = [.layout("l", "Work", "work-laptop")]
        let data = LauncherConfigCodec.encode(config)
        #expect(try LauncherConfigCodec.decode(data) == config)

        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let window = try #require(json["windowManagement"] as? [String: Any])
        let layouts = try #require(window["layouts"] as? [[String: Any]])
        #expect(layouts.first?["name"] as? String == "work-laptop")
        #expect(layouts.first?["hotkey"] as? String == "ctrl+option+1")
        #expect(layouts.last?["hotkey"] == nil)
        let first = try #require((layouts.first?["windows"] as? [[String: Any]])?.first)
        #expect(Set(first.keys) == ["app", "title", "index", "display", "frame"])
        #expect(Set((first["display"] as? [String: Any] ?? [:]).keys) == ["uuid", "name", "width", "height"])
        #expect(Set((first["frame"] as? [String: Any] ?? [:]).keys) == ["x", "y", "width", "height"])

        var empty = LauncherConfig()
        empty.windowManagement.gap = 4
        let plain = try #require(JSONSerialization.jsonObject(with: LauncherConfigCodec.encode(empty)) as? [String: Any])
        #expect((plain["windowManagement"] as? [String: Any])?["layouts"] == nil)
    }

    @Test func oldConfigWithoutLayoutsReadsAsBefore() throws {
        let old = try LauncherConfigCodec.decode(Data(#"{"windowManagement":{"gap":12,"shortcuts":[{"command":"left-half","hotkey":"cmd+f1"}]}}"#.utf8))
        #expect(old.windowManagement.layouts.isEmpty)
        #expect(old.windowManagement.gap == 12)
        #expect(old.windowManagement.shortcuts.map(\.command) == [.leftHalf])
        #expect(LauncherConfigValidator.bindingIssues(in: old).isEmpty)
    }

    @Test func duplicateNameIsAnIssueAndTheSecondLayoutIsIgnored() throws {
        let config = try LauncherConfigCodec.decode(Data("""
        {"windowManagement": {"layouts": [
          {"name": "Work", "hotkey": "cmd+f1", "windows": []},
          {"name": "work", "hotkey": "cmd+f2", "windows": []},
          {"name": " ", "windows": []}
        ]}, "leader": "home"}
        """.utf8))
        #expect(config.windowManagement.layouts.count == 3)
        #expect(config.windowManagement.activeLayouts.map(\.name) == ["Work"])
        #expect(config.windowManagement.layout(named: "WORK")?.hotkey == key("cmd+f1"))
        let issues = LauncherConfigValidator.validate(config).filter { $0.kind == .layoutName }
        #expect(issues.count == 2)
        #expect(issues.first?.message.contains("work") == true)
        // The ignored layout's hotkey is not registered.
        #expect(HotkeyAssignments(config).layouts.map(\.name) == ["Work"])
    }

    @Test func bindingToAnUnknownLayoutIsAnIssue() throws {
        var config = LauncherConfig()
        config.leader = key("home")
        config.windowManagement.layouts = [layout("Work")]
        config.items = [.group("w", "Windows", [.layout("1", "Work", "work"), .layout("2", "Home", "Home")])]
        let issues = LauncherConfigValidator.validate(config).filter { $0.kind == .unknownLayout }
        #expect(issues.count == 1)
        #expect(issues.first?.sequence == ["w", "2"])
        #expect(issues.first?.message.hasPrefix("No layout named Home") == true)
    }

    @Test func layoutBindingKeepsTheShapeAnOlderTingKeepsAsUnsupported() throws {
        // `{"key", "label", "layout": "<name>"}`: one text field besides key and label, which an older
        // Ting (without `layout`) loads as an unsupported action and saves back unchanged (#68).
        let item = PanelItem.layout("l", "Work", "work-laptop")
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        #expect(Set(object.keys) == ["key", "label", "layout"])
        #expect(object["layout"] as? String == "work-laptop")
        let decoded = try JSONDecoder().decode(PanelItem.self, from: Data(#"{"key":"l","label":"Work","layout":"work-laptop"}"#.utf8))
        #expect(decoded == item)
        // The same shape with a field this Ting does not know stays unsupported, as in an older Ting.
        let newer = try JSONDecoder().decode(PanelItem.self, from: Data(#"{"key":"l","label":"Work","workspace":"w"}"#.utf8))
        #expect(newer.action == .unsupported(field: "workspace", value: "w"))
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(PanelItem.self, from: Data(#"{"key":"l","layout":"a","window":"maximize"}"#.utf8))
        }
    }

    // MARK: Editing

    @Test func yamlLayoutNamesSurviveRenamesUpdatesAndReload() throws {
        var config = LauncherConfig()
        config.windowManagement.layouts = [layout("Work"), layout("Home")]
        try WindowLayoutRules.rename("Work", to: "Office", in: &config)
        try WindowLayoutRules.rename("Office", to: "Desk", in: &config)
        try WindowLayoutRules.save(layout("Desk"), in: &config)
        config = try LauncherConfigCodec.decode(LauncherConfigCodec.encode(config))
        #expect(config.windowManagement.layout(named: " WORK ")?.name == "Desk")
        #expect(config.windowManagement.layout(named: "Office")?.name == "Desk")
        #expect(throws: WindowLayoutRules.Problem.previousName("Work", "Desk")) {
            try WindowLayoutRules.rename("Home", to: "Work", in: &config)
        }
        #expect(throws: WindowLayoutRules.Problem.previousName("Office", "Desk")) {
            try WindowLayoutRules.save(layout("Office"), in: &config)
        }
        try WindowLayoutRules.rename("Desk", to: "Work", in: &config)
        #expect(config.windowManagement.layout(named: "Desk")?.name == "Work")
        #expect(config.windowManagement.layout(named: "Work")?.previousNames == ["Office", "Desk"])
        WindowLayoutRules.remove("Work", in: &config)
        #expect(config.windowManagement.layout(named: "Office") == nil)
    }

    @Test func renameRewritesBindingsAndRefusesATakenName() throws {
        var config = LauncherConfig()
        config.windowManagement.layouts = [layout("Work"), layout("Home")]
        config.items = [
            .layout("w", "Work", "work"),
            .group("g", "More", [.layout("x", "My windows", "WORK"), .layout("h", "Home", "Home")]),
        ]
        try WindowLayoutRules.rename("Work", to: "Office", in: &config)
        #expect(config.windowManagement.layouts.map(\.name) == ["Office", "Home"])
        #expect(config.items[0] == .layout("w", "Office", "Office"))
        #expect(config.items[1].children == [.layout("x", "My windows", "Office"), .layout("h", "Home", "Home")])

        let saved = config
        #expect(throws: WindowLayoutRules.Problem.duplicateName("home")) {
            try WindowLayoutRules.rename("Office", to: "home", in: &config)
        }
        #expect(throws: WindowLayoutRules.Problem.emptyName) { try WindowLayoutRules.rename("Office", to: "  ", in: &config) }
        #expect(config == saved)
        // Only the case changes.
        try WindowLayoutRules.rename("Office", to: "OFFICE", in: &config)
        #expect(config.windowManagement.layouts.first?.name == "OFFICE")
    }

    @Test func saveReplacesTheWindowsOfTheSameNameAndKeepsItsHotkey() throws {
        var config = LauncherConfig()
        config.windowManagement.layouts = [layout("Work", hotkey: key("cmd+f1"))]
        let next = WindowLayout(name: "work", windows: [saved(title: "New", index: 0), saved(title: "Two", index: 1)])
        try WindowLayoutRules.save(next, in: &config)
        #expect(config.windowManagement.layouts.count == 1)
        #expect(config.windowManagement.layouts[0].hotkey == key("cmd+f1"))
        #expect(config.windowManagement.layouts[0].windows.map(\.title) == ["New", "Two"])
        try WindowLayoutRules.save(WindowLayout(name: "Home", windows: []), in: &config)
        #expect(config.windowManagement.layouts.map(\.name) == ["work", "Home"])
        WindowLayoutRules.remove("HOME", in: &config)
        #expect(config.windowManagement.layouts.map(\.name) == ["work"])
    }

    // MARK: Hotkeys

    @Test func layoutHotkeysRefuseLaunchersAndWindowCommandsAndTheyRefuseLayouts() throws {
        var config = LauncherConfig()
        config.leader = key("home")
        config.launcha.hotkey = key("cmd+space")
        config.windowManagement.shortcuts = [WindowShortcut(command: .leftHalf, hotkey: key("ctrl+option+left"))]
        config.windowManagement.layouts = [layout("Work"), layout("Home")]

        #expect(WindowLayoutRules.problem(for: key("home"), layout: "Work", in: config) == .leader)
        #expect(WindowLayoutRules.problem(for: key("cmd+space"), layout: "Work", in: config) == .launcha)
        #expect(WindowLayoutRules.problem(for: key("ctrl+option+left"), layout: "Work", in: config) == .window("Left Half"))
        let saved = config
        #expect(throws: WindowShortcutRules.Problem.window("Left Half")) {
            try WindowLayoutRules.assign(key("ctrl+option+left"), toLayout: "Work", in: &config)
        }
        #expect(config == saved)

        try WindowLayoutRules.assign(key("ctrl+option+1"), toLayout: "work", in: &config)
        #expect(config.windowManagement.layouts[0].hotkey == key("ctrl+option+1"))
        // The same layout may keep its key; another layout may not take it.
        #expect(WindowLayoutRules.problem(for: key("ctrl+option+1"), layout: "Work", in: config) == nil)
        #expect(WindowLayoutRules.problem(for: key("ctrl+option+1"), layout: "Home", in: config) == .layout("Work"))

        // Every other editor refuses a layout's key, naming the layout.
        let conflict = "This key already restores layout Work"
        #expect(WindowShortcutRules.problem(for: key("ctrl+option+1"), command: .maximize, in: config)?.description
                    .hasPrefix(conflict) == true)
        #expect(AppShortcutRules.problem(for: key("ctrl+option+1"), in: config) == .layout("Work"))
        #expect(MicroShortcutRules.problem(for: key("ctrl+option+1"), micro: "m", in: config)?.contains("layout Work") == true)
        #expect(QuicklinkRules.problem(for: key("ctrl+option+1"), at: nil, in: config)?.contains("layout Work") == true)
        #expect(LaunchaShortcuts.problem(for: key("ctrl+option+1"), target: .micro("m"), in: config)?.contains("layout Work") == true)
        #expect(LaunchaShortcuts.problem(for: key("ctrl+option+1"), target: .launcher(.chatta), in: config)?.contains("layout Work") == true)
        #expect(ScheduleShortcutRules.problem(for: key("ctrl+1"), action: .openEvent, in: { var c = config
            c.windowManagement.layouts[1].hotkey = key("ctrl+1"); return c }())?.contains("layout Home") == true)

        try WindowLayoutRules.assign(nil, toLayout: "Work", in: &config)
        #expect(config.windowManagement.layouts[0].hotkey == nil)
        #expect(throws: WindowLayoutRules.Problem.notFound("Gone")) {
            try WindowLayoutRules.assign(nil, toLayout: "Gone", in: &config)
        }
    }

    @Test func handWrittenConflictsFollowThePrecedence() {
        var config = LauncherConfig()
        config.leader = key("home")
        config.windowManagement.shortcuts = [WindowShortcut(command: .maximize, hotkey: key("cmd+f1"))]
        config.windowManagement.layouts = [
            layout("Window key", hotkey: key("cmd+f1")),
            layout("Leader key", hotkey: key("home")),
            layout("Work", hotkey: key("cmd+f2")),
            layout("Twin", hotkey: key("cmd+f2")),
            layout("Home", hotkey: key("cmd+f3")),
        ]
        config.quicklinks = [Quicklink(name: "Docs", link: "https://example.com", hotkey: key("cmd+f3"))]
        config.appHotkeys = [AppShortcut(id: "app:Editor", name: "Editor", path: "/Applications/Editor.app", hotkey: key("cmd+f2"))]

        let assignments = HotkeyAssignments(config)
        // A window command beats a layout; a layout beats quicklinks and apps.
        #expect(assignments.windows.map(\.command) == [.maximize])
        #expect(assignments.layouts.map(\.name) == ["Work", "Home"])
        #expect(assignments.quicklinks.isEmpty)
        #expect(assignments.applications.isEmpty)
        #expect(assignments.layoutProblems["window key"]?.contains("Maximize") == true)
        #expect(assignments.layoutProblems["leader key"]?.contains("leader") == true)
        #expect(assignments.layoutProblems["twin"]?.contains("This key already restores layout Work") == true)
        #expect(assignments.issues.filter { $0.kind == .layoutHotkey }.count == 3)
        #expect(assignments.issues.contains { $0.kind == .quicklinkHotkey && $0.message.contains("layout Home") })
        #expect(assignments.issues.contains { $0.kind == .appHotkey && $0.message.contains("layout Work") })
    }

    // MARK: Documentation

    /// Every key path under `value`, such as `windows.display.uuid`.
    private func keyPaths(_ value: Any, prefix: String = "") -> Set<String> {
        if let object = value as? [String: Any] {
            return object.reduce(into: Set<String>()) { paths, entry in
                let path = prefix.isEmpty ? entry.key : prefix + "." + entry.key
                paths.insert(path)
                paths.formUnion(keyPaths(entry.value, prefix: path))
            }
        }
        if let array = value as? [Any] { return array.reduce(into: Set<String>()) { $0.formUnion(keyPaths($1, prefix: prefix)) } }
        return []
    }

    @Test func configuringDocExamplesUseTheKeysOfTheCode() throws {
        let doc = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/CONFIGURING.md")
        let text = try String(contentsOf: doc, encoding: .utf8)
        let section = try #require(text.components(separatedBy: "#### Window layouts").dropFirst().first)
        let blocks = section.components(separatedBy: "```json\n").dropFirst().map { $0.components(separatedBy: "\n```")[0] }
        let layoutJSON = try #require(blocks.first)
        let config = try LauncherConfigCodec.decode(Data("{\(layoutJSON)}".utf8))
        let layout = try #require(config.windowManagement.layouts.first)
        #expect(layout.hotkey != nil && layout.windows.count == 1)
        // The menu example is now a YAML action referring to the JSON layout by name.
        let action = try #require(text.components(separatedBy: "action: layout://").dropFirst().first?.split(separator: "\n").first)
        #expect(LauncherAction("layout://" + action) == .layout(layout.name))
        #expect(config.items.isEmpty)
        #expect(LauncherConfigValidator.validate(config).allSatisfy { $0.kind != .unknownLayout && $0.kind != .layoutName })

        // Saving writes exactly the keys the example shows.
        let written = try #require(JSONSerialization.jsonObject(with: LauncherConfigCodec.encode(config)) as? [String: Any])
        let example = try #require(JSONSerialization.jsonObject(with: Data("{\(layoutJSON)}".utf8)) as? [String: Any])
        let writtenLayouts = try #require((written["windowManagement"] as? [String: Any])?["layouts"])
        let exampleLayouts = try #require((example["windowManagement"] as? [String: Any])?["layouts"])
        #expect(keyPaths(writtenLayouts) == keyPaths(exampleLayouts))
        #expect(written["items"] == nil)
    }

    // MARK: Report

    @Test func oneMessageNamesEveryProblem() {
        let message = WindowLayoutProblem.message(layout: "work-laptop", problems: [
            .notInstalled(app: "Xcode"), .missingWindows(app: "Google Chrome", placed: 1, total: 3),
        ])
        #expect(message == "work-laptop: Xcode is not installed; Google Chrome opened 1 of 3 windows")
        #expect(WindowLayoutProblem.message(layout: "x", problems: []) == nil)
        #expect(WindowLayoutProblem.missingWindows(app: "Notes", placed: 0, total: 1).description == "Notes opened 0 of 1 window")
        #expect(WindowLayoutProblem.fallbackName(bundleID: "com.apple.dt.Xcode") == "Xcode")
    }
}
