import AppKit
import XCTest
import SwiftKeyCore
@testable import SwiftKeyLauncher

/// Layouts on fakes only: no real apps, windows, hotkeys or Accessibility. The config lives in a
/// temporary file (the model's SWIFTKEY_CONFIG).
@MainActor
final class WindowLayoutServiceTests: XCTestCase {
    /// A clock whose sleep moves time at once and lets other main-actor tasks run.
    private final class TestClock {
        let base = ContinuousClock.now
        var elapsed: Duration = .zero
        var now: ContinuousClock.Instant { base.advanced(by: elapsed) }
    }

    private final class FakeSystem: WindowLayoutSystem {
        struct Launch { var startsAfter: Duration; var app: LayoutApp; var windows: [LiveLayoutWindow] }

        let clock: TestClock
        var isTrusted = true
        var screenList: [LayoutScreen] = []
        var apps: [LayoutApp] = []
        var installed: [String: String] = [:]
        var windows: [Int32: [LiveLayoutWindow]] = [:]
        var captured: [Int32: [CapturedWindow]] = [:]
        /// Apps that never answer Accessibility.
        var hung: Set<Int32> = []
        /// What `launch` starts, by bundle ID, and when it shows up.
        var launches: [String: Launch] = [:]
        private(set) var launched: [String] = []
        private(set) var started: [(Duration, LayoutApp, [LiveLayoutWindow])] = []
        private(set) var unhidden: [Int32] = []
        private(set) var placed: [(pid: Int32, id: Int, frame: WindowRect, at: Duration)] = []
        /// Window ids that refuse this many more moves, as a starting app may.
        var refusals: [Int: Int] = [:]
        private(set) var refused: [Int] = []

        init(clock: TestClock) { self.clock = clock }

        func screens() -> [LayoutScreen] { screenList }

        func runningApps() -> [LayoutApp] {
            apps + started.filter { $0.0 <= clock.elapsed }.map(\.1)
        }

        func installedName(bundleID: String) -> String? { installed[bundleID] }

        func launch(bundleID: String) async -> Bool {
            launched.append(bundleID)
            guard let launch = launches[bundleID] else { return false }
            started.append((clock.elapsed + launch.startsAfter, launch.app, launch.windows))
            return true
        }

        func unhide(pid: Int32) { unhidden.append(pid) }

        func liveWindows(of apps: [LayoutApp]) async -> [Int32: [LiveLayoutWindow]] {
            var result: [Int32: [LiveLayoutWindow]] = [:]
            for app in apps where !hung.contains(app.pid) {
                result[app.pid] = windows[app.pid] ?? started.first { $0.1.pid == app.pid }?.2 ?? []
            }
            return result
        }

        func capturedWindows(of apps: [LayoutApp]) async -> [Int32: [CapturedWindow]] {
            var result: [Int32: [CapturedWindow]] = [:]
            for app in apps where !hung.contains(app.pid) { result[app.pid] = captured[app.pid] ?? [] }
            return result
        }

        func place(_ window: LiveLayoutWindow, pid: Int32, frame: WindowRect, visibleFrame: WindowRect) async -> Bool {
            if let left = refusals[window.id], left > 0 {
                refusals[window.id] = left - 1
                refused.append(window.id)
                return false
            }
            placed.append((pid, window.id, frame, clock.elapsed))
            return true
        }
    }

    private let main = LayoutScreen(uuid: "MAIN", name: "Built-in", frame: WindowRect(originX: 0, originY: 0, width: 1000, height: 825),
                                    visibleFrame: WindowRect(originX: 0, originY: 0, width: 1000, height: 800), isMain: true)
    private let external = LayoutScreen(uuid: "EXT", name: "External", frame: WindowRect(originX: 1000, originY: 0, width: 2000, height: 1000),
                                        visibleFrame: WindowRect(originX: 1000, originY: 0, width: 2000, height: 1000), isMain: false)

    private func saved(_ app: String, _ title: String, _ index: Int, on screen: LayoutScreen? = nil,
                       frame: LayoutFrame = LayoutFrame(x: 0, y: 0, width: 0.5, height: 1)) -> LayoutWindow {
        LayoutWindow(app: app, title: title, index: index, display: (screen ?? external).display, frame: frame)
    }

