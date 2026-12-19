import BobukCore
// The sheet that adds a quicklink, the "Open with" menu and the hotkey cells of the Quicklinks table.
import AppKit
import SwiftUI
import SwiftKeyCore

/// A new quicklink is kept as a draft: Cancel never leaves one behind.
struct QuicklinkEditor: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void
    @State private var draft = Quicklink(name: "", link: "")
    @State private var saveError: String?

    var body: some View {
        let url = draft.url
        VStack(alignment: .leading, spacing: 12) {
            Text("New quicklink").font(.caption).foregroundStyle(Color.accentColor)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Link").gridColumnAlignment(.trailing)
                    HStack {
                        TextField("https://…, ~/Documents or slack://…", text: $draft.link)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Button("Choose…", action: chooseFile)
                    }
                }
                GridRow {
                    Text("Name")
                    TextField(Quicklink.suggestedName(for: draft.link).isEmpty ? "Name" : Quicklink.suggestedName(for: draft.link),
                              text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Alias")
                    TextField("Another name to search for", text: $draft.alias).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Open with")
                    OpenWithMenu(link: draft.link, app: $draft.openWith).frame(width: 220, alignment: .leading)
                }
                GridRow {
                    Text("Hotkey")
                    QuicklinkHotkeyButton(index: nil, hotkey: draft.hotkey, onRecord: { draft.hotkey = $0 },
                                          onRemove: { draft.hotkey = nil })
                }
            }
            Group {
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.accentColor)
                } else if url == nil, !draft.link.trimmingCharacters(in: .whitespaces).isEmpty {
                    Label("Not a URL or a path.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.accentColor)
                } else {
                    Text("Web links, deep links such as slack:// and paths of files or folders.").foregroundStyle(Color.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: close).buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button("Add", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(url == nil)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(16)
        .frame(width: 460)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func save() {
        var link = draft
        link.link = link.link.trimmingCharacters(in: .whitespacesAndNewlines)
        link.alias = link.alias.trimmingCharacters(in: .whitespacesAndNewlines)
        if link.name.trimmingCharacters(in: .whitespaces).isEmpty { link.name = Quicklink.suggestedName(for: link.link) }
        do {
            try model.addQuicklink(link)
            close()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draft.link = (url.path as NSString).abbreviatingWithTildeInPath
    }
}

/// "Default app" or a chosen app: the apps that can open the link, or any app through "Choose…".
/// The choice is saved as a bundle identifier, or as the path of an app without one.
struct OpenWithMenu: View {
    let link: String
    @Binding var app: String?

    var body: some View {
        Menu {
            let handlers = OpenWithHandlers.lookup(link)
            Button(handlers.defaultTitle) { app = nil }
            Divider()
            ForEach(handlers.apps, id: \.target) { handler in
                Button { app = handler.target } label: {
                    Label { Text(handler.name) } icon: { Image(nsImage: handler.icon) }
                }
            }
            if !handlers.apps.isEmpty { Divider() }
            Button("Choose…") { if let chosen = Self.chooseApp() { app = chosen } }
        } label: {
            Self.label(app)
        }
        .menuStyle(.borderlessButton)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .controlSize(.small)
        .accessibilityLabel("Open with")
    }

    @ViewBuilder static func label(_ app: String?) -> some View {
        if let app {
            Text(ActionRunner.appURL(app).map(name(of:)) ?? app).lineLimit(1).truncationMode(.tail)
        } else {
            Text("Default app").foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// An app picked in an open panel, or nil when cancelled.
    static func chooseApp() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return target(of: url)
    }

    static func target(of url: URL) -> String {
        Bundle(url: url)?.bundleIdentifier.flatMap { $0.isEmpty ? nil : $0 } ?? (url.path as NSString).abbreviatingWithTildeInPath
    }

    static func name(of url: URL) -> String {
        FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(of url: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

/// The "Open with" cell of the Quicklinks table: the same choices as `OpenWithMenu`, but the menu is
/// built only when clicked. A SwiftUI menu in every row made the table slow with a few dozen quicklinks.
struct OpenWithButton: View {
    let link: String
    @Binding var app: String?

    var body: some View {
        Button(action: showMenu) {
            HStack(spacing: 3) {
                OpenWithMenu.label(app).foregroundStyle(app == nil ? Color.secondary : Color.accentColor)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Open with")
    }

    private func showMenu() {
        let handlers = OpenWithHandlers.lookup(link)
        let menu = NSMenu()
        menu.addItem(ActionMenuItem(handlers.defaultTitle) { app = nil })
        menu.addItem(.separator())
        for handler in handlers.apps {
            let item = ActionMenuItem(handler.name) { app = handler.target }
            item.image = handler.icon
            item.state = app == handler.target ? .on : .off
            menu.addItem(item)
        }
        if !handlers.apps.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ActionMenuItem("Choose…") { if let chosen = OpenWithMenu.chooseApp() { app = chosen } })
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

/// A menu item that runs a closure.
private final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

/// The apps that open a link, looked up once per link. SwiftUI builds a menu's items with the row, not when it
/// opens, so without the cache every row of the Quicklinks table asked Launch Services and the disk on each render.
@MainActor enum OpenWithHandlers {
    struct App {
        let target: String
        let name: String
        let icon: NSImage
    }

    struct Handlers {
        let defaultTitle: String
        /// By name, without duplicates.
        let apps: [App]
    }

    private static var cache: [String: Handlers] = [:]

    static func lookup(_ link: String) -> Handlers {
        if let cached = cache[link] { return cached }
        let handlers = resolve(link)
        cache[link] = handlers
        return handlers
    }

    private static func resolve(_ link: String) -> Handlers {
        guard let url = Quicklink.url(for: link) else { return Handlers(defaultTitle: "Default app", apps: []) }
        let defaultTitle = NSWorkspace.shared.urlForApplication(toOpen: url)
            .map { "Default app (\(OpenWithMenu.name(of: $0)))" } ?? "Default app"
        var seen: Set<String> = []
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
            .map { (url: $0, target: OpenWithMenu.target(of: $0)) }
            .filter { seen.insert($0.target).inserted }
            .map { App(target: $0.target, name: OpenWithMenu.name(of: $0.url), icon: OpenWithMenu.icon(of: $0.url)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Handlers(defaultTitle: defaultTitle, apps: apps)
    }
}

/// The hotkey of a saved quicklink, with why it does not work.
struct QuicklinkHotkeyCell: View {
    let index: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        let link = model.config.quicklinks.indices.contains(index) ? model.config.quicklinks[index] : nil
        QuicklinkHotkeyButton(index: index, hotkey: link?.hotkey, problem: link.flatMap(problem),
                              onRemove: { try? model.setQuicklinkHotkey(nil, at: index) })
    }

    /// A config issue, or a key macOS refused.
    private func problem(_ link: Quicklink) -> String? {
        guard let hotkey = link.hotkey else { return nil }
        if let reason = model.quicklinkHotkeyProblems[hotkey] { return reason }
        let prefix = link.title + ": "
        return model.issues.first { $0.kind == .quicklinkHotkey && $0.message.hasPrefix(prefix) }
            .map { String($0.message.dropFirst(prefix.count)) }
    }
}

/// Click to record; ✕ removes. A saved quicklink (`index`) saves the key itself, a new one gets it through `onRecord`.
struct QuicklinkHotkeyButton: View {
    let index: Int?
    let hotkey: Hotkey?
    var problem: String?
    var onRecord: ((Hotkey) -> Void)?
    let onRemove: () -> Void
    @Environment(AppModel.self) private var model
    /// Made on the first click: a recorder in every row made the table slow with a few dozen quicklinks.
    @State private var recording: HotkeyRecording?

    var body: some View {
        let isRecording = recording?.isRecording ?? false
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    let recorder = recording ?? HotkeyRecording()
                    recording = recorder
                    if isRecording { return recorder.cancel() }
                    recorder.onRecord = onRecord
                    recorder.start(model: model, for: .quicklink(index))
                } label: {
                    Group {
                        if isRecording {
                            let preview = recording?.preview ?? ""
                            Text(preview.isEmpty ? "Press a key…" : preview)
                                .foregroundStyle(preview.isEmpty ? Color.secondary : Color.primary)
                        } else if let hotkey {
                            Text(hotkey.display)
                        } else {
                            Text("Record").foregroundStyle(Color.secondary)
                        }
                    }
                    .frame(minWidth: 60, alignment: .leading)
                    .shortcutFieldChrome(recording: isRecording, size: .small)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hotkey.map { "Hotkey \($0.display). Click to change." } ?? "Record a hotkey")
                if hotkey != nil, !isRecording {
                    Button(action: onRemove) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove the hotkey")
                    .accessibilityLabel("Remove the hotkey")
                }
                if let problem, !isRecording {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.accentColor).help(problem)
                }
            }
            if let warning = recording?.warning {
                Text(warning).font(.caption).foregroundStyle(Color.accentColor)
                    .frame(maxWidth: 220, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { recording?.cancel() }
        .onChange(of: hotkey) { recording?.cancel() }
    }
}
