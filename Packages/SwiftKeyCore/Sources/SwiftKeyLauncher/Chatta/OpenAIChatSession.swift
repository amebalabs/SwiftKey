import BobukCore
import BobukSystem
import Foundation
import Observation
import SwiftKeyCore

@MainActor
@Observable
final class OpenAIChatSession {
    private(set) var messages: [OpenAIChatClient.Message] = []
    private(set) var pendingPrompt: String?
    private(set) var partialReply = ""
    private(set) var error: String?
    private(set) var focusRequest = 0
    var draft = ""
    /// Sent prompts for ↑/↓ recall, the same rules as the ACP chat.
    @ObservationIgnored private(set) var history = ChatPromptHistory()

    /// The API keys of the endpoints; the Keychain in the app.
    @ObservationIgnored let credentials: OpenAIChatCredentialStore
    @ObservationIgnored private let urlSession: URLSession
    @ObservationIgnored private var request: Task<Void, Never>?

    init(credentials: OpenAIChatCredentialStore = OpenAIChatKeychain(), urlSession: URLSession = OpenAIChatClient.session) {
        self.credentials = credentials
        self.urlSession = urlSession
    }

    /// One row of the transcript: a sent prompt, a completed reply, or the reply still streaming.
    struct Turn: Equatable {
        let role: OpenAIChatClient.Message.Role
        let text: String
        var streaming = false
    }

    /// What the transcript shows, in order: the finished turns, then the prompt in flight and its
    /// partial reply (`streaming`, empty until the first text arrives).
    var transcript: [Turn] {
        var turns = messages.map { Turn(role: $0.role, text: $0.content) }
        if let pendingPrompt {
            turns.append(Turn(role: .user, text: pendingPrompt))
            turns.append(Turn(role: .assistant, text: partialReply, streaming: true))
        }
        return turns
    }

    var canSend: Bool {
        pendingPrompt == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func send(_ connection: ChattaSettings.OpenAICompatible?) {
        guard canSend, let connection else { return }
        let prompt = draft
        let user = OpenAIChatClient.Message(role: .user, content: prompt)
        do {
            let endpoint = try OpenAIChatEndpoint(connection.baseURL)
            let urlRequest = try OpenAIChatClient.request(
                endpoint: endpoint, model: connection.model, key: credentials.key(for: endpoint),
                messages: messages + [user]
            )
            history.record(prompt)
            draft = ""
            error = nil
            pendingPrompt = prompt
            let urlSession = urlSession
            request = Task { [weak self] in
                do {
                    let reply = try await OpenAIChatClient.complete(urlRequest, using: urlSession) { delta in
                        guard !Task.isCancelled else { return }
                        self?.partialReply += delta
                    }
                    try Task.checkCancellation()
                    self?.messages += [user, .init(role: .assistant, content: reply)]
                    self?.finish()
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    if self.draft.isEmpty { self.draft = prompt }
                    self.error = OpenAIChatError.diagnostic(for: error, endpoint: endpoint)
                    self.finish()
                }
            }
        } catch {
            self.error = (error as? OpenAIChatError)?.errorDescription
                ?? (error as? KeychainError)?.errorDescription
                ?? "Could not prepare the chat request."
        }
    }

    /// ↑ in the composer: the previous sent prompt, only from an empty draft. False: ↑ moves the caret.
    @discardableResult
    func recallPreviousPrompt() -> Bool {
        guard let text = history.recallPrevious(draft: draft) else { return false }
        draft = text
        return true
    }

    /// ↓ in the composer: the next prompt, and past the newest one the draft ↑ put aside.
    @discardableResult
    func recallNextPrompt() -> Bool {
        guard let text = history.recallNext() else { return false }
        draft = text
        return true
    }

    /// Waits for the reply in flight (tests).
    func waitForReply() async {
        await request?.value
    }

    func stop() {
        request?.cancel()
        if draft.isEmpty, let pendingPrompt { draft = pendingPrompt }
        finish()
    }

    func reset() {
        stop()
        messages = []
        draft = ""
        error = nil
        history.endRecall()
    }

    func requestComposerFocus() { focusRequest += 1 }

    private func finish() {
        request = nil
        pendingPrompt = nil
        partialReply = ""
    }
}
