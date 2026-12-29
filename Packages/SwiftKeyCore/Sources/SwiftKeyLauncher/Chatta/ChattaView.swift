import BobukCore
import SwiftUI
import SwiftKeyCore

struct ChattaView: View {
    @Bindable var controller: ChattaController
    var onSettings: () -> Void

    private let configureWarning = "The selected agent can edit your YAML menu and micro-apps and run tools automatically in this mode."

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Mode", selection: Binding(get: { controller.mode }, set: { controller.setMode($0) })) {
                    ForEach(ChattaMode.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if !controller.usesOpenAIChat && controller.mode == .chat {
                    Button(controller.effectiveAllowTools ? "Tools On" : "Tools Off", systemImage: "wrench.and.screwdriver") {
                        controller.toggleChatTools()
                    }
                    .disabled(controller.session.phase != .ready && controller.session.phase != .disconnected)
                    .help("Toggle agent tools for this chat")
                }
                Button("New Chat", systemImage: "square.and.pencil") { controller.newChat() }
                    .labelStyle(.iconOnly).help("New Chat (⌘N)")
                PanelSettingsButton(action: onSettings)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16).padding(.vertical, 10)
            if controller.mode == .configure {
                Label(configureWarning, systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 10)
            }
            Divider()
            if controller.usesOpenAIChat {
                OpenAIChatView(controller: controller, chat: controller.openAIChat, onSettings: onSettings)
            } else {
                AgentConversation(controller: controller, session: controller.session)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: controller.selectedAgent) { _, _ in
            controller.agentSelectionChanged()
        }
        .onChange(of: controller.session.models?.current) { _, _ in
            controller.recordPreferences()
        }
        .onChange(of: controller.session.efforts?.current) { _, _ in
            controller.recordPreferences()
        }
        .background {
            Button("") { controller.newChat() }
                .keyboardShortcut("n", modifiers: .command)
                .hidden()
            // Text zoom, as in any macOS text view: ⌘+ (also ⌘= without Shift), ⌘−, ⌘0.
            Button("") { controller.zoom(by: 1) }
                .keyboardShortcut("+", modifiers: .command)
                .hidden()
            Button("") { controller.zoom(by: 1) }
                .keyboardShortcut("=", modifiers: .command)
                .hidden()
            Button("") { controller.zoom(by: -1) }
                .keyboardShortcut("-", modifiers: .command)
                .hidden()
            Button("") { controller.zoom(by: nil) }
                .keyboardShortcut("0", modifiers: .command)
                .hidden()
        }
    }

}