    private func live(_ id: Int, _ index: Int, _ title: String) -> LiveLayoutWindow {
        LiveLayoutWindow(id: id, info: LiveWindowInfo(index: index, title: title), element: nil)
    }

    private func service(_ system: FakeSystem, clock: TestClock) -> (WindowLayoutService, Box) {
        let box = Box()
        let service = WindowLayoutService(system: system, now: { clock.now },
                                          sleep: { duration in clock.elapsed += duration; await Task.yield() },
                                          ownBundleID: "com.ameba.SwiftKey")
        service.onToast = { box.toasts.append($0) }
        service.onAccessibilityNeeded = { box.hints += 1 }
        return (service, box)
    }

    private final class Box {
        var toasts: [String] = []
        var hints = 0
    }

    // MARK: Restore

    func testAppThatIsNotRunningIsLaunchedAndItsWindowsArePlacedWhenTheyAppear() async {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main, external]
        system.apps = [LayoutApp(pid: 10, bundleID: "com.apple.Notes", name: "Notes", isHidden: true)]
        system.windows[10] = [live(100, 0, "Notes")]
        system.installed["com.apple.dt.Xcode"] = "Xcode"
        system.launches["com.apple.dt.Xcode"] = .init(
            startsAfter: .seconds(2), app: LayoutApp(pid: 20, bundleID: "com.apple.dt.Xcode", name: "Xcode", isHidden: false),
            windows: [live(200, 0, "Ting — Package.swift"), live(201, 1, "Welcome")])
        let layout = WindowLayout(name: "work-laptop", windows: [
            saved("com.apple.Notes", "Notes", 0, on: main, frame: LayoutFrame(x: 0.5, y: 0, width: 0.5, height: 0.5)),
            saved("com.apple.dt.Xcode", "Ting — Package.swift", 0),
            saved("com.apple.dt.Xcode", "Ting — README.md", 1, frame: LayoutFrame(x: 0.5, y: 0, width: 0.5, height: 1)),
        ])
        let (service, box) = service(system, clock: clock)

        let problems = await service.restore(layout)

