import BobukCore
import AppKit
import SwiftUI
import SwiftKeyCore
import UniformTypeIdentifiers
import BobukSystem

/// SwiftKey owns navigation. Sections backed by launcher.json can sit alongside
/// preferences backed by the host app without copying values between stores.
public struct LauncherPreferences: View {
    public enum Content {
        case menuBar, shortcuts, appearance, conversions, sources
        case pane(SettingsPage, target: String?)
    }

    private let content: Content
    public init(_ content: Content) { self.content = content }

    public var body: some View {
        if let model = AppModel.shared {
            PreferenceContent(content: content).environment(model)
        }
    }
}

public struct LauncherSettingsNotices: View {
    public init() {}
    public var body: some View {
        if let model = AppModel.shared {
            if let error = model.configError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).font(.callout).textSelection(.enabled)
                    .padding(.horizontal)
            }
            if !model.microAppIssues.isEmpty {
                Button("Review micro-app errors", systemImage: "exclamationmark.triangle") {
                    model.openSettingsFromLauncher(page: .microApps)
                }
                .buttonStyle(.link)
            }
        }
    }
}

struct PreferenceContent: View {
    let content: LauncherPreferences.Content
    @Environment(AppModel.self) private var model

    var body: some View {
        switch content {
        case .menuBar:
            Toggle(isOn: model.binding(\.showMenuBarIcon)) {
                Text("Show in menu bar")
                if !model.config.showMenuBarIcon {
                    Text("Reopen SwiftKey from Finder or Spotlight to return to Settings.")
                }
            }
        case .shortcuts:
            Section("Additional shortcuts") {
                LabeledContent("Alternate menu shortcut") {
                    HStack {
                        LeaderField(alternate: true)
                        if model.config.alternateLeader != nil {
                            Button("Clear") { model.update { $0.alternateLeader = nil } }
                                .accessibilityLabel("Clear alternate menu shortcut")
                        }
                    }
                }
                Picker("Unassigned key", selection: model.binding(\.unknownKey)) {
                    Text("Show an error and stay open").tag(UnknownKeyBehavior.shake)
                    Text("Close the menu").tag(UnknownKeyBehavior.close)
                }
                Toggle("Hide the frontmost app when its shortcut is pressed again",
                       isOn: model.binding(\.appHotkeysToggle))
            }
            .id("activation")
            ExtendedKeysSection().id("extended-keys")
        case .appearance:
            Section {
                SettingsToggle("Show panel icons and titles", detail: "Identify the active tool in its header.",
                               isOn: model.binding(\.showPanelHeader))
                LabeledContent {
                    HStack(spacing: 8) {
                        SettingsStepper("Panel text size", value: Binding(
                            get: { model.config.textScale },
                            set: { value in model.update { $0.textScale = ChatTextScale.clamped(value) } }
                        ), in: ChatTextScale.range, step: ChatTextScale.step,
                                        display: ChatTextScale.percent(model.config.textScale))
                        Button("Reset") { model.update { $0.textScale = ChatTextScale.standard } }
                            .disabled(model.config.textScale == ChatTextScale.standard)
                    }
                } label: {
                    Text("Panel text size")
                    Text("Use ⌘+ and ⌘− to resize text in a panel. Press ⌘0 to reset it.")
                }
            } header: { SettingsSectionTitle("Launcher panels") }
            .id("appearance")
            Section("Sound") {
                Toggle("Play a sound when opening apps, links or files", isOn: model.binding(\.playSound))
                if model.config.playSound {
                    SoundSettings()
                    SettingsToggle("Keep audio active while a panel is open",
                                   detail: "Reduces the delay on Bluetooth headphones.",
                                   isOn: model.binding(\.wakeSoundOutput))
                }
            }
            .id("sound")
        case .conversions:
            Toggle("Convert units, dates and number bases", isOn: model.binding(\.launcha.converter))
                .help("Try 5 yd to m or now + 2 days.")
        case .sources:
            LaunchaSettingsSection()
            LaunchaIgnoreSection().id("launcha-ignore")
        case let .pane(page, target):
            switch page {
            case .quicklinks: QuicklinksSettings()
            case .windows: WindowSettingsView()
            case .schedule: ScheduleSettingsView()
            case .clipbawd: ClipbawdSettingsView(searchTarget: target)
            case .chatta: ChattaSettingsView()
            case .emojja: EmojjaSettingsView()
            case .microApps: Form { MicroAppsSection() }.toolSettingsForm()
            case .advanced: AdvancedSettings()
            case .general, .appearance, .search, .editor, .snippets, .about: EmptyView()
            }
        }
    }
}

