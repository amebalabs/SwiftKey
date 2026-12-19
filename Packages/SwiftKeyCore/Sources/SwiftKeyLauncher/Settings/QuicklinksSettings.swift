// Quicklinks: a table over `LauncherConfig.quicklinks`, edited in place like Bindings; new ones come from `QuicklinkEditor`.
import AppKit
import BobukCore
import SwiftUI
import SwiftKeyCore

/// One table row: a quicklink, its index in `LauncherConfig.quicklinks` and why it cannot open, if so.
private struct QuicklinkRow: Identifiable {
    let id: Int
    let link: Quicklink
    let issue: String?
}

struct QuicklinksSettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<Int> = []
    @State private var query = ""
    @State private var isAdding = false

    private var allRows: [QuicklinkRow] {
        model.config.quicklinks.enumerated().map { index, link in
            QuicklinkRow(id: index, link: link, issue: Self.issue(of: link))
        }
    }

    private var rows: [QuicklinkRow] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return allRows }
        let fuzzy = FuzzyQuery(query)
        return allRows.filter { fuzzy.bestMatch(in: [$0.link.title, $0.link.alias, $0.link.link]) != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Filter", text: $query, prompt: Text("Filter by name, alias or link"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .padding(10)

            Table(rows, selection: $selection) {
                TableColumn("Name") { row in
                    HStack {
                        QuicklinkIcon(link: row.link, size: 16)
                        QuicklinkTextCell(text: row.link.name, placeholder: "Name") { text in update(row) { $0.name = text } }
                        if let issue = row.issue {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.accentColor)
                                .help(issue)
                                .accessibilityLabel(issue)
                        }
                    }
                }
                .width(min: 100, ideal: 140)
                TableColumn("Alias") { row in
                    QuicklinkTextCell(text: row.link.alias, placeholder: "Alias") { text in update(row) { $0.alias = text } }
                }
                .width(min: 44, ideal: 60, max: 120)
                TableColumn("Link") { row in
                    QuicklinkTextCell(text: row.link.link, placeholder: "URL, path or deep link",
                                      font: .system(size: 12, design: .monospaced)) { text in update(row) { $0.link = text } }
                }
                .width(min: 100, ideal: 160)
                TableColumn("Open with") { row in
                    OpenWithButton(link: row.link.link, app: Binding(
                        get: { row.link.openWith },
                        set: { app in update(row) { $0.openWith = app } }))
                }
                .width(min: 80, ideal: 100, max: 180)
                // Table cells do not inherit the environment: hand the model on, as Bindings does for its popovers.
                TableColumn("Hotkey") { row in QuicklinkHotkeyCell(index: row.id).environment(model) }
                    .width(min: 96, ideal: 110, max: 160)
            }
            .overlay {
                if allRows.isEmpty {
                    ContentUnavailableView {
                        Label("No Quicklinks", systemImage: "link")
                    } description: {
                        Text("Give a website, file or folder a name you can type in Search.")
                    } actions: {
                        Button("Add Quicklink…") { isAdding = true }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor))
                } else if rows.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .controlBackgroundColor))
                }
            }
            .onDeleteCommand(perform: selection.isEmpty ? nil : deleteSelection)
            .contextMenu(forSelectionType: Int.self) { ids in
                if !ids.isEmpty {
                    Button(ids.count == 1 ? "Delete Quicklink" : "Delete \(ids.count) Quicklinks") {
                        model.removeQuicklinks(at: IndexSet(ids))
                        selection.subtract(ids)
                    }
                }
            }
            Divider()
            HStack(spacing: 0) {
                Button { isAdding = true } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                    .help("Add a link, file, folder or deep link")
                    .accessibilityLabel("Add quicklink")
                Divider().frame(height: 14)
                Button(action: deleteSelection) { Image(systemName: "minus").frame(width: 24, height: 20) }
                    .disabled(selection.isEmpty)
                    .help("Delete the selected quicklinks")
                    .accessibilityLabel("Delete selected quicklinks")
                Text("Search finds quicklinks by name and alias. A path opens a file or folder.")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.leading, 10)
                Spacer(minLength: 8)
                Text(allRows.count == 1 ? "1 link" : "\(allRows.count) links")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id("quicklinks")
        .sheet(isPresented: $isAdding) {
            QuicklinkEditor { isAdding = false }
                .environment(model)
        }
    }

    /// Why a quicklink cannot open: a link that is not one, or an app that is gone.
    static func issue(of link: Quicklink) -> String? {
        guard let url = link.url else { return "Not a URL or a path: \(link.link)" }
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) { return "No such file or folder." }
        if let app = link.openWith, ActionRunner.appURL(app) == nil { return "App not found: \(app)" }
        return nil
    }

    private func update(_ row: QuicklinkRow, _ change: (inout Quicklink) -> Void) {
        model.updateQuicklink(at: row.id, change)
    }

    private func deleteSelection() {
        model.removeQuicklinks(at: IndexSet(selection))
        selection = []
    }
}

/// The icon of a local file, or of the app that opens the link; a link symbol when there is neither.
struct QuicklinkIcon: View {
    let link: Quicklink
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let url = iconURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "link").resizable().foregroundStyle(.secondary)
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var iconURL: URL? {
        guard let url = link.url else { return nil }
        if url.isFileURL { return FileManager.default.fileExists(atPath: url.path) ? url : nil }
        if let app = link.openWith { return ActionRunner.appURL(app) }
        return NSWorkspace.shared.urlForApplication(toOpen: url)
    }
}

/// Plain text until clicked, then a text field that saves on Return or when it loses focus; Escape
/// keeps the old text. A text field in every cell made the table slow with a few dozen quicklinks.
private struct QuicklinkTextCell: View {
    let text: String
    let placeholder: String
    var font: Font = .body
    let onCommit: (String) -> Void
    // Not an optional draft unwrapped into a binding: the field reads its binding once more after
    // editing ends, and a force-unwrapped nil traps.
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.plain)
                .font(font)
                .focused($focused)
                .onAppear { focused = true }
                .onSubmit(commit)
                .onExitCommand { editing = false }
                .onChange(of: focused) { if !focused { commit() } }
        } else {
            Text(text.isEmpty ? placeholder : text)
                .font(font)
                .foregroundStyle(text.isEmpty ? Color(nsColor: .placeholderTextColor) : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                // Simultaneous, so the click still selects the row.
                .simultaneousGesture(TapGesture().onEnded {
                    draft = text
                    editing = true
                })
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Click to edit")
        }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if draft != text { onCommit(draft) }
    }
}
