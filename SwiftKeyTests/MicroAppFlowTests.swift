import AppKit
import SwiftKeyCore
@testable import SwiftKeyLauncher
@testable import SwiftKeyRuntime
import XCTest
@testable import SwiftKey

/// The start path of a micro-app with a temporary config: folder, approvals, runner, result rules
/// and the real launcher flow. Its panels stay off screen, with a private pasteboard and the
/// host's approval store in a temporary directory.
@MainActor
final class MicroAppFlowTests: XCTestCase {
    private var directory: URL!
    private var configURL: URL!
    private var environment: [String: String] { [AppPaths.environmentKey: configURL.path] }
    private var paths: AppPaths { AppPaths(environment: environment, isDebugBuild: true) }
    private var pasteboard: NSPasteboard!
    private var menuRunner: MenuRunner?

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("swiftkey-flow-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        configURL = directory.appendingPathComponent("swiftkey-test.yaml")
        pasteboard = NSPasteboard(name: NSPasteboard.Name("com.ameba.SwiftKey.tests." + UUID().uuidString))
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    private var example: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packages/SwiftKeyCore/docs/micro-apps/examples/format-json.yaml")
    }

    private func runner(timeLimit: TimeInterval = 20, outputLimit: Int = MicroAppRunRules.outputLimit) -> MicroAppRunner {
        var runner = MicroAppRunner()
        runner.path = { "/usr/bin:/bin:/usr/sbin:/sbin" }
        runner.environment = [:]
        runner.workingDirectory = directory.path
        runner.timeLimit = timeLimit
        runner.outputLimit = outputLimit
        return runner
    }

    private func app(_ command: String, to: [MicroApp.OutputTarget] = [.panel]) -> MicroApp {
        MicroApp(id: "test", description: "Test", input: .clipboard, command: command, output: .init(targets: to, style: .console))
    }

