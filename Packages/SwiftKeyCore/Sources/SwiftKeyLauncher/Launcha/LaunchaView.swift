import BobukCore
import AppKit
import SwiftUI
import SwiftKeyCore

struct LaunchaView: View {
    let model: LaunchaModel
    let chrome: LaunchaChrome
    let onActivate: (_ reveal: Bool) -> Void
    let onDismiss: () -> Void
    var onEditShortcut: (LaunchaRow) -> Void = { _ in }
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        ZStack(alignment: .top) {
            // A click beside the card closes launcha.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
            LaunchaCard(model: model, chrome: chrome, onActivate: onActivate, onDismiss: onDismiss,
                        onEditShortcut: onEditShortcut, onOpenSettings: onOpenSettings)
                .padding(.top, 8)
        }
        .scaledPanelText()
    }
}

private struct LaunchaCard: View {
    @Bindable var model: LaunchaModel
    let chrome: LaunchaChrome
    let onActivate: (_ reveal: Bool) -> Void
    let onDismiss: () -> Void
    let onEditShortcut: (LaunchaRow) -> Void
    let onOpenSettings: (() -> Void)?
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let editor = chrome.shortcutEditor {
                LaunchaShortcutEditorView(editor: editor).padding(18)
            } else {
                PanelSearchBar(settings: onOpenSettings) {
                    LaunchaSearchField(text: $model.query, placeholder: "Search menu, apps and files",
                                       focusToken: chrome.focusToken,
                                       onMove: { model.moveSelection(by: $0) },
                                       onSubmit: { onActivate(false) }, onCancel: onDismiss)
                }
                if !model.rows.isEmpty || model.statusMessage != nil { Divider().padding(.horizontal, 8) }
                results
                if let row = model.selectedRow, let problem = chrome.appShortcutProblems[row.id] {
                    notice(problem, symbol: "exclamationmark.triangle", color: .orange).padding(.horizontal, 16)
                }
                notices.padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 8)
        .frame(width: LaunchaController.cardWidth * scale)
        .swiftKeyPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search")
    }

    @ViewBuilder private var results: some View {
        if model.rows.isEmpty {
            if let message = model.statusMessage {
                Label {
                    Text(message.text).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    if case .problem = message { Image(systemName: "exclamationmark.triangle") }
                }
                .scaledFont(size: 12)
                .foregroundStyle(messageColor(message))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12).padding(.horizontal, 16)
                .accessibilityAddTraits(.updatesFrequently)
            }
        } else {
            ResultList(model: model, chrome: chrome, onActivate: onActivate)
                .padding(.top, 6)
        }
    }

    private func messageColor(_ message: LaunchaModel.Message) -> Color {
        if case .problem = message { return .accentColor }
        return .secondary
    }

    @ViewBuilder private var notices: some View {
        if let incomplete = model.incompleteMessage {
            notice(incomplete, symbol: "exclamationmark.triangle", color: .accentColor)
        }
        if let problem = model.consentError ?? model.historyIssue {
            notice(problem, symbol: "exclamationmark.triangle", color: .accentColor)
        }
        if model.isExplainingConsent {
            ConsentExplanation(onAllow: {
                model.allowProtectedFolders()
                chrome.focusToken += 1
            }, onCancel: {
                model.isExplainingConsent = false
                chrome.focusToken += 1
            })
            .padding(.top, 10)
        } else if model.showsConsentNotice {
            HStack(spacing: 6) {
                Image(systemName: "lock").scaledFont(size: 10)
                Text("Desktop, Documents and Downloads were not searched.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button("Search Them…") { model.isExplainingConsent = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("Explains what changes and which macOS prompts may appear")
            }
            .scaledFont(size: 11)
            .foregroundStyle(Color.secondary)
            .padding(.top, 10)
        }
    }

    private func notice(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .scaledFont(size: 11)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
    }
}

private struct ConsentExplanation: View {
    let onAllow: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Search Desktop, Documents and Downloads?")
                .scaledFont(size: 12, weight: .semibold)
            Text("SwiftKey will also list apps on your Desktop and find files in these folders. macOS may ask you to allow SwiftKey to access each folder. Search closes while macOS asks. You can turn this off in Settings.")
                .scaledFont(size: 11)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not Now", action: onCancel).buttonStyle(.bordered)
                Button("Allow Access", action: onAllow).buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

private struct ResultList: View {
    let model: LaunchaModel
    let chrome: LaunchaChrome
    let onActivate: (_ reveal: Bool) -> Void