// MARK: - Extended keys

/// Extended key capture: Stop, Again and other keys that macOS never reports, read through HID.
private struct ExtendedKeysSection: View {
    @Environment(AppModel.self) private var model
    @State private var access = HIDKeyMonitor.access

    var body: some View {
        Section {
            SettingsToggle("Read keys macOS ignores", detail: "Use F21–F24 and special keys such as Stop, Undo and Find. Requires Input Monitoring.",
                           isOn: model.binding(\.extendedKeys))
            if model.config.extendedKeys {
                LabeledContent {
                    HStack(spacing: 8) {
                        if access == .granted {
                            Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                        } else {
                            Text("Not allowed").foregroundStyle(Color.accentColor)
                            Button("Open System Settings…") { NSWorkspace.shared.open(HIDKeyMonitor.settingsURL) }
                        }
                    }
                } label: {
                    Text("Input Monitoring")
                    Text("SwiftKey only looks for the keys above and never records what you type. They still reach the app in front, which ignores them.")
                }
            }
        } header: { SettingsSectionTitle("Extended keys") }
        .onAppear { access = HIDKeyMonitor.access }
        .onChange(of: model.config.extendedKeys) { access = HIDKeyMonitor.access }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            access = HIDKeyMonitor.access
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            if model.config.extendedKeys, access != .granted { access = HIDKeyMonitor.access }
        }
    }
}

// MARK: - Sound

/// Preview a sound only in response to a user action.
private struct SoundSettings: View {
    @Environment(AppModel.self) private var model
    /// Read once: the sounds in /System/Library/Sounds do not change while SwiftKey runs.
    private static let systemNames = SystemSounds.names()

    var body: some View {
        let config = model.config
        let names = Self.systemNames.contains(config.sound) ? Self.systemNames : Self.systemNames + [config.sound]
        let sound = model.binding(\.sound)
        // Choosing a sound saves it and plays it once; a reload of the file plays nothing.
        let choice = Binding(get: { sound.wrappedValue },
                             set: { sound.wrappedValue = $0; model.previewSound() })
        Group {
            Picker("Sound", selection: choice) {
                ForEach(names, id: \.self) { Text($0).tag($0) }
            }
            LabeledContent("Volume") {
                HStack {
                    Slider(value: model.binding(\.soundVolume), in: 0...1) { editing in
                        if !editing { model.previewSound() }
                    }
                    .frame(width: 160)
                    Text("\(Int((config.soundVolume * 100).rounded())) %")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .leading)
                }
            }
        }
        .disabled(!config.playSound)
    }
}

// MARK: - launcha