    /// A store over the temporary micro-apps folder with these files in it.
    private func store(_ files: [String: String]) throws -> MicroAppStore {
        let store = MicroAppStore(configURL: configURL, environment: environment)
        try FileManager.default.createDirectory(at: store.folderURL, withIntermediateDirectories: true)
        for (name, text) in files {
            try text.write(to: store.folderURL.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        return store
    }

    /// An approval store in the temporary folder with the working micro-apps of `catalog` approved.
    private func approvals(approving catalog: MicroAppCatalog) throws -> ApprovalStore {
        let store = ApprovalStore(url: paths.url(for: "approvals.json"))
        for entry in catalog.entries {
            guard let app = entry.app else { continue }
            try store.approveMicro(id: app.id, hash: entry.contentHash)
        }
        return store
    }

    private func flow(_ catalog: MicroAppCatalog, approvals: ApprovalStore) -> MicroAppFlowController {
        let launcherApprovals = MicroAppApprovalStore(url: MicroAppApprovalStore.defaultURL(environment: environment))
        launcherApprovals.readHost = { approvals.load(); return approvals.approvals.micro }
        launcherApprovals.approveHost = { try approvals.approveMicro(id: $0, hash: $1) }
        let flow = MicroAppFlowController(approvals: launcherApprovals,
                                          values: MicroAppValueStore(url: MicroAppValueStore.defaultURL(environment: environment)),
                                          runner: runner(), pasteboard: pasteboard, presentsWindow: false, frontmost: { nil },
                                          linkNotice: MicroAppLinkNoticeStore(url: MicroAppLinkNoticeStore.defaultURL(environment: environment)))
        flow.setCatalog(catalog)
        addTeardownBlock { @MainActor in flow.close() }
        return flow
    }

    /// Waits until the flow shows a result panel.
    private func waitForResult(_ flow: MicroAppFlowController, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if case .result = flow.session.state { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("no result panel", file: file, line: line)
    }

    private static let upper = """
    format: ting.microapp/2
    description: Upper case.
    input: clipboard
    command: tr a-z A-Z
    output:
      to: [clipboard]

    """

    private static let failing = """
    format: ting.microapp/2
    description: Fails.
    input: none
    command: echo broken >&2; exit 3
    output:
      to: [panel]

    """

    /// A failed start returns immediately, leaving either a toast or an error panel.
    private func finish(_ flow: MicroAppFlowController, _ start: LaunchaMicroStart) async -> (LauncherRunResult, String) {
        var toast: String?
        flow.onToast = { toast = $0 }
        let outcome = await flow.run(start)
        if case .result(let content) = flow.session.state {
            XCTAssertTrue(content.isError)
            flow.handle(.escape)
            return (outcome, content.text)
        }
        return (outcome, toast ?? "")
    }

    // MARK: Files and approvals

    func testApprovalsAndValuesSitNextToTheConfigNotInTheFolderOrConfig() {
        let store = MicroAppStore(configURL: configURL, environment: environment)
        XCTAssertEqual(store.folderURL.path, configURL.path + ".micro")
        XCTAssertEqual(MicroAppValueStore.defaultURL(environment: environment), paths.url(for: "micro-values.json"))
        for name in ["approvals.json", "micro-values.json"] {
            let url = paths.url(for: name)
            XCTAssertEqual(url.path, configURL.path + "." + name)
            XCTAssertFalse(url.path.hasPrefix(store.folderURL.path + "/"))
            XCTAssertNotEqual(url, configURL)
        }
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertEqual(AppPaths(environment: [:], home: home).url(for: "approvals.json").path,
                       "/Users/someone/Library/Application Support/SwiftKey/approvals.json")
    }

    func testFormatJSONIsApprovedOnceAndAskedAgainAfterAnEdit() async throws {
        let store = try store([:])
        let fileURL = store.folderURL.appendingPathComponent("format-json.yaml")
        try FileManager.default.copyItem(at: example, to: fileURL)
        let approvalsURL = paths.url(for: "approvals.json")
        var approvals = ApprovalStore(url: approvalsURL)

        // First start: not approved; the hash is the file's own bytes.
        var catalog = store.load()
        guard case .working(let app, let entry) = catalog.resolve("format-json") else { return XCTFail("the example must load") }
        XCTAssertEqual(entry.contentHash, MicroAppApprovals.hash(try Data(contentsOf: fileURL)))
        let first = flow(catalog, approvals: approvals)
        first.folderDisplay = { store.displayPath }
        pasteboard.clearContents()
        pasteboard.setString(#"{"b":1,"a":[1,2]}"#, forType: .string)
        var outcome: LauncherRunResult?
        first.start(id: app.id) { outcome = $0 }
        let displayedFile = store.displayPath + "/format-json.yaml"
        XCTAssertEqual(first.session.state, .approval(app, file: displayedFile))
        XCTAssertEqual(app.approvalText, try String(contentsOf: fileURL, encoding: .utf8))
        XCTAssertFalse(approvals.approvals.micro.isApproved(id: app.id, hash: entry.contentHash))
        XCTAssertFalse(FileManager.default.fileExists(atPath: approvalsURL.path))

        first.handle(.commandEnter)
        await waitForResult(first)
        XCTAssertEqual(outcome, .ran(true))
        XCTAssertEqual(pasteboard.string(forType: .string), "{\n  \"a\": [\n    1,\n    2\n  ],\n  \"b\": 1\n}")
        guard case .result(let content) = first.session.state else { return XCTFail("expected the result panel") }
        XCTAssertEqual(content.text, pasteboard.string(forType: .string))
        XCTAssertEqual(content.notes, ["Copied"])
        XCTAssertEqual(content.style, .code)

        // Second start, also after a restart of SwiftKey: approved.
        approvals = ApprovalStore(url: approvalsURL)
        first.close()
        XCTAssertTrue(approvals.approvals.micro.isApproved(id: app.id, hash: entry.contentHash))
        let restarted = flow(catalog, approvals: approvals)
        restarted.folderDisplay = { store.displayPath }
        restarted.start(id: app.id)
        XCTAssertEqual(restarted.session.state, .working(app))
        await waitForResult(restarted)

        // Any edit asks again.
        try (String(contentsOf: fileURL, encoding: .utf8) + "# edited\n").write(to: fileURL, atomically: true, encoding: .utf8)
        catalog = store.load()
        guard case .working(let editedApp, let edited) = catalog.resolve("format-json") else { return XCTFail("the edited file must load") }
        restarted.setCatalog(catalog)
        restarted.start(id: app.id)
        XCTAssertEqual(restarted.session.state, .approval(editedApp, file: displayedFile))
        XCTAssertFalse(approvals.approvals.micro.isApproved(id: app.id, hash: edited.contentHash))

        // The approval is not in the folder and not in the config.
        let stored = try String(contentsOf: approvalsURL, encoding: .utf8)
        XCTAssertTrue(stored.contains(entry.contentHash))
        XCTAssertFalse(FileManager.default.fileExists(atPath: configURL.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folderURL.path), ["format-json.yaml"])
    }

    func testTheApprovalWindowShowsTheWholeMicroApp() throws {
        let catalog = try store(["upper.yaml": Self.upper]).load()
        guard case .working(let app, let entry) = catalog.resolve("upper") else { return XCTFail("upper must load") }
        let approvals = ApprovalStore(url: paths.url(for: "approvals.json"))
        let flow = flow(catalog, approvals: approvals)
        flow.folderDisplay = { "~/micro" }
        var outcome: LauncherRunResult?
        flow.start(id: "upper") { outcome = $0 }
        guard case .approval(let shown, let file) = flow.session.state else { return XCTFail("expected approval") }
        XCTAssertEqual(shown, app)
        XCTAssertEqual(shown.id, "upper")
        XCTAssertEqual(shown.approvalText, "tr a-z A-Z")
        XCTAssertEqual(file, "~/micro/upper.yaml")
        XCTAssertFalse(try XCTUnwrap(flow.flowPanel).isVisible)
        flow.handle(.enter)
        XCTAssertEqual(flow.session.state, .approval(app, file: file))
        XCTAssertNil(outcome)
        flow.handle(.escape)
        XCTAssertEqual(outcome, .notRun)
        XCTAssertFalse(approvals.approvals.micro.isApproved(id: app.id, hash: entry.contentHash))
    }

    // MARK: The flow

    func testAnApprovedMicroAppRunsAndReportsSuccess() async throws {
        let catalog = try store(["upper.yaml": Self.upper]).load()
        let flow = flow(catalog, approvals: try approvals(approving: catalog))
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)

        let outcome = await flow.run(.id("upper"))
        XCTAssertEqual(outcome, .ran(true))
        XCTAssertEqual(pasteboard.string(forType: .string), "HELLO")
        XCTAssertFalse(flow.isOpen)
    }

    func testAFailedRunReportsFailureWhileItsErrorIsStillOpen() async throws {
        let catalog = try store(["failing.yaml": Self.failing]).load()
        let flow = flow(catalog, approvals: try approvals(approving: catalog))
        let outcome = await flow.run(.id("failing"))
        XCTAssertEqual(outcome, .ran(false))
        guard case .result(let content) = flow.session.state else { return XCTFail("expected the result panel") }
        XCTAssertTrue(content.isError)
        XCTAssertTrue(content.text.contains("broken"))
        flow.handle(.escape)
        XCTAssertFalse(flow.isOpen)
    }

    func testAMissingMicroAppShowsAnErrorAndNeverRuns() async throws {
        let catalog = try store([:]).load()
        let flow = flow(catalog, approvals: try approvals(approving: catalog))
        flow.folderDisplay = { "~/micro" }
        let (outcome, message) = await finish(flow, .id("nothing"))
        XCTAssertTrue(message.contains("`nothing` not found in ~/micro"), message)
        XCTAssertEqual(outcome, .notRun)
    }

    func testABrokenFileShowsItsOwnErrors() async throws {
        let catalog = try store(["bad.yaml": "format: nope\n"]).load()
        let flow = flow(catalog, approvals: try approvals(approving: catalog))
        let (outcome, message) = await finish(flow, .file("bad.yaml"))
        XCTAssertTrue(message.contains("bad.yaml"), message)
        XCTAssertEqual(outcome, .notRun)
    }

    func testAStartClosesTheOpenFlowWhichEndsWithItsOwnOutcome() async throws {
        let catalog = try store(["failing.yaml": Self.failing, "upper.yaml": Self.upper]).load()
        let flow = flow(catalog, approvals: try approvals(approving: catalog))
        let first = await flow.run(.id("failing"))
        guard case .result(let content) = flow.session.state else { return XCTFail("expected the first result") }
        XCTAssertTrue(content.isError)
        pasteboard.clearContents()
        pasteboard.setString("abc", forType: .string)
        let second = await flow.run(.id("upper"))
        XCTAssertEqual(second, .ran(true))
        XCTAssertEqual(first, .ran(false))
        XCTAssertFalse(flow.isOpen)
        XCTAssertEqual(pasteboard.string(forType: .string), "ABC")
    }

    // MARK: The gate and the menu

    /// The gate holds its runner weakly. Route it to the isolated flow instead of starting the global launcher.
    @MainActor
    private final class MenuRunner: MicroAppRunning {
        let flow: MicroAppFlowController
        init(_ flow: MicroAppFlowController) { self.flow = flow }

        func run(id: String, path: [String]) async -> MicroAppOutcome { await run(.id(id)) }
        func run(file: String) async -> MicroAppOutcome { await run(.file(file)) }

        private func run(_ start: LaunchaMicroStart) async -> MicroAppOutcome {
            switch await flow.run(start) {
            case .notRun: .notRun
            case .ran(let succeeded): .ran(succeeded: succeeded)
            }
        }
    }

    private func menu(_ catalog: MicroAppCatalog) throws -> (ApprovalGate, MicroAppFlowController) {
        let gate = ApprovalGate(store: try approvals(approving: catalog))
        let flow = flow(catalog, approvals: gate.store)
        menuRunner = MenuRunner(flow)
        gate.microApps = menuRunner
        return (gate, flow)
    }

    func testAMicroAppItemRunsThroughTheGateAndCountsOnlyWhenItRan() async throws {
        let catalog = try store(["upper.yaml": Self.upper, "failing.yaml": Self.failing]).load()
        let (gate, flow) = try menu(catalog)

        pasteboard.clearContents()
        pasteboard.setString("x", forType: .string)
        let item = MenuItem(key: "u", title: "Upper", action: "micro://upper")
        XCTAssertTrue(gate.pendingCode(for: [item], path: []).isEmpty)
        let ran = await gate.run(item, path: [])
        XCTAssertTrue(ran)
        XCTAssertEqual(pasteboard.string(forType: .string), "X")

        let failingRan = await gate.run(MenuItem(key: "f", title: "Fails", action: "micro://failing"), path: [])
        XCTAssertFalse(failingRan)
        guard case .result(let content) = flow.session.state else { return XCTFail("expected the failure panel") }
        XCTAssertTrue(content.isError)
        flow.handle(.escape)
    }

    func testABatchRunsItsMicroAppsOneAfterAnother() async throws {
        let second = Self.upper.replacingOccurrences(of: "tr a-z A-Z", with: "tr -d a-z | tr A-Z a-z; printf !")
        let catalog = try store(["upper.yaml": Self.upper, "lower.yaml": second]).load()
        let (gate, _) = try menu(catalog)
        pasteboard.clearContents()
        pasteboard.setString("MiXeD", forType: .string)
        let ran = await gate.runBatch([MenuItem(key: "1", title: "Upper", action: "micro://upper"),
                                       MenuItem(key: "2", title: "Lower", action: "micro://lower")], path: [])
        XCTAssertTrue(ran)
        // The second ran on the first's result: both ran, in order.
        XCTAssertEqual(pasteboard.string(forType: .string), "mixed!")
    }

    func testMicroAppItemsHaveNoActionClosureButAnID() {
        let item = MenuItem(key: "j", title: "JSON", action: "micro://format-json")
        XCTAssertNil(item.actionClosure)
        XCTAssertEqual(item.microAppID, "format-json")
        XCTAssertNil(MenuItem(key: "j", title: "JSON", action: "micro:// ").microAppID)
        XCTAssertNil(MenuItem(key: "j", title: "JSON", action: "shell://true").microAppID)
    }

    // MARK: Results

    func testFormatJSONOnBadInputFailsInThePanel() async {
        let app = MicroAppCatalog.load([("format-json.yaml", (try? String(contentsOf: example, encoding: .utf8)) ?? "")]).apps.first
        guard let app else { return XCTFail("the example must load") }
        let result = await runner().run(app, stdin: "not json")
        let plan = MicroAppResultPlan.make(app: app, result: result)
        XCTAssertNil(plan.clipboard)
        guard case .panel(let content) = plan.show else { return XCTFail("expected the result panel") }
        XCTAssertTrue(content.isError)
        XCTAssertEqual(content.style, .console)
        XCTAssertTrue(content.notes.first?.hasPrefix("exit ") == true)
        XCTAssertFalse(content.text.isEmpty)
    }

    func testLongOutputShowsTheCutNote() async {
        let app = app("yes swiftkey | head -c 100000", to: [.panel])
        let plan = MicroAppResultPlan.make(app: app, result: await runner(outputLimit: 1000).run(app), outputLimit: 1000)
        guard case .panel(let content) = plan.show else { return XCTFail("expected the result panel") }
        XCTAssertEqual(content.notes, ["output cut at 1000 bytes"])
        XCTAssertLessThanOrEqual(content.text.utf8.count, 1000)
    }

    func testTimeoutShowsStoppedWithPartialOutput() async {
        let app = app("echo before; sleep 30", to: [.clipboard])
        let runner = runner(timeLimit: 0.5)
        let plan = MicroAppResultPlan.make(app: app, result: await runner.run(app), timeLimit: 0.5)
        XCTAssertNil(plan.clipboard)
        guard case .panel(let content) = plan.show else { return XCTFail("expected the result panel") }
        XCTAssertEqual(content.notes, ["stopped after 1 s"])
        XCTAssertEqual(content.text, "before")
        XCTAssertEqual(MicroAppResultPlan.timeoutNote(), "stopped after 60 s")
    }

    func testEscDuringTheRunStopsSilently() async {
        let app = app("sleep 30; echo late", to: [.clipboard])
        let runner = runner()
        let task = Task { await runner.run(app) }
        try? await Task.sleep(nanoseconds: 200_000_000)
        task.cancel()
        let plan = MicroAppResultPlan.make(app: app, result: await task.value)
        XCTAssertEqual(plan, MicroAppResultPlan(show: .nothing))
    }
}

/// The key-equivalent path of the flow panel: AppKit sends ⌘ shortcuts there before `sendEvent`.
@MainActor
final class MicroAppFlowPanelKeyTests: XCTestCase {
    private func keyDown(_ keyCode: UInt16, _ characters: String, flags: NSEvent.ModifierFlags = .command) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: keyCode)!
    }

    private func press(_ event: NSEvent) -> (handled: Bool, keys: [MicroAppFlowPanel.Key]) {
        let panel = MicroAppFlowPanel()
        var keys: [MicroAppFlowPanel.Key] = []
        panel.onKey = { keys.append($0) }
        let handled = panel.performKeyEquivalent(with: event)
        return (handled, keys)
    }

    func testCommandReturnConfirms() {
        let result = press(keyDown(36, "\r"))
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.keys, [.commandEnter])
    }

