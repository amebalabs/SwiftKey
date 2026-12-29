import AppKit
import XCTest
import SwiftKeyCore
@testable import SwiftKeyLauncher

/// A window source with synthetic windows: no test reads the windows of this Mac.
@MainActor
final class FakeOpenWindows: OpenWindowsSource {
    var list: [OpenWindow]
    /// Finish each collection after the first list; false keeps it open for `send`.
    var finishes = true
    private(set) var requests = 0
    private(set) var switched: [OpenWindow] = []
    private(set) var forgets = 0
    private var continuation: AsyncStream<[OpenWindow]>.Continuation?

    init(_ list: [OpenWindow] = []) { self.list = list }

    func windows() -> AsyncStream<[OpenWindow]> {
        requests += 1
        let (stream, continuation) = AsyncStream.makeStream(of: [OpenWindow].self)
        self.continuation = continuation
        continuation.yield(list)
        if finishes { continuation.finish() }
        return stream
    }

    /// More apps answered.
    func send(_ next: [OpenWindow]) {
        list = next
        continuation?.yield(next)
    }

    func switcher(for window: OpenWindow) -> WindowSwitchAction { { self.switched.append(window) } }
    func forget() { forgets += 1 }
}

/// The Accessibility permission as a test sets it.
@MainActor
final class FakeAccessibility {
    var trusted: Bool
    init(_ trusted: Bool) { self.trusted = trusted }
    var check: () -> Bool { { self.trusted } }
}

enum SampleWindows {
    static let all: [OpenWindow] = [
        OpenWindow(pid: 101, bundleID: "com.example.editor", appName: "Editor", title: "Plan.txt", index: 0),
        OpenWindow(pid: 102, bundleID: "com.example.browser", appName: "Browser", title: "Release notes", index: 0),
        OpenWindow(pid: 102, bundleID: "com.example.browser", appName: "Browser", title: "Inbox", index: 1),
        OpenWindow(pid: 103, bundleID: "com.example.mail", appName: "Mail", title: "Draft", index: 0, isMinimized: true),
        .otherSpace(pid: 104, bundleID: "com.example.music", appName: "Music"),
    ]
}

