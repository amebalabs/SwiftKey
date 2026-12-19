@testable import SwiftKeyRuntime
import AppKit
import XCTest
import SwiftKeyCore
@testable import SwiftKeyLauncher

@MainActor
final class MicroAppInteractionFlowTests: XCTestCase {
    private func flow(_ steps: String, runningPanelDelay: Duration = .zero, start: Bool = true) throws -> MicroAppFlowController {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ting-interaction-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let catalog = MicroAppCatalog.load([("dialog.yaml", "format: ting.microapp/2\ndescription: Dialog.\ninput: none\nsteps:\n" + steps + "\noutput:\n  to: [panel, clipboard]\n")])
        let entry = try XCTUnwrap(catalog.entries.first)
        XCTAssertEqual(entry.issues, [])
        let approvals = MicroAppApprovalStore(url: directory.appendingPathComponent("approvals.json"))
        try approvals.approve(id: "dialog", hash: entry.contentHash)
        let pasteboard = NSPasteboard(name: .init("com.ameba.SwiftKey.tests." + UUID().uuidString))
        addTeardownBlock { @MainActor in pasteboard.releaseGlobally() }
        pasteboard.setString("unchanged", forType: .string)
        var runner = MicroAppRunner()
        runner.path = { "/usr/bin:/bin" }
        runner.environment = [:]
        let flow = MicroAppFlowController(approvals: approvals,
            values: MicroAppValueStore(url: directory.appendingPathComponent("values.json")),
            runner: runner, pasteboard: pasteboard, presentsWindow: false)
        addTeardownBlock { @MainActor in flow.close() }
        flow.runningPanelDelay = runningPanelDelay
        flow.setCatalog(catalog)
        if start { flow.start(id: "dialog") }
        return flow
    }

    private func waitForQuestion(_ flow: MicroAppFlowController) async throws -> MicroAppInteractionModel {
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            if case .interaction = flow.session.state, let model = flow.session.interaction { return model }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw XCTUnwrapFailure()
    }

    private struct XCTUnwrapFailure: Error {}