    func testCommandKeypadEnterConfirms() {
        let result = press(keyDown(76, "\u{3}"))
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.keys, [.commandEnter])
    }

    func testCommandQIsSwallowed() {
        let result = press(keyDown(12, "q"))
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.keys, [])
    }

    func testCommandShiftReturnIsSwallowedWithoutConfirming() {
        let result = press(keyDown(36, "\r", flags: [.command, .shift]))
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.keys, [])
    }
}

/// launcha lists micro-apps from the catalog and counts a micro-app start in its history only
/// when it ran: not when it could not start or its run failed.
@MainActor
final class LaunchaMicroAppTests: XCTestCase {
    private var directory: URL!
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("swiftkey-launcha-micro-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        pasteboard = NSPasteboard(name: NSPasteboard.Name("com.ameba.SwiftKey.tests." + UUID().uuidString))
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    private static let upper = """
    format: ting.microapp/2
    name: Upper case
    description: Upper case.
    input: clipboard
    command: tr a-z A-Z
    output:
      to: [clipboard]

    """

    private static let failing = """
    format: ting.microapp/2
    name: Always fails
    description: Fails.
    input: none
    command: exit 3
    output:
      to: [clipboard]

    """

    private static let secret = """
    format: ting.microapp/2
    description: Hidden.
    hidden: true
    input: none
    command: echo hi

    """

    private func catalog() -> MicroAppCatalog {
        MicroAppCatalog.load([("upper.yaml", Self.upper), ("failing.yaml", Self.failing), ("secret.yaml", Self.secret),
                              ("bad.yaml", "format: nope\n")])
    }

    private final class Opener: LaunchaOpening {
        var revealed: URL?
        func openApp(at url: URL, name: String) async -> LaunchOutcome { .failed }
        func openFile(_ url: URL, name: String) async -> LaunchOutcome { .failed }
        func reveal(_ url: URL) -> LaunchOutcome {
            revealed = url
            return .revealed
        }
    }

    private func model(opener: Opener? = nil) -> LaunchaModel {
        let home = directory!
        let apps = home.appendingPathComponent("Applications")
        try? FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        return LaunchaModel(
            opener: opener ?? Opener(), historyStore: LaunchaHistoryStore(url: home.appendingPathComponent("history.json")),
            consent: LaunchaConsentStore(url: home.appendingPathComponent("consent.json")), home: home,
            makeServices: { policy in
                LaunchaModel.Services(index: LaunchaAppIndex(home: home, protectedFolders: policy, roots: [apps]),
                                      spotlight: LaunchaSpotlight(home: home, protectedFolders: policy, debounce: .zero) { _ in [] })
            })
    }

    private func connect(_ model: LaunchaModel, catalog: MicroAppCatalog) throws -> MicroAppFlowController {
        let approvals = MicroAppApprovalStore(url: directory.appendingPathComponent("micro-approvals.json"))
        for entry in catalog.entries {
            if let app = entry.app { try approvals.approve(id: app.id, hash: entry.contentHash) }
        }
        var runner = MicroAppRunner()
        runner.path = { "/usr/bin:/bin:/usr/sbin:/sbin" }
        runner.environment = [:]
        runner.workingDirectory = directory.path
        let flow = MicroAppFlowController(approvals: approvals,
                                          values: MicroAppValueStore(url: directory.appendingPathComponent("values.json")),
                                          runner: runner, pasteboard: pasteboard, presentsWindow: false, frontmost: { nil },
                                          linkNotice: MicroAppLinkNoticeStore(url: directory.appendingPathComponent("notice.json")))
        flow.setCatalog(catalog)
        addTeardownBlock { @MainActor in flow.close() }
        model.setMicroApps(catalog.launchaCandidates(bindings: []), folder: directory)
        model.onStartMicro = { start in await flow.run(start) }
        return flow
    }

    private func count(_ model: LaunchaModel, _ id: String) async -> Int {
        await model.historyStore.load().history.recentCount(id: id, now: Date())
    }

    func testMicroAppsAreListedExceptHiddenOnesWithBrokenFilesMarked() {
        let model = model()
        model.setMicroApps(catalog().launchaCandidates(bindings: []), folder: directory)
        model.open()
        addTeardownBlock { @MainActor in model.close() }
        model.query = "upper"
        XCTAssertEqual(model.rows.first?.name, "Upper case")
        XCTAssertTrue(model.rows.first?.isMicro == true)
        XCTAssertEqual(model.rows.first?.url, directory.appendingPathComponent("upper.yaml"))
        model.query = "bad"
        XCTAssertEqual(model.rows.first?.isWorking, false)
        XCTAssertTrue(model.rows.first?.detail.hasPrefix("Not working:") == true)
        model.query = "secret"
        XCTAssertFalse(model.rows.contains { $0.isMicro })
    }

    func testChoosingAMicroAppStartsItAndRevealShowsItsFile() async throws {
        let opener = Opener()
        let model = model(opener: opener)
        defer { model.close() }
        let flow = try connect(model, catalog: catalog())
        let file = directory.appendingPathComponent("upper.yaml")
        pasteboard.clearContents()
        pasteboard.setString("start", forType: .string)
        model.open()
        model.query = "upper"
        XCTAssertEqual(model.selectedRow?.id, "micro:upper")
        XCTAssertEqual(model.selectedRow?.kind, .micro(file: file, start: .id("upper"), isWorking: true))
        let started = await model.activateSelection()
        XCTAssertEqual(started, .opened)
        XCTAssertEqual(pasteboard.string(forType: .string), "START")
        XCTAssertNil(opener.revealed)

        pasteboard.clearContents()
        pasteboard.setString("reveal", forType: .string)
        model.open()
        model.query = "upper"
        let revealed = await model.activateSelection(reveal: true)
        XCTAssertEqual(revealed, .revealed)
        XCTAssertEqual(opener.revealed, file)
        XCTAssertEqual(pasteboard.string(forType: .string), "reveal")
        XCTAssertFalse(flow.isOpen)
        let launches = await count(model, "micro:upper")
        XCTAssertEqual(launches, 1)
    }

    func testAStartCountsOnlyWhenTheMicroAppRan() async throws {
        let model = model()
        defer { model.close() }
        let flow = try connect(model, catalog: catalog())

        pasteboard.clearContents()
        pasteboard.setString("abc", forType: .string)
        model.open()
        model.query = "upper"
        let success = await model.activateSelection()
        XCTAssertEqual(success, .opened)
        XCTAssertEqual(pasteboard.string(forType: .string), "ABC")
        let ran = await count(model, "micro:upper")
        XCTAssertEqual(ran, 1)

        model.open()
        model.query = "Always fails"
        XCTAssertEqual(model.selectedRow?.id, "micro:failing")
        let failure = await model.activateSelection()
        XCTAssertEqual(failure, .failed)
        guard case .result(let content) = flow.session.state else { return XCTFail("expected the failure panel") }
        XCTAssertTrue(content.isError)
        XCTAssertTrue(content.notes.contains("exit 3"))
        flow.handle(.escape)
        let failed = await count(model, "micro:failing")
        XCTAssertEqual(failed, 0)

        // A broken file shows its errors and is not counted either.
        var message: String?
        flow.onToast = { message = $0 }
        model.open()
        model.query = "bad"
        XCTAssertEqual(model.selectedRow?.id, "micro-file:bad.yaml")
        let broken = await model.activateSelection()
        XCTAssertEqual(broken, .failed)
        if case .result(let error) = flow.session.state {
            XCTAssertTrue(error.isError)
            message = error.text
            flow.handle(.escape)
        }
        XCTAssertTrue(try XCTUnwrap(message).contains("bad.yaml"))
        let brokenCount = await count(model, "micro-file:bad.yaml")
        XCTAssertEqual(brokenCount, 0)
    }
}