@MainActor
final class WindowSwitchServiceTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ting-window-switch-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A temporary config and fake hotkeys: never the person's config or real global hotkeys.
    private func appModel(source: FakeOpenWindows, access: FakeAccessibility) -> (AppModel, HotkeyService) {
        let hotkeys = HotkeyService(register: { _, _ in .active })
        let model = AppModel(presentsWindows: false, store: ConfigStore(url: dir.appendingPathComponent("config.json")),
                             hotkeys: hotkeys, openWindows: source, accessibilityCheck: access.check)
        return (model, hotkeys)
    }

    private func controller(source: FakeOpenWindows, access: FakeAccessibility) -> WindowSwitchController {
        WindowSwitchController(source: source, access: AccessibilityAccess(check: access.check), presentsWindow: false)
    }

    private func wait(_ message: String, timeout: Duration = .seconds(3), until condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let end = clock.now + timeout
        while !condition() {
            guard clock.now < end else { return XCTFail("Timed out waiting for \(message)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Accessibility

    func testWithoutAccessibilityThePanelExplainsAndNeverAsksTheSource() throws {
        let source = FakeOpenWindows(SampleWindows.all)
        let access = FakeAccessibility(false)
        let (model, _) = appModel(source: source, access: access)
        model.openWindowSwitch()
        XCTAssertTrue(model.windowSwitch.isOpen)
        XCTAssertTrue(model.windowSwitch.state.needsAccess)
        XCTAssertEqual(source.requests, 0)
        XCTAssertTrue(model.windowSwitch.state.rows.isEmpty)
        // The button opens Ting's existing Accessibility window.
        XCTAssertFalse(model.accessibility.isOpen)
        model.windowSwitch.requestAccess()
        XCTAssertTrue(model.accessibility.isOpen)
        XCTAssertTrue(model.windowSwitch.isOpen, "the panel stays open while access is granted")
        model.accessibility.close()
        model.windowSwitch.close()
    }

    func testGrantingAccessLoadsTheOpenPanelWithoutARestart() async throws {
        let source = FakeOpenWindows(SampleWindows.all)
        let access = FakeAccessibility(false)
        let switcher = controller(source: source, access: access)
        switcher.open()
        switcher.checkAccess()
        XCTAssertEqual(source.requests, 0)
        XCTAssertTrue(switcher.state.needsAccess)
        access.trusted = true
        switcher.checkAccess()
        XCTAssertFalse(switcher.state.needsAccess)
        XCTAssertEqual(source.requests, 1)
        try await wait("rows") { switcher.state.rows == SampleWindows.all }
        switcher.close()
    }

    // MARK: List and switching

    func testSecondRowIsSelectedOnAnEmptyQueryAndTheFirstWhileTyping() async throws {
        let source = FakeOpenWindows(SampleWindows.all)
        let switcher = controller(source: source, access: FakeAccessibility(true))
        switcher.open()
        XCTAssertEqual(source.requests, 1)
        try await wait("rows") { switcher.state.rows.count == SampleWindows.all.count }
        XCTAssertEqual(switcher.state.selection, 1)
        XCTAssertEqual(switcher.state.selected, SampleWindows.all[1])
        // Typing only filters the list it already has.
        switcher.state.query = "inbox"
        XCTAssertEqual(switcher.state.rows.map(\.title), ["Inbox"])
        XCTAssertEqual(switcher.state.selection, 0)
        switcher.state.query = "brow"
        XCTAssertEqual(switcher.state.rows.map(\.title), ["Release notes", "Inbox"])
        XCTAssertEqual(switcher.state.selection, 0)
        switcher.state.move(by: 1)
        XCTAssertEqual(switcher.state.selected?.title, "Inbox")
        XCTAssertEqual(source.requests, 1)
        switcher.close()
    }

    func testRowsArrivingLaterKeepTheChosenWindow() async throws {
        let source = FakeOpenWindows(Array(SampleWindows.all.prefix(2)))
        source.finishes = false
        let switcher = controller(source: source, access: FakeAccessibility(true))
        switcher.open()
        try await wait("first rows") { switcher.state.rows.count == 2 }
        XCTAssertEqual(switcher.state.selection, 1)
        switcher.state.move(by: -1)
        XCTAssertEqual(switcher.state.selected, SampleWindows.all[0])
        source.send(SampleWindows.all)
        try await wait("all rows") { switcher.state.rows.count == SampleWindows.all.count }
        XCTAssertEqual(switcher.state.selected, SampleWindows.all[0])
        switcher.close()
    }

    func testReturnSwitchesToTheSelectedWindowAndCloses() async throws {
        let source = FakeOpenWindows(SampleWindows.all)
        let access = FakeAccessibility(true)
        let (model, _) = appModel(source: source, access: access)
        model.openWindowSwitch()
        try await wait("rows") { model.windowSwitch.state.rows.count == SampleWindows.all.count }
        let task = try XCTUnwrap(model.windowSwitch.choose())
        await task.value
        XCTAssertEqual(source.switched, [SampleWindows.all[1]])
        XCTAssertFalse(model.windowSwitch.isOpen)
        // The other-Space row goes to its app.
        model.openWindowSwitch()
        try await wait("rows again") { model.windowSwitch.state.rows.count == SampleWindows.all.count }
        model.windowSwitch.state.query = "music"
        await model.windowSwitch.choose()?.value
        XCTAssertEqual(source.switched.last?.isOnOtherSpace, true)
        XCTAssertEqual(source.switched.last?.pid, 104)
    }

    /// Return closes the list, and closing forgets the collected elements; the switch still gets the
    /// chosen window's element, so a background or minimized window comes forward, not only its app.
    func testReturnBringsTheCollectedWindowForwardAfterTheListForgets() async throws {
        let system = RecordingSystemWindows(titles: ["Front", "Minimized back"])
        let switcher = WindowSwitchController(source: system.source, access: AccessibilityAccess(check: { true }),
                                              presentsWindow: false)
        switcher.open()
        try await wait("rows") { switcher.state.windows.count == 2 }
        switcher.state.query = "minimized"
        let task = try XCTUnwrap(switcher.choose())
        XCTAssertFalse(switcher.isOpen)
        await task.value
        XCTAssertEqual(system.broughtForward, [AXUIElementGetPidOf(RecordingSystemWindows.element(1))])
        XCTAssertEqual(system.activated, [RecordingSystemWindows.app.pid])
        // The next collection starts empty: a later switch to a gone window only activates its app.
        await system.source.switchTo(switcher.state.windows.first ?? OpenWindow(
            pid: RecordingSystemWindows.app.pid, bundleID: nil, appName: "Editor", title: "Front", index: 0))
        XCTAssertEqual(system.broughtForward.count, 1)
        XCTAssertEqual(system.activated.count, 2)
    }

    func testTitlesLiveOnlyWhileTheListIsOpen() async throws {
        let source = FakeOpenWindows(SampleWindows.all)
        source.finishes = false
        let switcher = controller(source: source, access: FakeAccessibility(true))
        XCTAssertEqual(source.requests, 0, "nothing is read before the panel opens")
        switcher.open()
        try await wait("rows") { !switcher.state.rows.isEmpty }
        switcher.close()
        XCTAssertTrue(switcher.state.windows.isEmpty)
        XCTAssertTrue(switcher.state.rows.isEmpty)
        XCTAssertEqual(source.forgets, 1)
        // A late answer after closing is dropped.
        source.send(SampleWindows.all)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(switcher.state.windows.isEmpty)
        XCTAssertEqual(source.requests, 1)
    }

    func testOpeningFromTheHotkeyMenuAndBinding() async throws {
        let source = FakeOpenWindows(SampleWindows.all)
        let (model, _) = appModel(source: source, access: FakeAccessibility(true))
        model.update { $0.windowSwitch.hotkey = Hotkey(string: "ctrl+option+f15") }
        model.hotkeyPressed(.windowSwitch, at: 1)
        XCTAssertTrue(model.windowSwitch.isOpen)
        // Another panel closes it.
        model.openEmojja()
        XCTAssertFalse(model.windowSwitch.isOpen)
        model.emojja.close()
        model.openWindowSwitch()
        XCTAssertTrue(model.windowSwitch.isOpen)
    }

    // MARK: Hotkey and config

    func testHotkeyConflictsWithEmojja() throws {
        let (model, hotkeys) = appModel(source: FakeOpenWindows(), access: FakeAccessibility(true))
        let key = try XCTUnwrap(Hotkey(string: "ctrl+option+f14"))
        model.setEmojjaHotkey(key)
        model.setWindowSwitchHotkey(key)
        XCTAssertEqual(model.windowSwitchHotkeyProblem, "\(key.display) already opens emojja.")
        XCTAssertNotEqual(hotkeys.status(.windowSwitch), .active)
        XCTAssertEqual(hotkeys.status(.emojja), .active)
        XCTAssertTrue(model.needsAttention)
        let other = try XCTUnwrap(Hotkey(string: "ctrl+option+f15"))
        model.setWindowSwitchHotkey(other)
        XCTAssertNil(model.windowSwitchHotkeyProblem)
        XCTAssertEqual(hotkeys.status(.windowSwitch), .active)
        // launcha shows it and refuses it for Emojja.
        XCTAssertEqual(model.launcha.chrome.hotkeys[.launcher(.windowSwitch)], other)
        XCTAssertNotNil(LaunchaShortcuts.problem(for: other, target: .launcher(.emojja), in: model.config))
    }

    func testOpenWindowsBindingSurvivesSaveAndLoad() throws {
        let store = ConfigStore(url: dir.appendingPathComponent("config.json"))
        var config = LauncherConfig()
        config.items = [.open("w", "Windows", .windows)]
        config.windowSwitch.hotkey = Hotkey(string: "ctrl+option+w")
        config.launcha.windows = false
        try store.write(config)
        let loaded = try store.load().get()
        XCTAssertEqual(loaded.items.first?.action, .open(.windows))
        XCTAssertEqual(loaded.windowSwitch.hotkey, Hotkey(string: "ctrl+option+w"))
        XCTAssertFalse(loaded.launcha.windows)
        let text = try String(contentsOf: store.url, encoding: .utf8)
        XCTAssertTrue(text.contains(#""open" : "windows""#) || text.contains(#""open":"windows""#), text)
        XCTAssertTrue(TingPanel.allCases.contains(.windows), "Bindings › + › Open lists it")
    }

    // MARK: The real collector, with fake apps

    nonisolated private static func answer(_ app: WindowSwitchTarget, _ title: String) -> (WindowSwitchApp, [AXElementBox]) {
        (WindowSwitchApp(pid: app.pid, bundleID: app.bundleID, name: app.name, windows: [.init(title: title)]), [])
    }

    func testRowsComeBeforeAHungAppAndItsTimeoutGivesNoRows() async throws {
        let release = DispatchSemaphore(value: 0)
        let sawCancel = Flag()
        addTeardownBlock { release.signal() }
        let fast = WindowSwitchTarget(pid: 201, bundleID: "com.example.fast", name: "Fast")
        let hung = WindowSwitchTarget(pid: 202, bundleID: "com.example.hung", name: "Hung")
        let source = SystemOpenWindows(
            runningApps: { [hung, fast] },
            readScreen: { WindowSwitchScreen(frontToBack: [202, 201], withWindows: [201, 202]) },
            readApp: { app, cancel in
                guard app.pid == 202 else { return Self.answer(app, "Notes") }
                // An app that does not answer in time.
                _ = release.wait(timeout: .now() + 5)
                if cancel.isCancelled { sawCancel.set() }
                return Self.answer(app, "Late")
            },
            deadline: .milliseconds(300))
        let clock = ContinuousClock()
        let start = clock.now
        var lists: [[OpenWindow]] = []
        for await list in source.windows() { lists.append(list) }
        let elapsed = clock.now - start
        XCTAssertEqual(lists.first?.map(\.displayTitle), ["Notes"], "the fast app's rows come first")
        XCTAssertFalse(lists.joined().contains { $0.appName == "Hung" }, "a hung app gives an empty result")
        XCTAssertLessThan(elapsed, .seconds(2), "the hung app does not hold the list")
        // The deadline told the hung reader to stop.
        release.signal()
        try await wait("hung reader saw the deadline") { sawCancel.isSet }
        // A window that is gone (no element kept) only activates its app; nothing crashes.
        await source.switchTo(OpenWindow(pid: Int32.max - 7, bundleID: nil, appName: "Gone", title: "Gone", index: 3))
        source.forget()
    }

    /// More blocked apps than Swift's cooperative pool has threads: responsive apps and the
    /// deadline still come on time, because readers run on their own GCD queue.
    func testManyBlockedAppsDelayNeitherOtherAppsNorTheDeadline() async throws {
        let blocked = min(48, ProcessInfo.processInfo.activeProcessorCount * 3)
        let release = DispatchSemaphore(value: 0)
        addTeardownBlock { for _ in 0..<blocked { release.signal() } }
        let hung = (0..<blocked).map { WindowSwitchTarget(pid: Int32(1000 + $0), bundleID: nil, name: "Hung \($0)") }
        let fast = WindowSwitchTarget(pid: 999, bundleID: nil, name: "Fast")
        let source = SystemOpenWindows(
            runningApps: { hung + [fast] },
            readScreen: { WindowSwitchScreen(frontToBack: [999], withWindows: [999]) },
            readApp: { app, _ in
                guard app.pid == 999 else {
                    _ = release.wait(timeout: .now() + 5)
                    return Self.answer(app, "Late")
                }
                // The responsive app answers after the blocked ones have taken their threads.
                Thread.sleep(forTimeInterval: 0.05)
                return Self.answer(app, "Ready")
            },
            deadline: .milliseconds(400))
        let clock = ContinuousClock()
        let start = clock.now
        var firstRows: Duration?
        var titles: [String] = []
        for await list in source.windows() {
            if firstRows == nil, !list.isEmpty { firstRows = clock.now - start }
            titles = list.map(\.displayTitle)
        }
        let finished = clock.now - start
        XCTAssertEqual(titles, ["Ready"])
        XCTAssertLessThan(try XCTUnwrap(firstRows), .milliseconds(400), "the responsive app's rows came before the deadline")
        XCTAssertLessThan(finished, .milliseconds(1500), "the deadline ended the collection on time")
    }

    func testClosingDuringTheWindowListStartsNoReader() async throws {
        let screenGate = DispatchSemaphore(value: 0)
        let readingScreen = Flag()
        let readers = Counter()
        addTeardownBlock { screenGate.signal() }
        let app = WindowSwitchTarget(pid: 301, bundleID: nil, name: "Browser")
        let source = SystemOpenWindows(
            runningApps: { [app] },
            readScreen: {
                readingScreen.set()
                _ = screenGate.wait(timeout: .now() + 5)
                return WindowSwitchScreen(frontToBack: [301], withWindows: [301])
            },
            readApp: { app, _ in
                readers.add()
                return Self.answer(app, "Secret title")
            })
        let stream = source.windows()
        let consumer = Task { for await _ in stream {} }
        try await wait("window list read") { readingScreen.isSet }
        consumer.cancel()  // the list closes
        screenGate.signal()
        await consumer.value
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(readers.value, 0, "no app is read after the list closed")
    }

    func testClosingTellsRunningReadersToStop() async throws {
        let gate = DispatchSemaphore(value: 0)
        let reading = Flag()
        let sawCancel = Flag()
        addTeardownBlock { gate.signal() }
        let app = WindowSwitchTarget(pid: 401, bundleID: nil, name: "Browser")
        let source = SystemOpenWindows(
            runningApps: { [app] },
            readScreen: { WindowSwitchScreen(frontToBack: [401], withWindows: [401]) },
            readApp: { app, cancel in
                reading.set()
                // Between two windows of a slow app.
                _ = gate.wait(timeout: .now() + 5)
                if cancel.isCancelled { sawCancel.set() }
                return Self.answer(app, "Secret title")
            })
        let stream = source.windows()
        let consumer = Task { for await _ in stream {} }
        try await wait("reader started") { reading.isSet }
        consumer.cancel()
        await consumer.value
        gate.signal()
        try await wait("reader saw the close") { sawCancel.isSet }
        // The real reader reads nothing once told to stop.
        let stopped = WindowReadCancellation()
        stopped.cancel()
        XCTAssertNil(AXWindowReader.windows(of: app, cancel: stopped))
    }

    func testClosingDuringTheSwitchableCheckReadsNoTitle() {
        let cancel = WindowReadCancellation()
        var titlesAsked: [String] = []
        let read = AXWindowReader.readWindows(
            ["Shown", "Slow", "Later"], cancel: cancel,
            // The app answers role, subrole and size of "Slow" only after the list has closed.
            isSwitchable: { window in
                if window == "Slow" { cancel.cancel() }
                return true
            },
            title: { window in titlesAsked.append(window); return window },
            isMinimized: { _ in false })
        XCTAssertNil(read)
        XCTAssertEqual(titlesAsked, ["Shown"])
    }

    func testReadWindowsKeepsOrderAndSkipsWindowsThatCannotBeSwitched() throws {
        let read = try XCTUnwrap(AXWindowReader.readWindows(
            ["Front", "Tooltip", "Back"], cancel: WindowReadCancellation(),
            isSwitchable: { $0 != "Tooltip" },
            title: { $0 == "Back" ? nil : $0 },
            isMinimized: { $0 == "Back" ? true : nil }))
        XCTAssertEqual(read.map(\.element), ["Front", "Back"])
        XCTAssertEqual(read.map(\.window.title), ["Front", ""])
        XCTAssertEqual(read.map(\.window.isMinimized), [false, true])
    }

    func testAShortWindowOnAnotherSpaceStillCountsButTinyHelpersDoNot() {
        func window(_ pid: Int32, _ width: CGFloat, _ height: CGFloat, layer: Int = 0) -> [String: Any] {
            [kCGWindowLayer as String: layer,
             kCGWindowOwnerPID as String: pid,
             kCGWindowBounds as String: CGRect(x: 0, y: 0, width: width, height: height).dictionaryRepresentation as NSDictionary]
        }
        let onScreen = [window(10, 800, 600), window(11, 300, 20), window(12, 1, 1)]
        let all = onScreen + [
            window(20, 240, 18),        // a collapsed note on another Space
            window(21, 1, 1),           // a helper window
            window(22, 30, 30),         // too small both ways
            window(23, 0, 300),         // no size
            window(24, 800, 600, layer: 3),
        ]
        let screen = WindowListReader.screen(onScreen: onScreen, all: all)
        XCTAssertEqual(screen.frontToBack, [10])
        XCTAssertEqual(screen.withWindows, [10, 11, 20])
    }
}

/// Set once from any thread.
/// The pid behind an Accessibility element.
func AXUIElementGetPidOf(_ element: AXUIElement) -> Int32 {
    var pid: pid_t = 0
    AXUIElementGetPid(element, &pid)
    return pid
}

final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}

/// A `SystemOpenWindows` with one fake app and synthetic Accessibility elements; it records what the
/// switch would bring forward and activate instead of touching this Mac's windows.
@MainActor
final class RecordingSystemWindows {
    /// Element of window `index` of the fake app: an application element of a pid no app uses,
    /// so `AXUIElementGetPid` tells the windows apart.
    nonisolated static func element(_ index: Int) -> AXUIElement { AXUIElementCreateApplication(Int32(70_000 + index)) }

    static let app = WindowSwitchTarget(pid: Int32.max - 11, bundleID: "com.example.editor", name: "Editor")
    let source: SystemOpenWindows
    private let raised = Raised()
    private let activations = Activations()
    /// pids the switch activated, in order.
    var activated: [Int32] { activations.pids }

    /// pids of the elements the switch brought forward, in order.
    var broughtForward: [Int32] { raised.pids }

    init(titles: [String]) {
        let app = Self.app, raised = raised, activations = activations
        let windows = titles.map { WindowSwitchApp.Window(title: $0) }
        source = SystemOpenWindows(
            runningApps: { [app] },
            readScreen: { WindowSwitchScreen(frontToBack: [app.pid], withWindows: [app.pid]) },
            readApp: { target, _ in
                (WindowSwitchApp(pid: target.pid, bundleID: target.bundleID, name: target.name, windows: windows),
                 windows.indices.map { AXElementBox(element: Self.element($0)) })
            },
            bringForward: { box in raised.add(box.element); return true },
            activate: { activations.pids.append($0) })
    }

    @MainActor final class Activations { var pids: [Int32] = [] }

    final class Raised: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Int32] = []
        var pids: [Int32] { lock.withLock { list } }
        func add(_ element: AXUIElement) {
            let pid = AXUIElementGetPidOf(element)
            lock.withLock { list.append(pid) }
        }
    }
}