        XCTAssertEqual(problems, [])
        XCTAssertEqual(box.toasts, [], "A full success shows no toast")
        XCTAssertEqual(system.launched, ["com.apple.dt.Xcode"])
        XCTAssertEqual(system.unhidden, [10], "A hidden app of the layout is unhidden")
        // Notes ran already: placed at once, on the main display at its fractions (y from the top).
        let notes = try? XCTUnwrap(system.placed.first { $0.pid == 10 })
        XCTAssertEqual(notes?.at, .zero)
        XCTAssertEqual(notes?.frame, WindowRect(originX: 500, originY: 400, width: 500, height: 400))
        // Xcode: placed once its windows appeared, title first, then the rest by index.
        let xcode = system.placed.filter { $0.pid == 20 }
        XCTAssertEqual(xcode.map(\.id), [200, 201])
        XCTAssertTrue(xcode.allSatisfy { $0.at >= .seconds(2) && $0.at < .seconds(3) })
        XCTAssertEqual(xcode.first?.frame, WindowRect(originX: 1000, originY: 0, width: 1000, height: 1000))
        XCTAssertEqual(xcode.last?.frame, WindowRect(originX: 2000, originY: 0, width: 1000, height: 1000))
        XCTAssertLessThan(clock.elapsed, .seconds(3), "The restore stops once every window is placed")
    }

    func testWaitForLaunchedAppsStopsAtTheLimit() async {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main]
        system.installed["com.google.Chrome"] = "Google Chrome"
        system.launches["com.google.Chrome"] = .init(
            startsAfter: .seconds(1), app: LayoutApp(pid: 30, bundleID: "com.google.Chrome", name: "Google Chrome", isHidden: false),
            windows: [live(300, 0, "New Tab")])
        let layout = WindowLayout(name: "browsing", windows: [
            saved("com.google.Chrome", "Inbox", 0, on: main), saved("com.google.Chrome", "Docs", 1, on: main),
        ])
        let (service, box) = service(system, clock: clock)

        let problems = await service.restore(layout)

        XCTAssertEqual(problems, [.missingWindows(app: "Google Chrome", placed: 1, total: 2)])
        XCTAssertEqual(box.toasts, ["browsing: Google Chrome opened 1 of 2 windows"])
        XCTAssertGreaterThanOrEqual(clock.elapsed, WindowLayoutService.launchWait)
        XCTAssertLessThan(clock.elapsed, WindowLayoutService.launchWait + WindowLayoutService.pollInterval * 2)
        XCTAssertEqual(system.placed.map(\.id), [300], "Each live window is used once")
    }

    func testWindowOfAStartingAppThatRefusesAMoveIsTriedAgain() async {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main]
        system.installed["com.apple.dt.Xcode"] = "Xcode"
        system.launches["com.apple.dt.Xcode"] = .init(
            startsAfter: .seconds(1), app: LayoutApp(pid: 90, bundleID: "com.apple.dt.Xcode", name: "Xcode", isHidden: false),
            windows: [live(900, 0, "Package.swift")])
        system.refusals[900] = 2
        let (service, box) = service(system, clock: clock)

        let problems = await service.restore(WindowLayout(name: "dev", windows: [saved("com.apple.dt.Xcode", "Package.swift", 0, on: main)]))

        XCTAssertEqual(problems, [])
        XCTAssertEqual(box.toasts, [])
        XCTAssertEqual(system.refused, [900, 900])
        XCTAssertEqual(system.placed.map(\.id), [900])
        XCTAssertLessThan(clock.elapsed, WindowLayoutService.launchWait, "Placed before the limit, not given up on")
    }

    func testMissingAppAndMissingWindowGiveOneToastThatNamesBoth() async {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main, external]
        system.apps = [LayoutApp(pid: 40, bundleID: "com.google.Chrome", name: "Google Chrome", isHidden: false),
                       LayoutApp(pid: 41, bundleID: "com.hung.App", name: "Hung", isHidden: false)]
        system.windows[40] = [live(400, 0, "GitHub")]
        system.hung = [41]
        let layout = WindowLayout(name: "work-laptop", windows: [
            saved("com.apple.dt.Xcode", "Package.swift", 0),
            saved("com.google.Chrome", "GitHub", 0), saved("com.google.Chrome", "Gmail", 1), saved("com.google.Chrome", "Docs", 2),
            saved("com.ameba.SwiftKey", "Settings", 0),
        ])
        let (service, box) = service(system, clock: clock)

        let problems = await service.restore(layout)

        XCTAssertEqual(problems, [.notInstalled(app: "Xcode"), .missingWindows(app: "Google Chrome", placed: 1, total: 3)])
        XCTAssertEqual(box.toasts, ["work-laptop: Xcode is not installed; Google Chrome opened 1 of 3 windows"])
        XCTAssertEqual(system.launched, [], "An app that is not installed is not started")
        XCTAssertEqual(clock.elapsed, .zero, "Apps that already run are placed at once, without waiting")

        // An app that does not answer is left out and named.
        let hung = WindowLayout(name: "hung", windows: [saved("com.hung.App", "A", 0)])
        let hungProblems = await service.restore(hung)
        XCTAssertEqual(hungProblems, [.didNotAnswer(app: "Hung")])
        XCTAssertEqual(box.toasts.last, "hung: Hung did not answer")
    }

    func testDisplayThatIsGoneFallsBackToTheMainDisplayAtTheSameFractions() async {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main]
        system.apps = [LayoutApp(pid: 50, bundleID: "com.apple.Terminal", name: "Terminal", isHidden: false)]
        system.windows[50] = [live(500, 0, "zsh")]
        let layout = WindowLayout(name: "desk", windows: [
            saved("com.apple.Terminal", "zsh", 0, on: external, frame: LayoutFrame(x: 0.25, y: 0.5, width: 0.5, height: 0.5)),
        ])
        let (service, _) = service(system, clock: clock)
        _ = await service.restore(layout)
        XCTAssertEqual(system.placed.first?.frame, WindowRect(originX: 250, originY: 0, width: 500, height: 400))
    }

    func testWithoutAccessibilityTheHintIsShownAndNothingMoves() async throws {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.isTrusted = false
        system.apps = [LayoutApp(pid: 60, bundleID: "com.apple.Notes", name: "Notes", isHidden: false)]
        system.windows[60] = [live(600, 0, "Notes")]
        let (service, box) = service(system, clock: clock)

        let problems = await service.restore(WindowLayout(name: "x", windows: [saved("com.apple.Notes", "Notes", 0)]))
        XCTAssertNil(problems)
        XCTAssertEqual(box.hints, 1)
        XCTAssertTrue(system.placed.isEmpty)
        do {
            _ = try await service.capture(name: "x")
            XCTFail("Capture needs Accessibility")
        } catch {
            XCTAssertEqual(error as? WindowManagementError, .accessibility)
        }
        XCTAssertEqual(box.hints, 2)

        // The model shows the same Accessibility window as the window commands.
        let model = try model(service: service, trusted: false)
        model.update { $0.windowManagement.layouts = [WindowLayout(name: "x", windows: [self.saved("com.apple.Notes", "Notes", 0)])] }
        XCTAssertFalse(model.accessibility.isOpen)
        await model.restoreLayout(named: "X").value
        XCTAssertTrue(model.accessibility.isOpen)
        model.accessibility.close()
    }

    // MARK: Capture

    func testCaptureSkipsTingAndHiddenAppsAndSavesFractions() async throws {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main, external]
        system.apps = [
            LayoutApp(pid: 70, bundleID: "com.apple.Notes", name: "Notes", isHidden: false),
            LayoutApp(pid: 71, bundleID: "com.apple.Music", name: "Music", isHidden: true),
            LayoutApp(pid: 72, bundleID: "com.ameba.SwiftKey", name: "Ting", isHidden: false),
            LayoutApp(pid: 73, bundleID: "com.hung.App", name: "Hung", isHidden: false),
        ]
        system.hung = [73]
        system.captured[70] = [CapturedWindow(index: 2, title: "B", frame: WindowRect(originX: 1000, originY: 500, width: 1000, height: 500)),
                               CapturedWindow(index: 0, title: "A", frame: WindowRect(originX: 0, originY: 0, width: 500, height: 800))]
        system.captured[71] = [CapturedWindow(index: 0, title: "Music", frame: WindowRect(originX: 0, originY: 0, width: 10, height: 10))]
        system.captured[72] = [CapturedWindow(index: 0, title: "Settings", frame: WindowRect(originX: 0, originY: 0, width: 10, height: 10))]
        let (service, _) = service(system, clock: clock)

        let layout = try await service.capture(name: "desk")
        XCTAssertEqual(layout.windows, [
            LayoutWindow(app: "com.apple.Notes", title: "A", index: 0, display: main.display,
                         frame: LayoutFrame(x: 0, y: 0, width: 0.5, height: 1)),
            LayoutWindow(app: "com.apple.Notes", title: "B", index: 2, display: external.display,
                         frame: LayoutFrame(x: 0, y: 0, width: 0.5, height: 0.5)),
        ])

        system.captured = [:]
        do {
            _ = try await service.capture(name: "empty")
            XCTFail("Nothing to save")
        } catch {
            XCTAssertEqual(error as? WindowLayoutRules.Problem, .noWindows)
        }
    }

    // MARK: Model

    private func model(service: WindowLayoutService, trusted: Bool = true, hotkeys: HotkeyService? = nil) throws -> AppModel {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ting-layout-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return AppModel(presentsWindows: false, store: ConfigStore(url: directory.appendingPathComponent("config.json")),
                        hotkeys: hotkeys, accessibilityCheck: { trusted }, layoutService: service)
    }

    func testDeleteOnlyTheSelectedDuplicateAndRejectStaleRows() throws {
        let clock = TestClock()
        let (service, _) = service(FakeSystem(clock: clock), clock: clock)
        let model = try model(service: service)
        let active = WindowLayout(name: "Work", windows: [saved("com.apple.Notes", "Notes", 0)])
        let duplicate = WindowLayout(name: "work", windows: [])
        model.update { $0.windowManagement.layouts = [active, duplicate] }
        XCTAssertThrowsError(try model.deleteLayout(at: 0, matching: duplicate))
        try model.deleteLayout(at: 1, matching: duplicate)
        XCTAssertThrowsError(try model.deleteLayout(at: 1, matching: duplicate))
        XCTAssertEqual(try ConfigStore(url: model.store.url).load().get().windowManagement.layouts, [active])
    }

    func testRenamingALayoutRewritesItsBindingsInTheFile() throws {
        let clock = TestClock()
        let (service, _) = service(FakeSystem(clock: clock), clock: clock)
        let model = try model(service: service)
        model.update {
            $0.windowManagement.layouts = [WindowLayout(name: "Work", windows: [self.saved("com.apple.Notes", "Notes", 0)]),
                                           WindowLayout(name: "Home", windows: [])]
            $0.items = [.group("w", "Windows", [.layout("1", "Work", "work"), .layout("2", "Home", "Home")])]
        }
        XCTAssertFalse(model.issues.contains { $0.kind == .unknownLayout })

        try model.renameLayout("Work", to: "Office")

        let stored = try ConfigStore(url: model.store.url).load().get()
        XCTAssertEqual(stored.windowManagement.layouts.map(\.name), ["Office", "Home"])
        XCTAssertEqual(stored.items.first?.children, [.layout("1", "Office", "Office"), .layout("2", "Home", "Home")])
        XCTAssertFalse(model.issues.contains { $0.kind == .unknownLayout })

        XCTAssertThrowsError(try model.renameLayout("Office", to: "home"))
        XCTAssertEqual(try ConfigStore(url: model.store.url).load().get(), stored, "A refused name saves nothing")

        try model.deleteLayout(at: 1, matching: stored.windowManagement.layouts[1])
        XCTAssertFalse(model.issues.contains { $0.kind == .unknownLayout }, "Inactive import data does not warn at launch")
        XCTAssertEqual(LauncherConfigValidator.bindingIssues(in: model.config).filter { $0.kind == .unknownLayout }.map(\.message),
                       ["No layout named Home for W 2."])
    }

    func testLayoutHotkeyRestoresAndPauseAndRecordingSuspendIt() async throws {
        let clock = TestClock()
        let system = FakeSystem(clock: clock)
        system.screenList = [main]
        system.apps = [LayoutApp(pid: 80, bundleID: "com.apple.Notes", name: "Notes", isHidden: false)]
        system.windows[80] = [live(800, 0, "Notes")]
        let (service, _) = service(system, clock: clock)
        let hotkeys = HotkeyService(register: { _, _ in .active })
        let model = try model(service: service, hotkeys: hotkeys)
        hotkeys.onPress = { [weak model] in model?.hotkeyPressed($0, at: $1) }
        let hotkey = Hotkey(string: "ctrl+option+1")!
        model.update {
            $0.leader = Hotkey(string: "home")
            $0.windowManagement.layouts = [WindowLayout(name: "Desk", windows: [self.saved("com.apple.Notes", "Notes", 0, on: self.main)])]
        }
        try model.setLayoutHotkey("desk", hotkey: hotkey)
        XCTAssertEqual(hotkeys.hotkey(.layout(0)), hotkey)
        XCTAssertEqual(hotkeys.status(.layout(0)), .active)
        XCTAssertEqual(HotkeyService.Slot(rawValue: HotkeyService.Slot.layoutBase), .layout(0))
        XCTAssertEqual(HotkeyService.Slot(rawValue: HotkeyService.Slot.layoutBase - 1),
                       .menu(Int(HotkeyService.Slot.layoutBase - HotkeyService.Slot.menuBase) - 1))

        hotkeys.receive(.layout(0), pressed: true)
        for _ in 0..<20 where system.placed.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(system.placed.map(\.id), [800])

        model.isPaused = true
        XCTAssertNil(hotkeys.hotkey(.layout(0)))
        model.isPaused = false
        XCTAssertEqual(hotkeys.hotkey(.layout(0)), hotkey)
        let owner = HotkeyRecording()
        model.beginHotkeyRecording(owner)
        XCTAssertNil(hotkeys.hotkey(.layout(0)))
        model.endHotkeyRecording(owner)
        XCTAssertEqual(hotkeys.hotkey(.layout(0)), hotkey)

        await model.restoreLayout(named: "nope").value
        XCTAssertEqual(system.placed.count, 1)
    }
}
