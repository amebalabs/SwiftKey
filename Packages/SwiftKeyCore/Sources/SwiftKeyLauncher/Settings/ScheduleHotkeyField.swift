import BobukCore
import SwiftUI
import SwiftKeyCore

struct ScheduleHotkeyField: View {
    let action: ScheduleShortcutAction
    @Environment(AppModel.self) private var model
    @State private var recording = HotkeyRecording()

    private var hotkey: Hotkey {
        ScheduleShortcutRules.shortcut(for: action, in: model.config.schedule)
    }

    private var defaultHotkey: Hotkey {
        ScheduleShortcutRules.defaultShortcut(for: action)
    }

    var body: some View {
        let isRecording = recording.isRecording
        let preview = isRecording ? recording.preview : ""
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    if isRecording {
                        recording.cancel()
                    } else {
                        recording.start(model: model, schedule: action)
                    }
                } label: {
                    HStack(spacing: 10) {
                        if isRecording {
                            Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                            Text(preview.isEmpty ? "Press a shortcut…" : preview)
                                .foregroundStyle(preview.isEmpty ? Color.secondary : Color.primary)
                        } else {
                            Text(hotkey.display)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: 144)
                    .shortcutFieldChrome(recording: isRecording)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(action.title) shortcut")
                .accessibilityValue(isRecording ? (preview.isEmpty ? "Recording" : "Recording: \(preview)") : hotkey.display)
                .accessibilityHint(isRecording ? "Activate again to cancel recording." : "Activate to change the shortcut.")
                if hotkey != defaultHotkey, !isRecording {
                    Button("Reset") { model.resetScheduleShortcut(action) }
                        .accessibilityLabel("Reset the \(action.title.lowercased()) shortcut")
                }
            }
            .onDisappear { recording.cancel() }
            .onChange(of: hotkey) { recording.cancel() }

            if let warning = recording.warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
