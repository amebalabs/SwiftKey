import Foundation
import os
import SwiftKeyCore

/// A shell command or dynamic menu waiting for approval.
struct PendingCode: Equatable, Identifiable {
    var request: CodeRequest
    var title: String
    var path: String
    var origin: String

    var text: String { request.content }
    var id: String { request.kind.rawValue + ":" + request.hash }
}

/// The launcher verifies the micro-app and its libraries in its own flow before running it.
@MainActor
protocol MicroAppRunning: AnyObject {
    /// Starts the micro-app `id` and returns when its flow has ended.
    func run(id: String, path: [String]) async -> MicroAppOutcome
    /// Starts the micro-app file `file` of the folder, as launcha starts a broken file, and
    /// returns when its flow has ended.
    func run(file: String) async -> MicroAppOutcome
}

/// How a micro-app start ended.
enum MicroAppOutcome: Equatable {
    /// It never ran: missing or broken, not approved, or closed before it ran.
    case notRun
    /// It ran and finished; `succeeded` is false when a step failed, timed out or was stopped.
    case ran(succeeded: Bool)

    var succeeded: Bool { self == .ran(succeeded: true) }
}

/// Asks the person to approve commands.
@MainActor
protocol ApprovalPrompt: Sendable {
    func ask(_ pending: [PendingCode]) async -> Bool
}

/// The one way SwiftKey runs code from the config. A `shell://` or `dynamic://` command runs only
/// after the person approved its exact text, and a micro-app only after the person approved its
/// file and libraries; every key press, item hotkey, batch, deep link, launcha start and dynamic
/// menu goes through here.
@MainActor
final class ApprovalGate: ObservableObject {
    /// Where code came from when nothing else is known: everything typed in SwiftKey's editor is
    /// approved on save, so code that still needs approval was written outside the editor.
    static let outsideOrigin = "your config file, written outside SwiftKey's editor"

    let store: ApprovalStore
    private let prompt: ApprovalPrompt
    /// Starts micro-apps; set once the micro-app flow exists.
    @MainActor weak var microApps: MicroAppRunning?
    private let logger = AppLogger.core

    /// Only stores its values, so any code can make a gate; everything after runs on the main actor.
    nonisolated init(store: ApprovalStore = ApprovalStore(), prompt: ApprovalPrompt = ApprovalWindowController()) {
        self.store = store
        self.prompt = prompt
    }

    /// The code the items run. A batch group runs its children; items made by an approved
    /// `dynamic://` script run without another approval: the script that made them could run the
    /// same code itself, so asking again would protect nothing.
    nonisolated static func requests(for items: [MenuItem]) -> [(item: MenuItem, request: CodeRequest)] {
        items.flatMap { item -> [(item: MenuItem, request: CodeRequest)] in
            if item.isGenerated { return [] }
            if item.batch == true, let children = item.submenu { return requests(for: children) }
            guard let action = item.action, let request = CodeRequest(action: action) else { return [] }
            return [(item, request)]
        }
    }

    /// The commands of `items` that still need approval, each once.
    func pendingCode(for items: [MenuItem], path: [String]) -> [PendingCode] {
        let found = Self.requests(for: items)
        let pending = store.pending(found.map(\.request))
        return pending.compactMap { request in
            guard let item = found.first(where: { $0.request == request })?.item else { return nil }
            return PendingCode(request: request, title: item.title, path: path.joined(separator: " › "),
                               origin: store.origin(of: request) ?? Self.outsideOrigin)
        }
    }

    /// True when the items may run: their code was approved before, or the person approves it now.
    @MainActor
    func authorize(_ items: [MenuItem], path: [String]) async -> Bool {
        let pending = pendingCode(for: items, path: path)
        guard !pending.isEmpty else { return true }
        guard await prompt.ask(pending) else {
            logger.info("Command approval declined for \(pending.count) command(s)")
            return false
        }
        do {
            try store.approve(pending.map(\.request))
        } catch {
            logger.error("Cannot save approvals to \(self.store.url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            notifyUser(title: "Approval not saved",
                       message: "SwiftKey will ask again next time: \(error.localizedDescription)")
        }
        return true
    }

    /// Runs an item's action once its code is approved. A micro-app runs through its flow, which
    /// asks for its own approval. True when the action ran: false when it was declined, a
    /// micro-app could not start, or a micro-app's run failed.
    @discardableResult
    @MainActor
    func run(_ item: MenuItem, path: [String]) async -> Bool {
        if let id = item.microAppID {
            return await runMicroApp(id: id, item: item, path: path)
        }
        guard let action = item.actionClosure, await authorize([item], path: path) else { return false }
        action()
        return true
    }

    /// Runs every action of a batch once all their commands are approved, with one approval for
    /// all of them. Micro-apps run after that, one after another, each with its own flow.
    @discardableResult
    @MainActor
    func runBatch(_ items: [MenuItem], path: [String]) async -> Bool {
        guard await authorize(items, path: path) else { return false }
        var ran = false
        for item in items {
            if let id = item.microAppID {
                if await runMicroApp(id: id, item: item, path: path) { ran = true }
            } else if let action = item.actionClosure {
                action()
                ran = true
            }
        }
        return ran
    }

    @MainActor
    private func runMicroApp(id: String, item: MenuItem, path: [String]) async -> Bool {
        guard let microApps else {
            logger.error("Micro-app \(id, privacy: .public) not started: micro-apps are not ready")
            return false
        }
        let outcome = await microApps.run(id: id, path: path)
        if item.notify == true, case .ran(let succeeded) = outcome {
            notifyUser(title: item.title, message: succeeded ? "Micro-app finished" : "Micro-app failed")
        }
        return outcome.succeeded
    }

    /// Approves commands the person typed in SwiftKey's editor, once the config was saved.
    func approveTyped(_ actions: [String]) throws {
        try store.approve(actions.compactMap(CodeRequest.init(action:)))
    }

    /// Records that the commands of `items` came with the snippet `name`. They still need approval.
    func recordSnippet(named name: String, items: [MenuItem]) throws {
        try store.recordOrigin("snippet “\(name)”", for: Self.allRequests(in: items))
    }

    /// Records that the commands of `items` came from the imported file `name`. They still need approval.
    func recordImportedFile(named name: String, items: [MenuItem]) throws {
        try store.recordOrigin("imported file “\(name)”", for: Self.allRequests(in: items))
    }

    /// Every command in `items` and their submenus.
    nonisolated static func allRequests(in items: [MenuItem]) -> [CodeRequest] {
        items.flatMap { item -> [CodeRequest] in
            (item.action.flatMap(CodeRequest.init(action:)).map { [$0] } ?? []) + allRequests(in: item.submenu ?? [])
        }
    }
}