    static let rowHeight: CGFloat = 44
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        let rows = model.rows
        let selection = model.selection
        let preparedQuery = model.query.isEmpty ? nil : FuzzyQuery(model.query)
        let fileLayouts = model.fileLayouts(of: model.query.trimmingCharacters(in: .whitespacesAndNewlines))
        let shortcuts = chrome.hotkeys
        let running = model.running
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        ResultRow(row: row, menuIcon: model.menuIcon, preparedQuery: preparedQuery, fileLayouts: fileLayouts, selected: index == selection, icons: chrome.icons,
                                  shortcut: row.shortcutTarget.flatMap { shortcuts[$0] }, running: row.isApp && running.contains(row.id)) {
                            model.select(row.id)
                            onActivate(false)
                        }
                        .id(row.id)
                    }
                }
                // Rows keep their place; the scroller sits in the gutter at the card's edge.
                .padding(.horizontal, 8)
            }
            .scrollIndicators(CGFloat(rows.count) * Self.rowHeight * scale > chrome.maxListHeight ? .automatic : .never)
            .frame(height: min(CGFloat(rows.count) * Self.rowHeight * scale, chrome.maxListHeight))

            .onChange(of: selection) {
                // No animation: also right for Reduce Motion.
                if rows.indices.contains(selection) { proxy.scrollTo(rows[selection].id) }
            }
            .onChange(of: model.rowsVersion) {
                // Refreshes preserve the selected result; keep it visible after reordering too.
                if rows.indices.contains(selection) {
                    proxy.scrollTo(rows[selection].id, anchor: selection == 0 ? .top : nil)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search results")
    }
}

extension LaunchaRow {
    /// Character offsets of the first of `layouts` in `name`, matched as the file search does; nil
    /// when `name` contains none of them.
    static func literalPositions(of layouts: [String], in name: String) -> [Int]? {
        guard let range = LaunchaSpotlight.nameRange(of: layouts, in: name) else { return nil }
        let start = name.distance(from: name.startIndex, to: range.lowerBound)
        return Array(start..<(start + name.distance(from: range.lowerBound, to: range.upperBound)))
    }
}

private struct ResultRow: View {
    let row: LaunchaRow
    let menuIcon: ((String) -> Image?)?
    /// Prepared once per list so rows do not re-parse the query or keyboard layout variants.
    let preparedQuery: FuzzyQuery?
    /// The query as typed, and on the other keyboard layouts with `launcha.fileLayoutSwap`: files
    /// are found by name containing one of them, so they highlight it as is.
    let fileLayouts: [String]
    let selected: Bool
    let icons: LaunchaIconCache
    let shortcut: Hotkey?
    /// An app that is already open: a dot under its icon, as in the Dock.
    let running: Bool
    let action: () -> Void
    @Environment(\.panelTextScale) private var scale

