import AppKit
import BobukCore
import SwiftUI

struct OpenAIChatView: View {
    @Bindable var controller: ChattaController
    @Bindable var chat: OpenAIChatSession
    let onSettings: () -> Void
    /// Where Copy Markdown and double-click put a reply; tests pass their own.
    var pasteboard: NSPasteboard = .general
    @FocusState private var composerFocused: Bool
    @State private var hostWindow = WindowReference()

    var body: some View {
        if let connection = controller.openAIConnection {
            transcript(model: connection.model)
            Divider()
            VStack(spacing: 10) {
                ChatMessageField(draft: $chat.draft, recipient: connection.model,
                                 scale: controller.textScale, focused: $composerFocused)
                    .onKeyPress(.upArrow) { chat.recallPreviousPrompt() ? .handled : .ignored }
                    .onKeyPress(.downArrow) { chat.recallNextPrompt() ? .handled : .ignored }
                    .onKeyPress(.return, phases: .down, action: handleReturn)
                HStack {
                    Text(connection.model).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if chat.pendingPrompt != nil {
                        Button("Stop") { chat.stop() }.keyboardShortcut(.cancelAction)
                    } else {
                        Button("Send") { chat.send(connection) }
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(!chat.canSend)
                    }
                }
            }
            .padding(14)
            .windowReference(hostWindow)
            .onAppear { composerFocused = true }
            .onChange(of: chat.focusRequest) { _, _ in composerFocused = true }
        } else {
            ContentUnavailableView {
                Label("Set up your API connection", systemImage: "bubble.left")
            } description: {
                Text("Enter the base URL and model ID in Chat settings.")
            } actions: {
                Button("Open Chat Settings", action: onSettings)
            }
        }
    }

    /// The assistant turn as the transcript shows it: the shared chat reply (Markdown, selection,
    /// double-click and Copy Markdown of the raw text), with the streaming line while it streams.
    static func reply(
        _ turn: OpenAIChatSession.Turn, model: String, pasteboard: NSPasteboard
    ) -> ChatReply {
        ChatReply(
            markdown: turn.text,
            status: turn.streaming ? Self.streamingStatus(model: model) : nil,
            pasteboard: pasteboard
        )
    }

    static func streamingStatus(model: String) -> String {
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Generating…" : "Generating with \(name)…"
    }

    private func transcript(model: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    let turns = chat.transcript
                    ForEach(turns.indices, id: \.self) { index in
                        let turn = turns[index]
                        if turn.role == .user {
                            ChatUserMessage(text: turn.text)
                        } else {
                            Self.reply(turn, model: model, pasteboard: pasteboard)
                        }
                    }
                    if let error = chat.error {
                        Text(error)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .font(.system(size: 13 * controller.textScale))
                .padding(16)
            }
            .overlay {
                if chat.transcript.isEmpty && chat.error == nil {
                    ContentUnavailableView("Chat with \(model)", systemImage: "bubble.left.and.bubble.right")
                }
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: chat.pendingPrompt) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private func handleReturn(_ press: KeyPress) -> KeyPress.Result {
        let action = controller.sendKey.returnAction(
            shift: press.modifiers.contains(.shift), option: press.modifiers.contains(.option),
            command: press.modifiers.contains(.command), control: press.modifiers.contains(.control),
            composing: KeyEquivalent.isComposing(in: hostWindow.window)
        )
        guard action == .send else { return .ignored }
        chat.send(controller.openAIConnection)
        return .handled
    }
}