private struct LaunchaSettingsSection: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingFolders = false
    @State private var confirmingICloudDrive = false

    var body: some View {
        let launcha = model.config.launcha
        Section("Search sources") {
            Toggle("Open windows", isOn: model.binding(\.launcha.windows))
                .help("Search by app or window title. Requires Accessibility. Titles are never saved.")
            Toggle("System Settings panes", isOn: model.binding(\.launcha.systemSettings))
            Toggle("Apple Shortcuts", isOn: model.binding(\.launcha.shortcuts))
                .help("List and run shortcuts by name.")
        }
        .id("launcha")
        Section("App ranking") {
            SettingsToggle("Include apps switched to outside Search",
                           detail: "Activity stays on this Mac. Turning this off deletes the history.",
                           isOn: model.binding(\.launcha.appSwitching))
            Picker("Running apps", selection: model.binding(\.launcha.runningApps)) {
                Text("Higher").tag(RunningAppsOrder.higher)
                Text("Lower").tag(RunningAppsOrder.lower)
                Text("No preference").tag(RunningAppsOrder.any)
            }
            .disabled(!launcha.appSwitching)
            .help("Where Search lists apps that are already open, among equally good matches.")
        }
        .id("ranking")
        Section {
            Toggle("Desktop, Documents and Downloads", isOn: Binding(
                get: { model.protectedFoldersAllowed },
                set: { allowed in
                    if allowed { confirmingFolders = true } else { model.setProtectedFoldersAllowed(false) }
                }))
            .help("SwiftKey saves this consent separately from launcher.json.")
            Toggle("iCloud Drive", isOn: Binding(
                get: { model.iCloudDriveAllowed },
                set: { allowed in
                    if allowed { confirmingICloudDrive = true } else { model.setICloudDriveAllowed(false) }
                }))
            .help("SwiftKey saves this consent separately from launcher.json.")
            Toggle("Match filenames typed with another keyboard layout",
                           isOn: model.binding(\.launcha.fileLayoutSwap))
            if let error = model.launchaConsentError {
                Text(error).font(.caption).foregroundStyle(Color.accentColor)
            }
        } header: {
            Text("Files and folders")
        } footer: {
            Text("macOS may ask for permission. Opening an iCloud file downloads it if needed.")
        }
        .id("folders")
        .alert("Search Desktop, Documents and Downloads?", isPresented: $confirmingFolders) {
            Button("Allow Access") { model.setProtectedFoldersAllowed(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("SwiftKey will also list apps on your Desktop and find files in these folders. macOS may ask you to allow SwiftKey to access each folder.")
        }
        .alert("Search iCloud Drive?", isPresented: $confirmingICloudDrive) {
            Button("Allow Access") { model.setICloudDriveAllowed(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("SwiftKey will also find files in iCloud Drive. macOS may ask you to allow SwiftKey to access it. Files in other apps' iCloud folders are not searched.")
        }
    }
}

// MARK: - Ignored files

private struct LaunchaIgnoreSection: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var loaded = false
    @State private var pendingSave: Task<Void, Never>?
    /// What this box saved last, so its own save never resets what is being typed.
    @State private var lastSaved: [String]?

    /// Non-empty lines as typed, comments included: launcher.json shows what the box shows.
    private static func patterns(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        let launcha = model.config.launcha
        let problems = LaunchaIgnorePatterns(launcha.ignore, home: NSHomeDirectory()).problems
        Section {
            SettingsToggle("Respect .gitignore",
                           detail: "Skip files excluded by a repository or your global Git settings.",
                           isOn: model.binding(\.launcha.respectGitignore))
            VStack(alignment: .leading, spacing: 6) {
                Text("Ignore these files and folders").font(.system(size: 13))
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(minHeight: 96)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                    .accessibilityLabel("Ignored files, one pattern per line")
                ForEach(problems, id: \.pattern) { problem in
                    Text(problem.description).font(.caption).foregroundStyle(Color.accentColor)
                }
                Text("Enter one .gitignore pattern per line. For example, build/ skips build folders and *.tmp skips temporary files.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        } header: { SettingsSectionTitle("Ignored files") }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = launcha.ignore.joined(separator: "\n")
        }
        .onChange(of: text) { scheduleSave() }
        .onChange(of: launcha.ignore) { _, saved in
            // launcher.json changed elsewhere: show it, unless it is what the box already says.
            guard saved != lastSaved, Self.patterns(text) != saved else { return }
            text = saved.joined(separator: "\n")
        }
        .onDisappear { save() }
    }

    /// Saves after a pause in typing, not on every key.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            save()
        }
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        let patterns = Self.patterns(text)
        guard loaded, patterns != model.config.launcha.ignore else { return }
        lastSaved = patterns
        model.update { $0.launcha.ignore = patterns }
    }
}

// MARK: - Advanced

private struct AdvancedSettings: View {
    @Environment(AppModel.self) private var model
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Show in Finder") { model.revealConfigFile() }
                        Button("Open in Editor") { model.openConfigFile() }
                        Button("Reload") { model.reload() }
                    }
                    .fixedSize()
                } label: {
                    Label {
                        Text(model.store.displayPath)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .help(model.store.displayPath)
                    } icon: {
                        Image(systemName: "doc.text").foregroundStyle(.secondary)
                    }
                }
            } header: { SettingsSectionTitle("Launcher preferences") } footer: {
                Text("Changes reload automatically. Use Menu Editor to choose or edit the YAML menu.")
            }
            .id("config")
            Section {
                LabeledContent("Launcher preferences backup") {
                    HStack(spacing: 8) {
                        Button("Export…", action: export)
                        Button("Import…", action: importConfig)
                    }
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(Color.accentColor)
                }
            } header: { SettingsSectionTitle("Import and export") } footer: {
                Text("This includes launcher preferences, quicklinks and window layouts. The YAML menu and micro-apps are separate.")
            }
            .id("backup")
        }
        .toolSettingsForm()
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "launcher.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LauncherConfigCodec.encode(model.config).write(to: url, options: .atomic)
            message = "Exported to \(url.lastPathComponent)."
        } catch {
            message = "Export failed: \(error.localizedDescription)"
        }
    }

    private func importConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let imported = try LauncherConfigCodec.decode(Data(contentsOf: url))
            try model.replaceConfig(imported)
            message = "Imported \(url.lastPathComponent)."
        } catch let error as LauncherConfigError {
            message = "Import failed: " + ConfigStore.LoadError.invalid(error).message
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Micro-apps

private struct MicroAppsSection: View {
    @Environment(AppModel.self) private var model
    @State private var folderError: String?
    @State private var showingGallery = false

    var body: some View {
        Section {
            HStack {
                Text(model.microApps.isEmpty ? "No micro-apps installed" : "\(model.microApps.count) installed")
                Spacer()
                Button("Browse Gallery…", systemImage: "square.stack.3d.up") { showingGallery = true }
                    .sheet(isPresented: $showingGallery) { MicroAppGalleryView().environment(model) }
            }
            if !model.microApps.isEmpty {
                MicroAppList(entries: model.microApps)
            }
            if !model.microAppIssues.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(model.microAppIssues.enumerated()), id: \.offset) { _, issue in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(issue.file):\(issue.line)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Color.accentColor)
                                Text(issue.message).font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .frame(maxHeight: 140)
            }
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(model.microStore.displayPath).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(.secondary).textSelection(.enabled).help(model.microStore.displayPath)
                Spacer(minLength: 0)
                Button("Show in Finder") { folderError = model.openMicroAppsFolder() }
                Button("Reload") { model.reload() }
            }
            if let folderError {
                Text(folderError).font(.caption).foregroundStyle(.red)
            }
        } header: {
            Text("Library")
        } footer: {
            Text("Each micro-app is a YAML file. SwiftKey reloads changes automatically.")
                .help("Errors are logged to \(model.microStore.logDisplayPath).")
        }
        .id("micro-apps")
        Section("Authoring") {
            LabeledContent("Create or edit a micro-app") {
                Button("Configure with Chat") { model.openChatta(mode: .configure) }
                Button("Copy Agent Prompt") { model.copyAgentPrompt() }
                    .help("Copy instructions for a coding agent, then add your task.")
            }
        }
        .id("authoring")
        Section {
            let access = model.accessibility.access
            LabeledContent("Accessibility") {
                HStack(spacing: 8) {
                    if access.isTrusted {
                        Label("Allowed", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    } else {
                        Text("Not allowed").foregroundStyle(Color.accentColor)
                        Button("Allow…") { model.accessibility.show() }
                    }
                }
            }
            .onAppear { access.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in access.refresh() }
        } header: {
            Text("Permissions")
        } footer: {
            Text("Allow Accessibility for micro-apps that read selected text or window details, press keys or paste.")
        }
        .id("micro-permissions")
        Section {
            let settings = model.config.microApps
            LabeledContent("Result panel width") {
                SettingsStepper("Result panel width", value: model.binding(\.microApps.resultWidth),
                                in: MicroAppsSettings.resultWidthRange, step: 20, display: "\(settings.resultWidth) pt")
            }
            LabeledContent("Result text size") {
                SettingsStepper("Result text size", value: model.binding(\.microApps.resultTextSize),
                                in: MicroAppsSettings.resultTextSizeRange, step: 1, display: "\(settings.resultTextSize) pt")
            }
            LabeledContent {
                SettingsStepper("Running panel delay", value: model.binding(\.microApps.runningPanelDelay),
                                in: MicroAppsSettings.runningPanelDelayRange, step: 50,
                                display: "\(settings.runningPanelDelay) ms")
            } label: {
                Text("Running panel delay")
                Text("The Running panel shows only when a run takes longer. A quicker run goes straight to its question or result.")
            }
            LabeledContent {
                HStack(spacing: 6) {
                    TextField("", value: Binding(get: { settings.maxTimeout }, set: { value in
                        let range = MicroAppsSettings.maxTimeoutRange
                        model.update { $0.microApps.maxTimeout = min(max(value, range.lowerBound), range.upperBound) }
                    }), format: .number.grouping(.never))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .accessibilityLabel("Maximum micro-app run timeout in seconds")
                    Text("seconds").foregroundStyle(.secondary)
                }
            } label: {
                Text("Maximum run timeout")
                Text("Micro-apps default to 60 seconds and can set their own `timeout` up to this maximum.")
            }
        } header: { SettingsSectionTitle("Result panel and limits") }
        .id("micro-limits")
    }
}