    /// Files highlight the typed text, punctuation included; other rows the fuzzy match.
    private var title: AttributedString {
        if row.isCalculation { return AttributedString(row.name) }
        if case .file = row.kind, let positions = LaunchaRow.literalPositions(of: fileLayouts, in: row.name) {
            return .highlighting(row.name, positions: positions)
        }
        return preparedQuery.map { .highlighting(row.name, query: $0) } ?? AttributedString(row.name)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if case .menu(let item, _) = row.kind {
                    if let id = item.itemID, let icon = menuIcon?(id) {
                        icon.resizable().scaledToFit().frame(width: 24 * scale, height: 24 * scale)
                    } else {
                        Image(systemName: Self.symbol(for: item.kind))
                            .scaledFont(size: 16).frame(width: 24 * scale, height: 24 * scale)
                    }
                } else if case .clipbawd = row.kind {
                    Image(systemName: "list.clipboard").scaledFont(size: 16).frame(width: 24, height: 24)
                } else if case .schedule = row.kind {
                    Image(systemName: "calendar").scaledFont(size: 16).frame(width: 24, height: 24)
                } else if case .chatta = row.kind {
                    Image(systemName: "sparkles").scaledFont(size: 16).frame(width: 24, height: 24)
                } else if case .emojja = row.kind {
                    Image(systemName: "face.smiling").scaledFont(size: 16).frame(width: 24, height: 24)
                } else if case .windowSwitch = row.kind {
                    Image(systemName: TingPanel.windows.symbol).scaledFont(size: 16).frame(width: 24, height: 24)
                } else if case .window(let window) = row.kind {
                    if let url = window.appURL {
                        RowIcon(url: url, icons: icons)
                    } else {
                        Image(systemName: "macwindow").scaledFont(size: 16).frame(width: 24 * scale, height: 24 * scale)
                    }
                } else if row.isLowkeySite {
                    Image(systemName: "globe").scaledFont(size: 16).frame(width: 24, height: 24)
                } else if case .settingsPane = row.kind, let app = ResultRow.systemSettingsApp {
                    RowIcon(url: app, icons: icons)
                } else if case .quicklink(let link, _) = row.kind {
                    if let url = Self.iconURL(of: link) {
                        RowIcon(url: url, icons: icons)
                    } else {
                        Image(systemName: "link").scaledFont(size: 16).frame(width: 24 * scale, height: 24 * scale)
                    }
                } else if row.isShortcut {
                    Image(systemName: "square.2.layers.3d").scaledFont(size: 16).frame(width: 24 * scale, height: 24 * scale)
                } else if row.isMicro {
                    MicroRowIcon(isWorking: row.isWorking, icon: row.microIcon)
                } else if row.isCalculation {
                    Image(systemName: "equal.square.fill").scaledFont(size: 20)
                        .foregroundStyle(selected ? .white : Color.accentColor).frame(width: 24 * scale)
                } else if let url = row.url {
                    RowIcon(url: url, icons: icons)
                        .overlay(alignment: .bottom) { if running { RunningDot() } }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .scaledFont(size: row.isCalculation ? 16 : 14, weight: row.isCalculation ? .semibold : .medium,
                                    design: row.isCalculation ? .monospaced : nil)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.disabled)
                    if !row.detail.isEmpty {
                        Text(row.detail).scaledFont(size: 11.5)
                            .foregroundStyle(selected ? .white.opacity(0.85) : (row.isWorking ? Color.secondary : .orange))
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                if let shortcut {
                    Text(shortcut.display).scaledFont(size: 10, design: .monospaced)
                        .foregroundStyle(selected ? .white.opacity(0.85) : Color.secondary)
                        .accessibilityLabel("Global shortcut \(shortcut.display)")
                }
                if let kindLabel {
                    Text(kindLabel).font(.caption2)
                        .foregroundStyle(selected ? .white.opacity(0.85) : Color.secondary)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(selected ? Color.white : .primary)
            .padding(.horizontal, 10)
            .frame(height: ResultList.rowHeight * scale)
            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Focus stays in the search field: with macOS keyboard navigation on, a focused row would
        // draw a ring that looks like a second selection (#46).
        .focusable(false)
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(accessibilityHint)
        .contextMenu {
            if row.shortcutTarget != nil {
                Button(shortcut == nil ? "Set Global Shortcut…" : "Change Global Shortcut…",
                       systemImage: "keyboard") {
                    NotificationCenter.default.post(name: .launchaEditShortcut, object: row.id)
                }
                if shortcut != nil {
                    Button("Remove Global Shortcut", systemImage: "keyboard.badge.ellipsis", role: .destructive) {
                        NotificationCenter.default.post(name: .launchaRemoveShortcut, object: row.id)
                    }
                }
            }
        }
    }

    static func symbol(for kind: LaunchaMenuCandidate.Kind) -> String {
        switch kind {
        case .action: "bolt"
        case .group: "folder"
        case .batch: "square.stack.3d.up"
        case .dynamic: "list.bullet.rectangle"
        }
    }

    private var kindLabel: String? {
        switch row.kind {
        case .menu(let item, _):
            switch item.kind {
            case .action: "Action"
            case .group, .dynamic: "Menu"
            case .batch: "Batch"
            }
        case .micro: row.isWorking ? "Micro-app" : "Errors"
        case .app: "App"
        case .file, .settingsPane, .shortcut, .quicklink, .lowkeySite: nil
        case .calculation: "Copy"
        case .window: "Window"
        case .clipbawd, .schedule, .chatta, .emojja, .windowSwitch: "Tool"
        }
    }

    /// A local file shows its own icon; a link the icon of the app that opens it.
    private static func iconURL(of link: Quicklink) -> URL? {
        guard let url = link.url else { return nil }
        if url.isFileURL { return url }
        if let app = link.openWith { return ActionRunner.appURL(app) }
        return NSWorkspace.shared.urlForApplication(toOpen: url)
    }

    /// System Settings: its icon stands for every pane.
    private static let systemSettingsApp = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences")

    private var help: String {
        if row.isMicro { return row.detail.isEmpty ? row.name : "\(row.name): \(row.detail)" }
        if row.isCalculation { return row.name }
        if row.isLowkeySite { return "\(row.name): \(row.detail)" }
        if row.isShortcut { return "Run the shortcut \(row.name)" }
        if case .quicklink(let link, _) = row.kind { return "\(row.name): \(link.link)" }
        if case .clipbawd = row.kind { return "Open Clipboard History" }
        if case .schedule = row.kind { return "Open My Schedule calendar" }
        if case .chatta = row.kind { return "Open Chat" }
        if row.isSettingsPane { return "Open \(row.name) in System Settings" }
        if case .emojja = row.kind { return "Open Emoji & Symbols" }
        if case .windowSwitch = row.kind { return "Open Switch Window" }
        if row.isWindow { return "Switch to \(row.name) in \(row.detail)" }
        return row.isApp ? row.name : row.url?.path ?? row.name
    }

    private var accessibilityLabel: String {
        switch row.kind {
        case .app: running ? "\(row.name), app, running" : "\(row.name), app"
        case .file: "\(row.name), file in \(row.detail)"
        case .micro(_, _, let isWorking):
            isWorking ? "\(row.name), micro-app" : "\(row.name), micro-app, not working. \(row.detail)"
        case .calculation: "Result \(row.name)"
        case .clipbawd: "Clipboard History"
        case .schedule: "My Schedule, calendar events and availability"
        case .chatta: "Chat, AI agent"
        case .emojja: "Emoji & Symbols"
        case .windowSwitch: "Switch Window, open windows"
        case .window(let window): window.isOnOtherSpace ? "\(window.appName), on another Space" : "\(row.name), window of \(row.detail)"
        case .lowkeySite: "\(row.name), lowkey site. \(row.detail)"
        case .settingsPane: "\(row.name), System Settings pane"
        case .shortcut: "\(row.name), shortcut"
        case .menu: "\(row.name), menu item. \(row.detail)"
        case .quicklink: "\(row.name), quicklink. \(row.detail)"
        }
    }

    private var accessibilityHint: String {
        switch row.kind {
        case .app: "Opens the app"
        case .file: "Opens the file with its usual app"
        case .micro(_, _, let isWorking): isWorking ? "Starts the micro-app" : "Shows the error of the file"
        case .calculation: "Copies the result"
        case .clipbawd: "Opens clipboard history"
        case .schedule: "Opens upcoming calendar events and availability"
        case .chatta: "Opens Chat"
        case .emojja: "Opens the emoji and symbols picker"
        case .windowSwitch: "Lists the open windows to switch to"
        case .window: "Switches to the window"
        case .lowkeySite: "Opens the site in its lowkey profile"
        case .settingsPane: "Opens the pane in System Settings"
        case .shortcut: "Runs the shortcut"
        case .menu: "Runs the menu item"
        case .quicklink(let link, _): link.openWith == nil ? "Opens the link" : "Opens the link with its app"
        }
    }
}

/// A micro-app has no app icon: its own `icon`, else a terminal symbol, or a warning for a broken file.
private struct MicroRowIcon: View {
    let isWorking: Bool
    let icon: MicroIcon?
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        Group {
            if isWorking, icon != nil {
                MicroIconView(icon: icon, size: 16)
            } else {
                Image(systemName: isWorking ? MicroIcon.defaultSymbol : "exclamationmark.triangle")
                    .scaledFont(size: 13, weight: .medium)
            }
        }

            .frame(width: 24 * scale, height: 24 * scale)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
            .accessibilityHidden(true)
    }
}

/// Below the 24-point icon, inside the 40-point row, so it costs no layout.
private struct RunningDot: View {
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        Circle().fill(Color.secondary).frame(width: 2.5 * scale, height: 2.5 * scale).offset(y: 4.5 * scale).accessibilityHidden(true)
    }
}

private struct RowIcon: View {
    let url: URL
    let icons: LaunchaIconCache
    @State private var image: NSImage?
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06))
            }
        }
        .frame(width: 24 * scale, height: 24 * scale)
        .accessibilityHidden(true)
        .task(id: url) { image = await icons.icon(for: url) }
    }
}
