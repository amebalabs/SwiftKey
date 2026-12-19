import AppKit
import BobukCore
import SwiftUI

struct AgentConversation: View {
    @Bindable var controller: ChattaController
    @Bindable var session: AgentChatSession
    @FocusState private var focused: Bool
    @State private var window = WindowReference()
    @State private var dragging = false
    private var busy: Bool { session.phase != .ready && session.phase != .disconnected }

    var body: some View {
        VStack(spacing: 0) {
            transcript
            if let approval = session.pendingToolApproval {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Allow agent tools?", systemImage: "wrench.and.screwdriver").font(.headline)
                    if let tool = approval.toolName { Text(tool).textSelection(.enabled) }
                    HStack {
                        Button("Don’t Allow") { session.resolveToolApproval(.deny) }
                        Spacer()
                        Button("This Session") { session.resolveToolApproval(.allowForSession) }
                        Button("Always Allow") { session.resolveToolApproval(.allowAlways) }
                    }
                }
                .padding(12).background(.regularMaterial)
            }
            Divider()
            composer
        }
        .font(.system(size: 13 * controller.textScale))
        .windowReference(window)
        .onAppear { focused = true }
        .onChange(of: controller.sandboxed) {
            if session.phase == .ready { session.reconnectKeepingTranscript() }
        }
        .onChange(of: session.focusRequestID) { focused = true }
        .onChange(of: session.draft) { session.noteActivity() }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            attach(files)
            return !files.isEmpty
        } isTargeted: { dragging = $0 }
        .overlay { if dragging { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2) } }
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(session.messages) { message in
                        if message.isUser {
                            ChatUserMessage(text: message.text)
                            ForEach(message.attachmentNames.indices, id: \.self) { index in
                                Label(message.attachmentNames[index], systemImage: "paperclip").font(.caption)
                            }
                        } else {
                            let last = message.id == session.messages.last?.id
                            if !message.thoughts.isEmpty || !message.tools.isEmpty {
                                DisclosureGroup("Activity") {
                                    Text(([message.thoughts] + message.tools).joined(separator: "\n"))
                                        .textSelection(.enabled)
                                }.foregroundStyle(.secondary)
                            }
                            ChatReply(markdown: message.text, status: nil,
                                      regenerate: last && session.canRegenerate ? { session.regenerate() } : nil)
                        }
                    }
                    if let error = session.error ?? (session.phase == .ready ? session.modelProblem : nil) {
                        Text(error).foregroundStyle(.red).textSelection(.enabled)
                    }
                    if busy && session.pendingToolApproval == nil {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(session.activeTool ?? phaseLabel).foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }.padding(16)
            }
            .overlay {
                if session.messages.isEmpty && session.error == nil && session.modelProblem == nil && !busy {
                    if controller.mode == .chat {
                        ContentUnavailableView("Chat with \(controller.selectedAgent.name)",
                                               systemImage: "bubble.left.and.bubble.right",
                                               description: Text("Drop files here or use the paperclip to attach an image."))
                    } else {
                        ContentUnavailableView {
                            Label("Configure SwiftKey", systemImage: "command")
                        } actions: {
                            ForEach(["Add a menu shortcut", "Create a micro-app", "Review my configuration"], id: \.self) { prompt in
                                Button(prompt) { session.draft = prompt; focused = true }
                            }
                        }
                    }
                }
            }
            .onChange(of: session.messages.last?.text) { scroll.scrollTo("end", anchor: .bottom) }
            .onChange(of: session.messages.count) { scroll.scrollTo("end", anchor: .bottom) }
        }
    }

    private var phaseLabel: String {
        switch session.phase {
        case .connecting: "Connecting…"
        case .switching: "Changing model…"
        case .stopping: "Stopping…"
        default: "Generating…"
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !session.attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(session.attachments) { file in
                            Button(file.name, systemImage: "xmark.circle") { session.removeAttachment(id: file.id) }
                                .help("Remove " + file.name)
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
            ChatMessageField(draft: $session.draft, recipient: controller.selectedAgent.name,
                             scale: controller.textScale, focused: $focused)
                .onKeyPress(.upArrow) { session.recallPreviousPrompt() ? .handled : .ignored }
                .onKeyPress(.downArrow) { session.recallNextPrompt() ? .handled : .ignored }
                .onKeyPress(.return, phases: .down) { press in
                    let action = controller.sendKey.returnAction(
                        shift: press.modifiers.contains(.shift), option: press.modifiers.contains(.option),
                        command: press.modifiers.contains(.command), control: press.modifiers.contains(.control),
                        composing: KeyEquivalent.isComposing(in: window.window))
                    guard action == .send else { return .ignored }
                    if session.canSend { session.send() }
                    return .handled
                }
            HStack(spacing: 8) {
                Menu {
                    Button("Attach Files…") {
                        let panel = NSOpenPanel()
                        panel.allowsMultipleSelection = true
                        if panel.runModal() == .OK { attach(panel.urls) }
                    }
                    Button("Paste Image") { session.pasteImageFromPasteboard() }
                } label: { Label("Attach", systemImage: "paperclip").labelStyle(.iconOnly) }
                    .menuStyle(.borderlessButton).fixedSize().help("Attach a file or paste an image")
                Menu(controller.selectedAgent.name) {
                    Picker("Agent", selection: Binding(get: { controller.selectedAgent }, set: { agent in
                        guard agent != controller.selectedAgent else { return }
                        session.disconnect()
                        controller.selectedAgent = agent
                    })) {
                        ForEach(ACPAgentPreset.all) { agent in Text(agent.name).tag(agent) }
                    }
                    if let models = session.models { choices("Model", models, session.selectModel) }
                    if let efforts = session.efforts { choices("Effort", efforts, session.selectEffort) }
                    Divider()
                    Toggle("Sandbox agent", isOn: $controller.sandboxed)
                    Button("Reconnect") { session.reconnectKeepingTranscript() }
                }.fixedSize().disabled(busy)
                Spacer()
                if busy {
                    Button("Stop") { session.stop() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Send") { session.send() }.buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command).disabled(!session.canSend)
                }
            }
        }
        .padding(14)
    }

    private func choices(_ title: String, _ values: ACPModels, _ select: @escaping (String) -> Void) -> some View {
        Picker(title, selection: Binding(get: { values.current }, set: select)) {
            ForEach(values.choices) { Text($0.name).tag($0.id) }
        }
    }

    private func attach(_ files: [URL]) {
        for file in files.prefix(max(0, 8 - session.attachments.count)) {
            let types = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp"]
            if let type = types[file.pathExtension.lowercased()],
               let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= ACPAttachment.maxImageBytes,
               let data = try? Data(contentsOf: file),
               let image = ACPAttachment.image(mimeType: type, data: data, name: file.lastPathComponent) {
                session.addAttachment(image)
            } else {
                session.addAttachment(.file(url: file))
            }
        }
    }
}
