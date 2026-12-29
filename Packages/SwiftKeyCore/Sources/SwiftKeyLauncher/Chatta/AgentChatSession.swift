import AppKit
import BobukCore
import SwiftUI
import UniformTypeIdentifiers

/// Composer prompt history with ↑/↓ recall, shared by every chat (`AgentChatSession` and app chats
/// over other providers) so they all recall the same way:
/// - `record(_:)` keeps the trimmed prompt, skips empty ones and an exact repeat of the latest one,
///   keeps at most `limit` entries (the oldest goes first) and ends any recall in progress.
/// - `recallPrevious(draft:)` starts only from an empty (whitespace-only) draft, which it stashes,
///   and then walks back to the oldest entry; it returns `nil` when there is nothing to recall.
/// - `recallNext()` walks forward and past the newest entry gives back the stashed draft.
public struct ChatPromptHistory: Equatable, Sendable {
    public static let defaultLimit = 50

    public let limit: Int
    public private(set) var entries: [String] = []
    private var cursor: Int?
    private var stashedDraft = ""

    public init(limit: Int = ChatPromptHistory.defaultLimit) {
        self.limit = max(1, limit)
    }

    /// True while ↑/↓ shows an entry instead of the user's own draft.
    public var isRecalling: Bool { cursor != nil }

    /// Records a sent prompt and ends any recall in progress.
    public mutating func record(_ prompt: String) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, entries.last != text {
            entries.append(text)
            if entries.count > limit { entries.removeFirst(entries.count - limit) }
        }
        endRecall()
    }

    /// ↑: the previous entry to show in the composer, or `nil` when ↑ should do its usual thing.
    public mutating func recallPrevious(draft: String) -> String? {
        guard !entries.isEmpty else { return nil }
        if let current = cursor {
            guard current > 0 else { return nil }
            cursor = current - 1
        } else {
            guard draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            stashedDraft = draft
            cursor = entries.count - 1
        }
        return cursor.map { entries[$0] }
    }

    /// ↓: the next entry, or the stashed draft past the newest one; `nil` when not recalling.
    public mutating func recallNext() -> String? {
        guard let current = cursor else { return nil }
        if current + 1 < entries.count {
            cursor = current + 1
            return entries[current + 1]
        }
        let draft = stashedDraft
        endRecall()
        return draft
    }

    /// Forgets the recall position and stashed draft, keeping the entries.
    public mutating func endRecall() {
        cursor = nil
        stashedDraft = ""
    }
}

/// Text-only chat state shared by apps; the app owns the prompt and interprets complete replies.
@MainActor @Observable public final class AgentChatSession {
    public enum Phase: Equatable { case disconnected, connecting, ready, switching, replying, stopping }
    public enum ToolAccessChoice: Equatable, Sendable {
        case allowAlways
        case allowForSession
        case deny
    }
    public struct PendingToolApproval: Equatable, Sendable {
        public let toolName: String?
        public let promptText: String
    }
    public struct Message: Identifiable {
        public let id = UUID()
        public let isUser: Bool
        public fileprivate(set) var text: String
        public fileprivate(set) var thoughts: String = ""
        public fileprivate(set) var tools: [String] = []
        public fileprivate(set) var attachmentNames: [String] = []
    }