    func testMenuRunUsesHostApprovalsAndReturnsTheActualOutcome() async throws {
        let flow = try flow("  - text: approved\n", start: false)
        var host = MicroAppApprovals()
        flow.approvals.readHost = { host }
        flow.approvals.approveHost = { host.approve(id: $0, hash: $1) }

        func runToApproval() async throws -> Task<LauncherRunResult, Never> {
            let task = Task { await flow.run(.id("dialog")) }
            let end = Date().addingTimeInterval(3)
            while Date() < end {
                if case .approval = flow.session.state { return task }
                try await Task.sleep(for: .milliseconds(10))
            }
            flow.close()
            throw XCTUnwrapFailure()
        }

        // The standalone store already trusts dialog. The host does not.
        let cancelled = try await runToApproval()
        flow.handle(.enter)
        XCTAssertTrue(host.approvals.isEmpty)
        flow.handle(.escape)
        let cancelledResult = await cancelled.value
        XCTAssertEqual(cancelledResult, .notRun)
        XCTAssertEqual(flow.pasteboard.string(forType: .string), "unchanged")

        let approved = try await runToApproval()
        flow.handle(.commandEnter)
        let approvedResult = await approved.value
        XCTAssertEqual(approvedResult, .ran(true))
        XCTAssertNotNil(host.approvals["dialog"])
        XCTAssertEqual(flow.pasteboard.string(forType: .string), "approved")

        flow.close()
        flow.pasteboard.clearContents()
        let repeatRun = Task { await flow.run(.id("dialog")) }
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            if case .approval = flow.session.state { break }
            if case .result = flow.session.state, flow.pasteboard.string(forType: .string) == "approved" { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        flow.close()
        let repeatedResult = await repeatRun.value
        XCTAssertEqual(repeatedResult, .ran(true))
    }

    func testAskThenChooseThenResultWithoutShowingAWindow() async throws {
        let flow = try flow("""
          - ask: Topic
            id: topic
          - text: |
              One
              Two
          - choose: Pick ${steps.topic}
          - text: ${steps.topic}|${input}
        """)
        let ask = try await waitForQuestion(flow)
        flow.handle(.enter)
        XCTAssertNotNil(ask.error)
        XCTAssertNotNil(flow.session.interaction)
        ask.text = "hello"
        flow.handle(.enter)
        let choose = try await waitForQuestion(flow)
        XCTAssertEqual(choose.request.prompt, "Pick hello")
        XCTAssertTrue(flow.flowPanel?.choosing == true)
        flow.handle(.down)
        flow.handle(.enter)
        let end = Date().addingTimeInterval(3)
        while case .working = flow.session.state, Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        guard case .result(let content) = flow.session.state else { return XCTFail("no result") }
        XCTAssertEqual(content.text, "hello|Two")
        XCTAssertNil(flow.session.interaction)
        XCTAssertFalse(try XCTUnwrap(flow.flowPanel).isVisible)
    }

    func testQuickStepsGoStraightToTheQuestionWithoutTheWorkingCard() async throws {
        let flow = try flow("  - text: |\n      One\n      Two\n  - choose: Pick\n  - text: done\n", runningPanelDelay: .milliseconds(100))
        guard case .working = flow.session.state else { return XCTFail("not working") }
        XCTAssertFalse(flow.workingCardShown)
        _ = try await waitForQuestion(flow)
        try await Task.sleep(for: flow.runningPanelDelay + .milliseconds(100))
        XCTAssertFalse(flow.workingCardShown)
        guard case .interaction = flow.session.state else { return XCTFail("the question is gone") }
        flow.handle(.enter)
        XCTAssertFalse(flow.workingCardShown)
    }

    func testZeroDelayShowsTheWorkingCardAtOnce() async throws {
        let flow = try flow("  - command: sleep 1\n")
        guard case .working = flow.session.state else { return XCTFail("not working") }
        XCTAssertTrue(flow.workingCardShown)
    }

    func testSlowStepShowsTheWorkingCardAfterTheGraceTime() async throws {
        let flow = try flow("  - command: sleep 1\n", runningPanelDelay: .milliseconds(100))
        XCTAssertFalse(flow.workingCardShown)
        try await Task.sleep(for: flow.runningPanelDelay + .milliseconds(200))
        guard case .working = flow.session.state else { return XCTFail("not working") }
        XCTAssertTrue(flow.workingCardShown)
        flow.close()
        XCTAssertFalse(flow.workingCardShown)
    }

    private let copyList = #"  - text: '[{"title": "Docs", "value": "open", "copy": "https://example.com"}, {"title": "Plain", "value": "plain"}]'"#

    func testCopyChoiceCopiesTheOptionTextAndStopsTheRun() async throws {
        let flow = try flow(copyList + "\n  - choose: Pick\n  - text: should not run\n")
        var toasts: [String] = []
        flow.onToast = { toasts.append($0) }
        _ = try await waitForQuestion(flow)
        flow.handle(.commandEnter)
        XCTAssertEqual(flow.pasteboard.string(forType: .string), "https://example.com")
        XCTAssertEqual(flow.session.state, .closed)
        XCTAssertNil(flow.session.interaction)
        XCTAssertEqual(toasts, ["Copied"])
    }

    func testCommandReturnContinuesWhenTheOptionHasNoCopyText() async throws {
        let flow = try flow(copyList + "\n  - choose: Pick\n")
        _ = try await waitForQuestion(flow)
        flow.handle(.down)
        flow.handle(.commandEnter)
        let end = Date().addingTimeInterval(3)
        while case .working = flow.session.state, Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        guard case .result(let content) = flow.session.state else { return XCTFail("no result") }
        XCTAssertEqual(content.text, "plain")
        XCTAssertEqual(flow.pasteboard.string(forType: .string), "plain")
    }

    func testEscapeCancelsAndDoesNotLeakAnOldAnswerIntoNewRun() async throws {
        let flow = try flow("  - ask: Answer\n  - text: should not run\n")
        _ = try await waitForQuestion(flow)
        flow.handle(.escape)
        XCTAssertEqual(flow.session.state, .closed)
        XCTAssertNil(flow.session.interaction)
        flow.start(id: "dialog")
        let next = try await waitForQuestion(flow)
        XCTAssertEqual(next.text, "")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(flow.session.interaction === next)
        flow.close()
    }

    func testMultilineDefaultsAndChoiceFiltering() async throws {
        let flow = try flow("  - ask: Notes\n    multiline: true\n    default: Initial\n    required: false\n")
        let model = try await waitForQuestion(flow)
        XCTAssertEqual(model.text, "Initial")
        XCTAssertTrue(flow.flowPanel?.multilineInput == true)
        model.text = "line one\nline two"
        flow.handle(.commandEnter)
        let choices = MicroAppInteractionModel(.choose(prompt: "Pick", choices: [
            .init(id: 0, title: "Report", subtitle: "PDF", value: "path"),
            .init(id: 1, title: "Question", value: "q")]))
        XCTAssertEqual(choices.filteredChoices.map(\.value), ["path", "q"])
        choices.query = "pdf"
        XCTAssertEqual(choices.filteredChoices.map(\.value), ["path"])
        choices.query = "missing"
        XCTAssertNil(choices.selectedID)
        XCTAssertNil(choices.answer())
        choices.query = ""
        XCTAssertEqual(choices.filteredChoices.map(\.value), ["path", "q"])
        choices.move(1)
        XCTAssertEqual(choices.answer(), "q")
    }
}
