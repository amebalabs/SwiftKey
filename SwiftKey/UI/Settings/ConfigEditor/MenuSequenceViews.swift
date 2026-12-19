import SwiftKeyCore
import SwiftKeyLauncher
import SwiftUI

struct MenuSequenceTable: View {
    @ObservedObject var model: ConfigEditorViewModel
    let query: String
    let edit: (MenuSequence) -> Void
    let record: (MenuSequence) -> Void

    var body: some View {
        let rows = MenuSequence.rows(model.menuItems).filter { $0.matches(query) }
        Table(rows, selection: Binding<UUID?>(
            get: { model.selectedItem?.id },
            set: { model.selectItem(id: $0) }
        )) {
            TableColumn("Keys") { row in
                Button { record(row) } label: {
                    HStack {
                        Text(row.display.isEmpty ? "Record" : row.display)
                            .font(.system(.body, design: .monospaced))
                            .lineLimit(1)
                        Image(systemName: "record.circle").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .help("Record the full sequence for \(row.item.title)")
            }.width(min: 76, ideal: 92)
            TableColumn("Name") { row in
                HStack(spacing: 6) {
                    row.item.iconImage.resizable().scaledToFit().frame(width: 18, height: 18)
                    Text(row.item.title).lineLimit(1)
                    if row.item.hidden == true { Image(systemName: "eye.slash").help("Hidden in the menu") }
                    if let issue = model.validationErrors[row.id]?.first {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(issue.message)
                    }
                }
            }.width(min: 110, ideal: 151)
            TableColumn("Action") { row in
                let count = row.item.submenu?.count ?? 0
                Text(row.item.submenu == nil ? row.item.action ?? "No action" : "\(count) \(count == 1 ? "item" : "items")")
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.width(min: 110, ideal: 180)
            TableColumn("Global hotkey") { row in
                Text(row.item.hotkey.flatMap { Hotkey(string: $0)?.display } ?? "")
            }.width(min: 87, ideal: 92)
            TableColumn("") { row in
                Button { edit(row) } label: { Image(systemName: "chevron.right") }
                    .help("Edit \(row.item.title) in the tree").buttonStyle(.borderless)
            }.width(24)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let row = rows.first(where: { ids.contains($0.id) }) {
                Button("Edit in Tree") { edit(row) }
                Button("Record Sequence…") { record(row) }
            }
        } primaryAction: { ids in
            if let row = rows.first(where: { ids.contains($0.id) }) { edit(row) }
        }
        .overlay {
            if rows.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No Menu Items", systemImage: "list.bullet",
                                           description: Text("Click Add Item to create a binding."))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
    }
}

@MainActor @Observable
final class MenuSequenceRecording: HotkeyRecordingOwner {
    var keys: [String] = []
    var warning: String?
    @ObservationIgnored private let monitor = KeyMonitor()
    @ObservationIgnored private weak var gate: HotkeyRecordingGate?
    @ObservationIgnored private var dismiss: (() -> Void)?

    func start(gate: HotkeyRecordingGate, dismiss: @escaping () -> Void) {
        self.gate = gate
        self.dismiss = dismiss
        gate.begin(self)
        Launcher.current?.recordExtendedKeys(for: self) { [weak self] key in
            self?.warning = nil
            self?.keys.append(key)
        }
        monitor.start { [weak self] event in
            guard let self, event.type == .keyDown else { return event }
            if event.modifierFlags.contains(.command) { return event }
            guard !event.isARepeat else { return nil }
            self.warning = nil
            switch event.keyCode {
            case 53: self.cancel()
            case 51, 117: _ = self.keys.popLast()
            default:
                guard event.modifierFlags.intersection([.control, .option]).isEmpty,
                      let raw = KeyTranslator.keyName(for: event),
                      let key = SequenceKey.normalize(raw), key != "?" else {
                    self.warning = "Use a menu key without Control or Option. Arrows and ? are reserved."
                    return nil
                }
                if key.count > 1, event.modifierFlags.contains(.shift),
                   let shifted = SequenceKey.normalize("shift+" + key) {
                    self.keys.append(shifted)
                } else {
                    self.keys.append(key)
                }
            }
            return nil
        }
    }

    func cancel() {
        monitor.stop()
        Launcher.current?.stopRecordingExtendedKeys(for: self)
        gate?.end(self)
        gate = nil
        let finish = dismiss
        dismiss = nil
        finish?()
    }
}

struct MenuSequenceRecorder: View {
    @EnvironmentObject private var hotkeys: HotkeyCenter
    @Environment(\.dismiss) private var dismiss
    @State private var recording = MenuSequenceRecording()
    let title: String
    let current: [String]
    let problem: ([String]) -> String?
    let apply: ([String]) -> Void

    var body: some View {
        let issue = recording.keys.isEmpty ? nil : problem(recording.keys)
        VStack(alignment: .leading, spacing: 14) {
            Text("Record Sequence").font(.headline)
            Text(title).lineLimit(1).truncationMode(.middle)
            if !current.isEmpty {
                LabeledContent("Current", value: current.map(SequenceKey.display).joined(separator: "  "))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Image(systemName: "keyboard").foregroundStyle(.secondary)
                Text(recording.keys.isEmpty ? "Type the full sequence" : recording.keys.map(SequenceKey.display).joined(separator: "  "))
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(recording.keys.isEmpty ? .secondary : .primary)
                    .lineLimit(2).truncationMode(.head)
                Spacer()
                Button("Clear") { recording.keys = []; recording.warning = nil }
                    .buttonStyle(.link).disabled(recording.keys.isEmpty)
            }
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
            if let message = recording.warning ?? issue {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Missing groups are created automatically. Delete removes the last key. Return and Space count as keys.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { recording.cancel() }
                Button("Apply") {
                    apply(recording.keys)
                    recording.cancel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(recording.keys.isEmpty || issue != nil || recording.warning != nil)
            }
        }
        .padding(20).frame(width: 410)
        .onAppear { recording.start(gate: hotkeys.recordingGate) { dismiss() } }
        .onDisappear { recording.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in recording.cancel() }
    }
}

struct LegacyMenuReview: View {
    @ObservedObject var model: ConfigEditorViewModel
    @State var entries: [LegacyMenuEntry]
    @State private var recording: LegacyMenuEntry?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let result = LegacyMenuEntry.review(entries, in: model.menuItems)
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Quick Menu").font(.title2.bold())
            Text("Choose the bindings to add to your draft. Click a sequence to change it. Conflicts are skipped and your existing menu stays intact.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List($entries) { $entry in
                HStack(spacing: 10) {
                    Toggle("Import \(entry.title)", isOn: $entry.included).labelsHidden()
                        .disabled(entry.action == nil)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                        if let action = entry.action {
                            Text(action).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    Spacer()
                    if let issue = result.issues[entry.id] {
                        Text(issue).font(.caption).foregroundStyle(.orange).frame(maxWidth: 210, alignment: .trailing)
                    }
                    Button { recording = entry } label: {
                        Label(entry.keys.map(SequenceKey.display).joined(separator: "  "), systemImage: "record.circle")
                            .monospaced().lineLimit(1)
                    }
                    .disabled(entry.action == nil)
                }.padding(.vertical, 4)
            }
            .listStyle(.inset).border(.separator)
            HStack {
                Text("Save in Menu Editor to activate the changes.").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Draft (\(result.added.count))") {
                    model.applySequenceEdit(result.menu, selecting: nil)
                    dismiss()
                }
                .disabled(result.added.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 630, height: 440)
        .sheet(item: $recording) { entry in
            MenuSequenceRecorder(title: entry.title, current: entry.keys) { keys in
                let others = LegacyMenuEntry.review(entries.filter { $0.id != entry.id }, in: model.menuItems)
                var candidate = entry
                candidate.keys = keys
                candidate.included = true
                return LegacyMenuEntry.review([candidate], in: others.menu).issues[entry.id]
            } apply: { keys in
                if let i = entries.firstIndex(where: { $0.id == entry.id }) {
                    entries[i].keys = keys
                    entries[i].included = true
                }
            }
        }
    }
}
