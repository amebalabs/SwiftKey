import BobukCore
import AppKit
import SwiftUI
import SwiftKeyCore

struct WindowSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                let access = model.accessibility.access
                LabeledContent {
                    HStack(spacing: 8) {
                        if access.isTrusted {
                            Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                        } else {
                            Text("Not allowed").foregroundStyle(Color.accentColor)
                            Button("Allow…") { model.accessibility.show() }
                        }
                    }
                } label: {
                    Text("Accessibility")
                    Text("Needed to move, resize and switch windows.")
                }
                .onAppear { access.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    access.refresh()
                }
                LabeledContent {
                    Slider(value: model.binding(\.windowManagement.gap),
                           in: WindowManagementSettings.gapRange, step: 1)
                        .frame(width: 160)
                        .accessibilityLabel("Gap")
                    Text("\(Int(model.config.windowManagement.gap)) pt")
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 54, alignment: .trailing)
                } label: {
                    Text("Gap")
                    Text("The same gap is used at display edges and between adjacent tiles.")
                }
                SettingsToggle("Respect Stage Manager",
                               detail: "Leave room for recent apps when macOS is set to show them.",
                               isOn: model.binding(\.windowManagement.respectStageManager))
            } header: { SettingsSectionTitle("Layout") }
            .id("windows")

            Section {
                LabeledContent("Hotkey") { WindowSwitchHotkeyField() }
            } header: { SettingsSectionTitle("Switch Window") } footer: {
                Text("Lists the open windows of every app: type to filter, ↑↓ to choose, Return to switch. "
                    + "It needs Accessibility. Windows on another Space or in full screen show as one row per app, which goes to that app.")
            }
            .id("window-switch")

            WindowLayoutsSection()

            commandSection("Halves", commands: [.leftHalf, .rightHalf, .topHalf, .bottomHalf])
            commandSection("Quarters", commands: [.topLeftQuarter, .topRightQuarter,
                                                   .bottomLeftQuarter, .bottomRightQuarter])
            commandSection("Thirds", commands: [.firstThird, .centerThird, .lastThird,
                                                .firstTwoThirds, .centerTwoThirds, .lastTwoThirds, .cycleThirds])
            commandSection("Width", commands: [.smallerWidth, .largerWidth, .cycleLeftWidth, .cycleRightWidth])
            commandSection("Position and Displays", commands: [.maximize, .maximizeHeight, .maximizeWidth, .center, .restore,
                                                                 .previousDisplay, .nextDisplay])
        }
        .toolSettingsForm()
    }

    private func commandSection(_ title: String, commands: [WindowCommand]) -> some View {
        Section {
            ForEach(commands) { command in
                LabeledContent {
                    ShortcutRecorderField(
                        target: .window(command), title: command.title,
                        hotkey: model.config.windowManagement.shortcuts.first { $0.command == command }?.hotkey,
                        problem: model.windowHotkeyProblem(command),
                        clear: { try model.setWindowHotkey(command, hotkey: nil) })
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(command.title)
                        Text(command.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: { SettingsSectionTitle(title) }
    }
}

/// Records the direct hotkey of a window command or a layout; the model saves it while recording.
private struct ShortcutRecorderField: View {
    let target: HotkeyRecording.Target
    let title: String
    let hotkey: Hotkey?
    let problem: String?
    let clear: () throws -> Void
    @Environment(AppModel.self) private var model
    @State private var recording = HotkeyRecording()
    @State private var clearError: String?

    var body: some View {
        let isRecording = recording.isRecording
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    if isRecording {
                        recording.cancel()
                    } else {
                        clearError = nil
                        recording.start(model: model, for: target)
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isRecording {
                            Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                            let preview = recording.preview
                            Text(preview.isEmpty ? "Press a key…" : preview)
                                .foregroundStyle(preview.isEmpty ? Color.secondary : Color.primary)
                        } else if let hotkey {
                            Text(hotkey.display)
                        } else {
                            Text("Not set").foregroundStyle(Color.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: 144)
                    .shortcutFieldChrome(recording: isRecording)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hotkey.map { "\(title) hotkey \($0.display). Click to change." }
                                    ?? "Record a hotkey for \(title)")
                if hotkey != nil, !isRecording {
                    Button("Clear") {
                        do {
                            try clear()
                            clearError = nil
                        } catch {
                            clearError = error.localizedDescription
                        }
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Clear the \(title) hotkey")
                }
            }
            if let warning = recording.warning ?? clearError ?? problem, !isRecording {
                Text(warning).font(.caption2).foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let warning = recording.warning {
                Text(warning).font(.caption2).foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { recording.cancel() }
        .onChange(of: hotkey) { recording.cancel() }
    }
}

/// Settings › Windows › Layouts: save the open windows under a name, rename, give a hotkey,
/// update and delete.
private struct WindowLayoutsSection: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var isSaving = false

    var body: some View {
        let layouts = model.config.windowManagement.layouts
        Section {
            ForEach(Array(layouts.enumerated()), id: \.offset) { index, layout in
                WindowLayoutRow(index: index, layout: layout, isSaving: $isSaving, error: $error)
            }
            LabeledContent(layouts.isEmpty ? "No saved layouts"
                           : layouts.count == 1 ? "1 saved layout" : "\(layouts.count) saved layouts") {
                HStack(spacing: 8) {
                    if isSaving { ProgressView().controlSize(.small) }
                    Button("Save Current Windows…", action: saveNew).disabled(isSaving)
                }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.issues.filter { $0.kind == .layoutName }, id: \.message) { issue in
                Label(issue.message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: { SettingsSectionTitle("Layouts") } footer: {
            Text("Save window positions across displays. Restoring a layout opens missing apps. Minimized, full-screen and other Spaces’ windows are excluded.")
        }
        .id("window-layouts")
    }

    private func saveNew() {
        error = nil
        guard let name = LayoutPrompts.askName() else { return }
        if let existing = model.config.windowManagement.layout(named: name), existing.id != WindowLayout.key(name) {
            error = WindowLayoutRules.Problem.previousName(name, existing.name).description
            return
        }
        if let existing = model.config.windowManagement.layout(named: name),
           !LayoutPrompts.confirm("Replace the layout \(existing.name)?",
                                  detail: "Its windows are replaced with the windows open now. Its hotkey and bindings stay.",
                                  button: "Replace") { return }
        save(name)
    }

    private func save(_ name: String) {
        isSaving = true
        Task {
            defer { isSaving = false }
            do { try await model.saveLayout(named: name) } catch { self.error = error.localizedDescription }
        }
    }
}

private struct WindowLayoutRow: View {
    let index: Int
    let layout: WindowLayout
    private var duplicate: Bool {
        model.config.windowManagement.layouts.prefix(index).contains { $0.id == layout.id }
    }
    @Binding var isSaving: Bool
    @Binding var error: String?
    @Environment(AppModel.self) private var model
    @State private var draft = ""

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                ShortcutRecorderField(target: .layout(layout.name), title: layout.name, hotkey: layout.hotkey,
                                      problem: model.layoutHotkeyProblem(layout.name),
                                      clear: { try model.setLayoutHotkey(layout.name, hotkey: nil) })
                    .disabled(duplicate)
                Button("Update", action: update).controlSize(.small).disabled(isSaving || duplicate)
                    .help("Save the windows open now in this layout")
                    .accessibilityLabel("Update \(layout.name) with the windows open now")
                Button(role: .destructive, action: delete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("Delete this layout")
                    .accessibilityLabel("Delete the layout \(layout.name)")
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .onSubmit(rename)
                    .disabled(duplicate)
                    .accessibilityLabel("Layout name")
                if !layout.previousNames.isEmpty {
                    Text("Also accepts \(layout.previousNames.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .help("Earlier names keep existing menu actions working.")
                }
                Text("\(layout.windows.count) window\(layout.windows.count == 1 ? "" : "s") of \(layout.apps.count) app\(layout.apps.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { draft = layout.name }
        .onChange(of: layout.name) { draft = layout.name }
    }

    private func rename() {
        guard draft != layout.name else { return }
        do {
            try model.renameLayout(layout.name, to: draft)
            error = nil
        } catch {
            self.error = error.localizedDescription
            draft = layout.name
        }
    }

    private func update() {
        error = nil
        isSaving = true
        let name = layout.name
        Task {
            defer { isSaving = false }
            do { try await model.saveLayout(named: name) } catch { self.error = error.localizedDescription }
        }
    }

    private func delete() {
        guard LayoutPrompts.confirm("Delete the layout \(layout.name)?",
                                    detail: "Menu items that use this layout will stop working. You can change them in Menu Editor.",
                                    button: "Delete") else { return }
        do { try model.deleteLayout(at: index, matching: layout) } catch { self.error = error.localizedDescription }
    }
}

@MainActor
private enum LayoutPrompts {
    /// Asks for the name of a new layout; nil when cancelled or empty.
    static func askName() -> String? {
        let alert = NSAlert()
        alert.messageText = "Save Current Windows"
        alert.informativeText = "Name the layout, for example work-laptop."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Layout name"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    static func confirm(_ message: String, detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