    public private(set) var phase = Phase.disconnected
    public private(set) var models: ACPModels?
    public private(set) var efforts: ACPModels?
    public private(set) var messages: [Message] = []
    public private(set) var lastReply: String?
    public private(set) var activeTool: String?
    public private(set) var error: String?
    public private(set) var attachments: [ACPAttachment] = []
    /// Sent prompts for ↑/↓ recall; the same rules as any app chat using `ChatPromptHistory`.
    public private(set) var history = ChatPromptHistory()
    public var promptHistory: [String] { history.entries }
    /// Non-nil when the agent tried to call a tool while tools were disabled and the app wants
    /// to ask the user whether to allow tools always, for this session, or not at all.
    public private(set) var pendingToolApproval: PendingToolApproval?
    /// True when the subprocess was closed automatically after `idleTimeout` of inactivity.
    public private(set) var disconnectedForInactivity = false
    /// When set to a positive duration, closes the idle agent subprocess after that much inactivity
    /// in `.ready` state while keeping the visible transcript and draft intact. `nil` disables it.
    public var idleTimeout: Duration? {
        didSet { rescheduleIdleTimer() }
    }
    /// Called after the agent subprocess is closed due to `idleTimeout`.
    @ObservationIgnored public var onIdleDisconnect: (() -> Void)?
    /// Incremented by `requestComposerFocus()` so `AgentChatView` focuses the input field immediately.
    public private(set) var focusRequestID = 0
    public var draft = ""

    /// Requests keyboard focus on the composer text field in any attached `AgentChatView`.
    public func requestComposerFocus() {
        focusRequestID += 1
    }

    private var client: ACPClient?
    @ObservationIgnored private var replyTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var pendingChunks = ""
    @ObservationIgnored private var pendingReplyID: UUID?
    @ObservationIgnored private var declinedToolsInSession = false
    @ObservationIgnored private var lastSentAttachments: [ACPAttachment] = []
    private var generation = 0
    private let makeClient: () throws -> ACPClient
    private let preparePrompt: (String) -> String
    private let displayReply: (String) -> String
    private let missingModelsMessage: String?
    private let requiresModelCatalog: () -> Bool
    private let onToolAccessChoice: ((ToolAccessChoice) -> Void)?
    public var initialModel: String?
    public var initialEffort: String?

    /// Supply `missingModelsMessage` for agents that cannot answer without a model catalog.
    /// Pass `requiresModelCatalog` when switching between agents with different catalog behavior.
    /// Pass `initialModel` / `initialEffort` to pre-select a model and reasoning effort on connect.
    /// Pass `idleTimeout` to automatically terminate an idle agent subprocess after inactivity.
    /// Pass `onToolAccessChoice` to show an inline Allow Always / This Session / Don't Allow prompt
    /// the first time an agent attempts to call a tool in a text-only session.
    public init(makeClient: @escaping () throws -> ACPClient, preparePrompt: @escaping (String) -> String = { $0 },
                displayReply: @escaping (String) -> String = { $0 }, missingModelsMessage: String? = nil,
                requiresModelCatalog: (() -> Bool)? = nil,
                initialModel: String? = nil, initialEffort: String? = nil,
                idleTimeout: Duration? = nil,
                onToolAccessChoice: ((ToolAccessChoice) -> Void)? = nil) {
        self.makeClient = makeClient
        self.preparePrompt = preparePrompt
        self.displayReply = displayReply
        self.missingModelsMessage = missingModelsMessage
        self.requiresModelCatalog = requiresModelCatalog ?? { missingModelsMessage != nil }
        self.initialModel = initialModel
        self.initialEffort = initialEffort
        self.idleTimeout = idleTimeout
        self.onToolAccessChoice = onToolAccessChoice
    }

    public var hasDraftContent: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    public var canSend: Bool {
        guard hasDraftContent else { return false }
        if phase == .ready { return modelProblem == nil }
        return phase == .disconnected
    }

    public var canRegenerate: Bool {
        (phase == .ready || phase == .disconnected) && messages.contains(where: \.isUser)
    }

    public func addAttachment(_ attachment: ACPAttachment) {
        guard attachments.count < 8 else { return }
        attachments.append(attachment)
    }