/// Every file of the micro-apps folder with its name, id and state, and the hotkey of each working one.
private struct MicroAppList: View {
    let entries: [MicroAppEntry]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                ForEach(["Icon", "Name", "Id", "File", "State", "Hotkey"], id: \.self) { title in
                    Text(title).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(entries, id: \.file) { entry in
                GridRow {
                    if let id = entry.app?.id {
                        MicroIconCell(micro: id, fileIcon: entry.app?.icon)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                    Text(entry.app?.shownName ?? "—").lineLimit(1)
                    Text(entry.app?.id ?? entry.fileID).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    Text(entry.file).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    if entry.isBroken {
                        Label("broken", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.accentColor)
                            .help(entry.issues.first.map { "line \($0.line): \($0.message)" } ?? "")
                    } else {
                        Label("good", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    }
                    if let id = entry.app?.id {
                        MicroHotkeyCell(micro: id)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Click to record the global hotkey that starts a micro-app without the leader; ✕ removes it.
struct MicroHotkeyCell: View {
    let micro: String
    @Environment(AppModel.self) private var model
    @State private var recording = HotkeyRecording()

    private var hotkey: Hotkey? { model.config.microHotkeys.first { $0.micro == micro }?.hotkey }

    /// Why the saved hotkey does not work: a config issue or a key macOS refused.
    private var problem: String? {
        if let reason = model.microHotkeyProblems[micro] { return reason }
        let prefix = micro + ": "
        return model.issues.first { $0.kind == .microHotkey && $0.message.hasPrefix(prefix) }
            .map { String($0.message.dropFirst(prefix.count)) }
    }

    var body: some View {
        let hotkey = hotkey
        let isRecording = recording.isRecording
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    if isRecording { recording.cancel() } else { recording.start(model: model, for: .micro(micro)) }
                } label: {
                    Group {
                        if isRecording {
                            let preview = recording.preview
                            Text(preview.isEmpty ? "Press a key…" : preview)
                                .foregroundStyle(preview.isEmpty ? Color.secondary : Color.primary)
                        } else if let hotkey {
                            Text(hotkey.display)
                        } else {
                            Text("Record").foregroundStyle(Color.secondary)
                        }
                    }
                    .frame(minWidth: 90, alignment: .leading)
                    .shortcutFieldChrome(recording: isRecording, size: .small)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hotkey.map { "Hotkey of \(micro): \($0.display). Click to change." }
                                    ?? "Record a hotkey for \(micro)")
                if hotkey != nil, !isRecording {
                    Button { model.setMicroHotkey(nil, for: micro) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove the hotkey")
                    .accessibilityLabel("Remove the hotkey of \(micro)")
                }
                if let problem, !isRecording {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.accentColor).help(problem)
                }
            }
            if let warning = recording.warning {
                Text(warning).foregroundStyle(Color.accentColor)
                    .frame(maxWidth: 220, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { recording.cancel() }
        .onChange(of: hotkey) { recording.cancel() }
    }
}
