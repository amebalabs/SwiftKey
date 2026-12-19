import SwiftKeyCore
import SwiftKeyLauncher
import SwiftUI

struct LaunchaSettingsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var hotkeys: HotkeyCenter

    var body: some View {
        Form {
            Section {
                LabeledContent("Search shortcut") {
                    HotkeyRecorderField(hotkey: $settings.launchaHotkey, gate: hotkeys.recordingGate,
                                        placeholder: "Click to record", problem: hotkeyProblem, conflict: conflict)
                        .frame(maxWidth: 240, alignment: .trailing)
                }
                Toggle("Double-press the menu shortcut to open Search", isOn: $settings.launchaDoubleTap)
                    .disabled(settings.triggerKeyHoldMode)
                if settings.launchaDoubleTap && !settings.triggerKeyHoldMode {
                    LabeledContent("Double-press interval") {
                        Slider(value: $settings.launchaDoubleTapWindow, in: LaunchaSettings.doubleTapWindowRange, step: 0.05)
                            .frame(width: 160).accessibilityLabel("Double-press interval")
                        Text("\(settings.launchaDoubleTapWindow, specifier: "%.2f") s")
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                    }
                }
            } header: {
                Text("Open Search")
            } footer: {
                if settings.triggerKeyHoldMode {
                    Text("Double press is unavailable while hold mode is on in General.")
                } else {
                    Text("You can also open Search with swiftkey://launcha.").textSelection(.enabled)
                }
            }
            .id("search-key")

            Section("Calculator and conversions") {
                Toggle("Show calculator results", isOn: $settings.launchaCalculator)
                    .help("Try 2*(3+4). Press Return to copy the result.")
                LauncherPreferences(.conversions)
            }
            .id("calculator")
            LauncherPreferences(.sources)
        }
        .formStyle(.grouped)
    }

    private var hotkeyProblem: String? {
        if case .failed(let reason) = hotkeys.launchaStatus { return reason }
        return nil
    }

    private func conflict(_ hotkey: Hotkey) -> String? {
        hotkey == settings.mainHotkeyValue ? "\(hotkey.display) is already the menu shortcut." : Launcher.current?.conflict(hotkey, excluding: .launcha)
    }
}