    public func removeAttachment(id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    @discardableResult
    public func pasteImageFromPasteboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        if let png = pasteboard.data(forType: .png),
           let attachment = ACPAttachment.image(mimeType: "image/png", data: png, name: "Pasted Image.png") {
            addAttachment(attachment)
            return true
        }
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]),
           let attachment = ACPAttachment.image(mimeType: "image/png", data: png, name: "Pasted Image.png") {
            addAttachment(attachment)
            return true
        }
        return false
    }

    @discardableResult
    public func recallPreviousPrompt() -> Bool {
        guard let text = history.recallPrevious(draft: draft) else { return false }
        draft = text
        return true
    }

    @discardableResult
    public func recallNextPrompt() -> Bool {
        guard let text = history.recallNext() else { return false }
        draft = text
        return true
    }

    fileprivate var needsModelCatalog: Bool {
        missingModelsMessage != nil && requiresModelCatalog() && models?.choices.isEmpty != false
    }

    var modelProblem: String? {
        if needsModelCatalog { return missingModelsMessage }
        return missingModelsMessage != nil && requiresModelCatalog() && models?.current.isEmpty == true
            ? "Choose a model before sending." : nil
    }

    public func connect() {
        guard phase == .disconnected else { return }
        cancelIdleTimer()
        disconnectedForInactivity = false
        error = nil
        phase = .connecting
        generation += 1
        let serial = generation
        do {
            let client = try makeClient()
            self.client = client
            Task { [self] in
                do {
                    var models = try await client.connect(
                        onModels: { [weak self] models in await self?.update(models, serial: serial) },
                        onEfforts: { [weak self] efforts in await self?.updateEfforts(efforts, serial: serial) }
                    )
                    if let initialModel, !initialModel.isEmpty {
                        if let updated = try? await client.selectModel(initialModel) {
                            models = updated
                        }
                    }
                    if let initialEffort, !initialEffort.isEmpty {
                        _ = try? await client.selectEffort(initialEffort)
                    }
                    let efforts = await client.effortOptions()
                    guard serial == generation else { return }
                    self.models = models
                    self.efforts = efforts
                    phase = .ready
                    rescheduleIdleTimer()
                } catch { await failed(error, serial: serial) }
            }
        } catch {
            phase = .disconnected
            self.error = error.localizedDescription
        }
    }

    /// Resets the inactivity countdown while the session is `.ready`.
    public func noteActivity() {
        guard phase == .ready else { return }
        rescheduleIdleTimer()
    }

    public func selectModel(_ id: String) {
        guard phase == .ready, let client, id != models?.current else { return }
        cancelIdleTimer()
        let serial = generation
        phase = .switching
        error = nil
        Task {
            do {
                let models = try await client.selectModel(id)
                let efforts = await client.effortOptions()
                guard serial == generation else { return }
                self.models = models
                self.efforts = efforts
                phase = .ready
                rescheduleIdleTimer()
            } catch { await failed(error, serial: serial) }
        }
    }

    public func selectEffort(_ id: String) {
        guard phase == .ready, let client, id != efforts?.current else { return }
        cancelIdleTimer()
        let serial = generation
        phase = .switching
        error = nil
        Task {
            do {
                _ = try await client.selectEffort(id)
                let efforts = await client.effortOptions()
                guard serial == generation else { return }
                self.efforts = efforts
                phase = .ready
                rescheduleIdleTimer()
            } catch { await failed(error, serial: serial) }
        }
    }

    public func send() {
        guard canSend else { return }
        let rawText = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = rawText.isEmpty ? "See attached files." : rawText
        let outgoingAttachments = attachments
        let prompt = preparePrompt(text)
        guard prompt.utf8.count <= ACPClient.maxPromptBytes else {
            error = ACPError.promptTooLarge.localizedDescription
            return
        }
        history.record(rawText)
        lastSentAttachments = outgoingAttachments
        draft = ""
        attachments.removeAll()
        error = nil
        pendingToolApproval = nil
        lastReply = nil
        messages.append(Message(isUser: true, text: text, attachmentNames: outgoingAttachments.map(\.name)))

        if phase == .ready, let client {
            cancelIdleTimer()
            phase = .replying
            startReply(userText: text, prompt: prompt, attachments: outgoingAttachments, client: client, serial: generation)
        } else if phase == .disconnected {
            connectAndSend(userText: text, prompt: prompt, attachments: outgoingAttachments)
        }
    }

    /// Re-sends the last user message (removing the previous assistant reply if present).
    public func regenerate() {
        guard canRegenerate else { return }
        guard let lastUserIndex = messages.lastIndex(where: \.isUser) else { return }
        let userText = messages[lastUserIndex].text
        if lastUserIndex + 1 < messages.count {
            messages.removeSubrange((lastUserIndex + 1)...)
        }
        let prompt = preparePrompt(userText)
        let outgoingAttachments = lastSentAttachments
        error = nil
        pendingToolApproval = nil
        lastReply = nil
        if phase == .ready, let client {
            cancelIdleTimer()
            phase = .replying
            startReply(userText: userText, prompt: prompt, attachments: outgoingAttachments, client: client, serial: generation)
        } else if phase == .disconnected {
            connectAndSend(userText: userText, prompt: prompt, attachments: outgoingAttachments)
        }
    }

    private func connectAndSend(userText: String, prompt: String, attachments: [ACPAttachment]) {
        cancelIdleTimer()
        disconnectedForInactivity = false
        phase = .connecting
        generation += 1
        let serial = generation
        do {
            let newClient = try makeClient()
            self.client = newClient
            Task { [self] in
                do {
                    var models = try await newClient.connect(
                        onModels: { [weak self] models in await self?.update(models, serial: serial) },
                        onEfforts: { [weak self] efforts in await self?.updateEfforts(efforts, serial: serial) }
                    )
                    if let initialModel, !initialModel.isEmpty {
                        if let updated = try? await newClient.selectModel(initialModel) {
                            models = updated
                        }
                    }
                    if let initialEffort, !initialEffort.isEmpty {
                        _ = try? await newClient.selectEffort(initialEffort)
                    }
                    let efforts = await newClient.effortOptions()
                    guard serial == generation else { return }
                    self.models = models
                    self.efforts = efforts
                    if modelProblem != nil {
                        phase = .ready
                        rescheduleIdleTimer()
                        return
                    }
                    phase = .replying
                    startReply(userText: userText, prompt: prompt, attachments: attachments, client: newClient, serial: serial)
                } catch { await failed(error, serial: serial) }
            }
        } catch {
            phase = .disconnected
            self.error = error.localizedDescription
        }
    }

    private func startReply(userText: String, prompt: String, attachments: [ACPAttachment] = [], client: ACPClient, serial: Int) {
        messages.append(Message(isUser: false, text: ""))
        let replyID = messages[messages.count - 1].id
        replyTask = Task { [self] in
            do {
                let reason = try await client.prompt(prompt, attachments: attachments, onTool: { [weak self] tool in
                    await self?.setActiveTool(tool, for: replyID, serial: serial)
                }, onThought: { [weak self] thought in
                    await self?.appendThought(thought, to: replyID, serial: serial)
                }, onChunk: { [weak self] chunk in
                    await self?.append(chunk, to: replyID, serial: serial)
                })
                guard serial == generation else { return }
                flushChunks(serial: serial)
                activeTool = nil
                let reply = messages.last?.text ?? ""
                if phase != .stopping {
                    if reason == "end_turn", !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        lastReply = reply
                        messages[messages.count - 1].text = displayReply(reply)
                    } else if reason != "cancelled" {
                        error = reply.isEmpty ? "The agent did not return a reply. Try again." : "The agent stopped before completing its reply."
                    }
                }
                discardEmptyReply()
                phase = .ready
                rescheduleIdleTimer()
            } catch is CancellationError {
                guard serial == generation else { return }
                flushChunks(serial: serial)
                activeTool = nil
                discardEmptyReply()
                phase = .ready
                rescheduleIdleTimer()
            } catch {
                let observedTool = activeTool
                if serial == generation {
                    flushChunks(serial: serial)
                    activeTool = nil
                    discardEmptyReply()
                }
                if let acpError = error as? ACPError,
                   acpError == .unexpectedTool,
                   onToolAccessChoice != nil,
                   !declinedToolsInSession {
                    await requestToolApproval(toolName: observedTool, promptText: userText, serial: serial)
                } else {
                    await failed(error, serial: serial)
                }
            }
        }
    }

    private func requestToolApproval(toolName: String?, promptText: String, serial: Int) async {
        guard serial == generation else { return }
        cancelIdleTimer()
        let failedClient = client
        client = nil
        models = nil
        phase = .disconnected
        disconnectedForInactivity = false
        activeTool = nil
        error = nil
        pendingToolApproval = PendingToolApproval(toolName: toolName, promptText: promptText)
        if let last = messages.last, !last.isUser {
            messages.removeLast()
        }
        await failedClient?.close()
    }

    /// Resolves a pending tool-access prompt. Allowing reconnects with updated capabilities and
    /// automatically retries the interrupted user message without duplicating it in the transcript.
    public func resolveToolApproval(_ choice: ToolAccessChoice) {
        guard let pending = pendingToolApproval else { return }
        pendingToolApproval = nil
        switch choice {
        case .allowAlways, .allowForSession:
            onToolAccessChoice?(choice)
            reconnectAndRetry(userText: pending.promptText)
        case .deny:
            declinedToolsInSession = true
            onToolAccessChoice?(.deny)
            connect()
        }
    }

    private func reconnectAndRetry(userText: String) {
        cancelIdleTimer()
        disconnectedForInactivity = false
        error = nil
        phase = .connecting
        generation += 1
        let serial = generation
        let previous = client
        client = nil
        models = nil
        Task { [self] in
            await previous?.close()
            guard serial == generation else { return }
            do {
                let nextClient = try makeClient()
                self.client = nextClient
                var models = try await nextClient.connect(
                    onModels: { [weak self] models in await self?.update(models, serial: serial) },
                    onEfforts: { [weak self] efforts in await self?.updateEfforts(efforts, serial: serial) }
                )
                if let initialModel, !initialModel.isEmpty {
                    if let updated = try? await nextClient.selectModel(initialModel) {
                        models = updated
                    }
                }
                if let initialEffort, !initialEffort.isEmpty {
                    _ = try? await nextClient.selectEffort(initialEffort)
                }
                guard serial == generation else { return }
                self.models = models
                let prompt = preparePrompt(userText)
                guard prompt.utf8.count <= ACPClient.maxPromptBytes else {
                    phase = .ready
                    error = ACPError.promptTooLarge.localizedDescription
                    rescheduleIdleTimer()
                    return
                }
                phase = .replying
                lastReply = nil
                startReply(userText: userText, prompt: prompt, client: nextClient, serial: serial)
            } catch {
                await failed(error, serial: serial)
            }
        }
    }

    /// Reconnects with fresh launch capabilities (for example after toggling tools) while keeping
    /// the visible transcript and draft intact.
    public func reconnectKeepingTranscript() {
        cancelIdleTimer()
        replyTask?.cancel()
        replyTask = nil
        flushTask?.cancel()
        flushTask = nil
        pendingChunks.removeAll(keepingCapacity: false)
        pendingReplyID = nil
        let previous = client
        client = nil
        models = nil
        activeTool = nil
        error = nil
        pendingToolApproval = nil
        disconnectedForInactivity = false
        generation += 1
        let serial = generation
        phase = .connecting
        Task {
            await previous?.close()
            guard generation == serial else { return }
            phase = .disconnected
            connect()
        }
    }

    public func stop() {
        guard phase == .replying, let client else { return }
        phase = .stopping
        replyTask?.cancel()
        Task { await client.cancel() }
    }

    /// Dismiss the connection without sending or retaining any more chat data.
    public func disconnect() {
        if let client = reset() { Task { await client.close() } }
    }

    fileprivate func reconnect() {
        let message = draft
        let previous = reset()
        draft = message
        let serial = generation
        phase = .connecting
        Task {
            await previous?.close()
            guard generation == serial else { return }
            phase = .disconnected
            connect()
        }
    }

    public func shutdown() async {
        if let client = reset() { await client.close() }
    }

    private func reset() -> ACPClient? {
        generation += 1
        cancelIdleTimer()
        replyTask?.cancel()
        replyTask = nil
        flushTask?.cancel()
        flushTask = nil
        pendingChunks.removeAll(keepingCapacity: false)
        pendingReplyID = nil
        attachments.removeAll()
        history.endRecall()
        lastSentAttachments.removeAll()
        let old = client
        client = nil
        models = nil
        efforts = nil
        phase = .disconnected
        disconnectedForInactivity = false
        declinedToolsInSession = false
        pendingToolApproval = nil
        error = nil
        draft = ""
        messages.removeAll()
        lastReply = nil
        activeTool = nil
        return old
    }

    private func cancelIdleTimer() {
        idleTask?.cancel()
        idleTask = nil
    }

    private func rescheduleIdleTimer() {
        cancelIdleTimer()
        guard phase == .ready, let timeout = idleTimeout, timeout > .zero else { return }
        let serial = generation
        idleTask = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            await self?.expireIdle(serial: serial)
        }
    }

    private func expireIdle(serial: Int) async {
        guard serial == generation, phase == .ready else { return }
        idleTask = nil
        generation += 1
        let idleClient = client
        client = nil
        models = nil
        efforts = nil
        phase = .disconnected
        activeTool = nil
        disconnectedForInactivity = true
        onIdleDisconnect?()
        await idleClient?.close()
    }

    private func setActiveTool(_ tool: String?, for id: UUID, serial: Int) {
        guard serial == generation else { return }
        activeTool = tool
        if let tool, !tool.isEmpty, messages.last?.id == id {
            if messages[messages.count - 1].tools.last != tool {
                messages[messages.count - 1].tools.append(tool)
            }
        }
    }

    private func appendThought(_ delta: String, to id: UUID, serial: Int) {
        guard serial == generation, phase == .replying, messages.last?.id == id else { return }
        messages[messages.count - 1].thoughts += delta
    }

    private func update(_ models: ACPModels?, serial: Int) {
        if serial == generation { self.models = models }
    }

    private func updateEfforts(_ efforts: ACPModels?, serial: Int) {
        if serial == generation { self.efforts = efforts }
    }

    private func append(_ chunk: String, to id: UUID, serial: Int) {
        guard serial == generation, phase == .replying, messages.last?.id == id else { return }
        pendingChunks += chunk
        pendingReplyID = id
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(33))
            self?.flushChunks(serial: serial)
        }
    }

    private func flushChunks(serial: Int) {
        flushTask?.cancel()
        flushTask = nil
        guard serial == generation, !pendingChunks.isEmpty else {
            pendingChunks.removeAll(keepingCapacity: true)
            pendingReplyID = nil
            return
        }
        let delta = pendingChunks
        let id = pendingReplyID
        pendingChunks.removeAll(keepingCapacity: true)
        pendingReplyID = nil
        if messages.last?.id == id {
            messages[messages.count - 1].text += delta
        }
    }

    private func discardEmptyReply() {
        if let last = messages.last, !last.isUser, last.text.isEmpty { messages.removeLast() }
    }

    private func failed(_ error: Error, serial: Int) async {
        guard serial == generation else { return }
        cancelIdleTimer()
        let failedClient = client
        client = nil
        models = nil
        efforts = nil
        phase = .disconnected
        disconnectedForInactivity = false
        activeTool = nil
        self.error = error.localizedDescription
        await failedClient?.close()
    }
}
