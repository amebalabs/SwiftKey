// Settings › Chatta: provider, ACP defaults and session preferences.
import BobukCore
import SwiftUI
import SwiftKeyCore

struct ChattaSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var statuses: [ACPAgentStatus] = []

    private var resolvedStatuses: [ACPAgentStatus] {
        statuses.isEmpty ? ACPAgentPreset.detectAll() : statuses
    }

    var body: some View {
        let settings = model.config.chatta
        let allStatuses = resolvedStatuses
        let byID = Dictionary(uniqueKeysWithValues: allStatuses.map { ($0.id, $0) })
        let missingAdapters = allStatuses.filter(\.needsACPAdapter)
        Form {
            Section {
                LabeledContent("Hotkey") { ChattaHotkeyField() }
                Picker("Chat provider", selection: model.binding(\.chatta.chatProvider)) {
                    Text("ACP agent").tag(ChattaSettings.ChatProvider.acp)
                    Text("OpenAI-compatible API").tag(ChattaSettings.ChatProvider.openAICompatible)
                }
            } header: { SettingsSectionTitle("Chat") }
            .id("chatta")

            if settings.chatProvider == .openAICompatible {
                OpenAIChatSettings()
            }

            Section {
                Picker("Default agent", selection: Binding(
                    get: { settings.agent ?? "" },
                    set: { value in model.update { $0.chatta.agent = value.isEmpty ? nil : value } }
                )) {
                    Text("Auto (first installed)").tag("")
                    Divider()
                    ForEach(ACPAgentPreset.all) { preset in
                        let label: String = switch byID[preset.id]?.availability {
                        case .ready: preset.name
                        case .needsACPAdapter: "\(preset.name) (needs ACP adapter)"
                        case .notInstalled, nil: "\(preset.name) (not installed)"
                        }
                        Text(label).tag(preset.id)
                    }
                }
                ForEach(missingAdapters) { status in
                    ACPAdapterInstallRow(preset: status.preset) {
                        statuses = ACPAgentPreset.detectAll()
                    }
                }
                LabeledContent("Default model") {
                    TextField("Default model", text: Binding(
                        get: { settings.model ?? "" },
                        set: { value in
                            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            model.update { $0.chatta.model = trimmed.isEmpty ? nil : trimmed }
                        }
                    ), prompt: Text("Agent default"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                }
                Picker("Reasoning effort", selection: Binding(
                    get: { settings.effort ?? "" },
                    set: { value in model.update { $0.chatta.effort = value.isEmpty ? nil : value } }
                )) {
                    Text("Agent default").tag("")
                    ForEach(ChattaSettings.effortChoices, id: \.self) { level in
                        Text(level).tag(level)
                    }
                }
            } header: { SettingsSectionTitle("Agent") } footer: {
                Text("Used for ACP chat, Configure SwiftKey, and `chatta:` steps that inherit the agent, model or effort.")
            }

            Section {
                Toggle(isOn: model.binding(\.chatta.allowTools)) {
                    Text("Allow agent tools in Chat mode")
                    Text("Off by default. Allows built-in tools such as web search in Chat mode inside the sandbox, without giving access to personal folders. On the first tool call while off, Chat asks whether to allow always, for the session, or decline.")
                }
                LabeledContent {
                    SettingsStepper("Close idle agent after", value: model.binding(\.chatta.idleTimeoutMinutes),
                                    in: ChattaSettings.idleTimeoutMinutesRange, step: 5,
                                    display: settings.idleTimeoutMinutes == 0 ? "Never" : "\(settings.idleTimeoutMinutes) min")
                } label: {
                    Text("Close idle agent after")
                    Text("Closing the Chat window hides it and keeps the session ready. After this many minutes without activity, SwiftKey stops the agent process while keeping the visible transcript.")
                }
                LabeledContent {
                    HStack(spacing: 8) {
                        SettingsStepper("Text size", value: Binding(
                            get: { settings.textScale },
                            set: { value in model.update { $0.chatta.textScale = ChatTextScale.clamped(value) } }
                        ), in: ChatTextScale.range, step: ChatTextScale.step, display: ChatTextScale.percent(settings.textScale))
                        Button("Reset") { model.update { $0.chatta.textScale = ChatTextScale.standard } }
                            .disabled(settings.textScale == ChatTextScale.standard)
                    }
                } label: {
                    Text("Text size")
                    Text("The chat text, its headings and code, and the message field. In the Chat window, ⌘+ and ⌘− change it and ⌘0 returns to 100%.")
                }
                Picker(selection: model.binding(\.chatta.sendKey)) {
                    Text("⌘↩").tag(ChatSendKey.commandReturn)
                    Text("↩").tag(ChatSendKey.return)
                } label: {
                    Text("Send messages with")
                    Text(settings.sendKey == .commandReturn ? "↩ adds a line." : "⇧↩ adds a line.")
                }
                HStack(spacing: 10) {
                    Button("Open Chat") { model.openChatta() }
                    Button("Configure SwiftKey with Chat") { model.openChatta(mode: .configure) }
                }
            } header: { SettingsSectionTitle("Session") }
        }
        .toolSettingsForm()
        .onAppear {
            statuses = ACPAgentPreset.detectAll()
        }
    }
}

private struct ACPAdapterInstallRow: View {
    let preset: ACPAgentPreset
    let onInstalled: () -> Void
    @State private var installing = false
    @State private var error: String?

    var body: some View {
        let command = preset.adapterInstallCommand ?? preset.installHint
        LabeledContent {
            if installing { ProgressView().controlSize(.small) }
            else {
                Button("Copy") { PlainPasteboard.copy(command) }
                if preset.adapterNPMPackage != nil {
                    Button("Install") {
                        installing = true
                        Task {
                            defer { installing = false }
                            do {
                                _ = try await preset.installACPAdapter()
                                onInstalled()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
        } label: {
            Text("\(preset.name) requires an ACP adapter")
            Text(command).font(.caption.monospaced()).textSelection(.enabled)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }
}
