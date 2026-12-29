import SwiftKeyLauncher
import SwiftUI

struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var hotkeys: HotkeyCenter
    @Environment(AccessibilityAccess.self) private var accessibility

    var body: some View {
        Form {
            Section("Startup") {
                LaunchAtLogin.Toggle()
                LauncherPreferences(.menuBar)
            }
            .id("system")

            Section {
                LabeledContent("Menu shortcut") {
                    HotkeyRecorderField(hotkey: $settings.mainHotkey, gate: hotkeys.recordingGate,
                                        placeholder: "Click to record", problem: mainHotkeyProblem,
                                        conflict: { Launcher.current?.conflict($0, excluding: .leader) })
                        .frame(maxWidth: 240, alignment: .trailing)
                }
                Toggle("Keep the menu open only while holding the shortcut", isOn: $settings.triggerKeyHoldMode)
                LabeledContent("Show menu after") {
                    Slider(value: $settings.showMenuDelay, in: SettingsStore.showMenuDelayRange, step: 0.05)
                        .frame(width: 160).accessibilityLabel("Show menu after")
                    Text("\(settings.showMenuDelay, specifier: "%.2f") s")
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                }
                LabeledContent("Reset menu after") {
                    Slider(value: $settings.menuStateResetDelay, in: 0...10, step: 0.5)
                        .frame(width: 160).accessibilityLabel("Reset menu after")
                    Text("\(settings.menuStateResetDelay, specifier: "%.1f") s")
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                }
            } header: {
                Text("Main menu")
            } footer: {
                Text("You can type a sequence before the menu appears. Set the delay to zero to show it immediately.")
            }
            .id("menu")

            Section("Permissions") {
                LabeledContent {
                    HStack(spacing: 8) {
                        if accessibility.isTrusted {
                            Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                        } else {
                            Text("Not allowed").foregroundStyle(Color.accentColor)
                            Button("Allow…") {
                                NotificationCenter.default.post(name: .showAccessibilityHelp, object: nil)
                            }
                        }
                    }
                } label: {
                    Text("Accessibility")
                    Text("Needed to manage windows, read selected text or paste into other apps.")
                }
            }
            .id("accessibility")
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                accessibility.refresh()
            }
            .onAppear { accessibility.refresh() }

            LauncherPreferences(.shortcuts)
        }
        .formStyle(.grouped)
    }

    private var mainHotkeyProblem: String? {
        if case .failed(let reason) = hotkeys.mainStatus { return reason }
        return nil
    }
}

struct AppearanceSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore

    var body: some View {
        Form {
            Section("Menu overlay") {
                Picker("Style", selection: $settings.overlayStyle) {
                    ForEach(SettingsStore.OverlayStyle.allCases, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                if settings.overlayStyle == .panel {
                    Toggle("Use horizontal layout", isOn: $settings.useHorizontalOverlayLayout)
                }
                Picker("Show SwiftKey on", selection: $settings.overlayScreenOption) {
                    ForEach(SettingsStore.OverlayScreenOption.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            }
            .id("overlay")
            LauncherPreferences(.appearance)
        }
        .formStyle(.grouped)
    }
}
