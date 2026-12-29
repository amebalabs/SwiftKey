import Foundation
import SwiftKeyCore

/// A view onto a YAML item. The ID stays stable while the editor changes its key or parent.
struct MenuSequence: Identifiable {
    let item: MenuItem
    let keys: [String]
    let parents: [String]
    var id: UUID { item.id }
    var display: String { keys.map(SequenceKey.display).joined(separator: "  ") }

    static func rows(_ items: [MenuItem], prefix: [String] = [], parents: [String] = []) -> [Self] {
        items.flatMap { item -> [Self] in
            let keys = prefix + [SequenceKey.normalize(item.key) ?? item.key]
            return [Self(item: item, keys: keys, parents: parents)]
                + rows(item.submenu ?? [], prefix: keys, parents: parents + [item.title])
        }
    }

    func matches(_ query: String) -> Bool {
        let fields = [item.title, item.action ?? "", item.hotkey ?? "", keys.joined(separator: " "),
                      keys.joined(), display] + parents
        let words = query.split(whereSeparator: \.isWhitespace)
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(String(word)) } }
    }

    enum Conflict: LocalizedError {
        case invalid, missing, recursive, taken(String), blocked(String)
        var errorDescription: String? {
            switch self {
            case .invalid: "Use a valid menu key. SwiftKey reserves ? for help."
            case .missing: "The item is no longer in the menu."
            case .recursive: "A group cannot move inside itself."
            case .taken(let name): "Already assigned to \(name)."
            case .blocked(let name): "\(name) runs an action and can’t contain more keys."
            }
        }
    }

    /// Work on a copy. Never remove an existing action to make room for a longer path.
    static func placing(_ item: MenuItem, at keys: [String], in menu: [MenuItem],
                        moving: Bool = false, groupTitles: [String] = []) throws -> [MenuItem] {
        let normalized = keys.compactMap(SequenceKey.normalize)
        guard !keys.isEmpty, normalized.count == keys.count, !normalized.contains("?") else { throw Conflict.invalid }
        var result = menu
        var source = item
        if moving {
            guard let row = rows(menu).first(where: { $0.id == item.id }) else { throw Conflict.missing }
            source = row.item
            if normalized == row.keys { return menu }
            if source.submenu != nil, normalized.starts(with: row.keys) { throw Conflict.recursive }
            if normalized.dropLast() == row.keys.dropLast() {
                try rename(item.id, path: normalized[...], in: &result)
                return result
            }
            remove(item.id, from: &result)
        }
        try insert(source, at: normalized[...], in: &result, groupTitles: groupTitles)
        return result
    }

    private static func rename(_ id: UUID, path: ArraySlice<String>, in items: inout [MenuItem]) throws {
        guard let key = path.first else { throw Conflict.missing }
        if path.count == 1 {
            if let taken = items.first(where: { $0.id != id && SequenceKey.normalize($0.key) == key }) {
                throw Conflict.taken(taken.title)
            }
            guard let index = items.firstIndex(where: { $0.id == id }) else { throw Conflict.missing }
            items[index].key = key
        } else {
            guard let index = items.firstIndex(where: { SequenceKey.normalize($0.key) == key }),
                  items[index].submenu != nil else { throw Conflict.missing }
            try rename(id, path: path.dropFirst(), in: &items[index].submenu!)
        }
    }

    private static func remove(_ id: UUID, from items: inout [MenuItem]) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            items.remove(at: index)
            return
        }
        for i in items.indices where items[i].submenu != nil {
            let count = items[i].submenu!.count
            remove(id, from: &items[i].submenu!)
            if count > 0, items[i].submenu!.isEmpty, items[i].batch == true {
                items[i].batch = nil
            }
        }
    }

    private static func insert(_ item: MenuItem, at path: ArraySlice<String>, in items: inout [MenuItem],
                               groupTitles: [String]) throws {
        guard let key = path.first else { throw Conflict.invalid }
        let existing = items.firstIndex { SequenceKey.normalize($0.key) == key }
        if path.count == 1 {
            if let existing { throw Conflict.taken(items[existing].title) }
            var copy = item
            copy.key = key
            items.append(copy)
            return
        }
        let index = existing ?? items.count
        if existing == nil {
            let title = groupTitles.indices.contains(path.startIndex) ? groupTitles[path.startIndex] : ""
            items.append(MenuItem(key: key, icon: "folder", title: title.isEmpty ? "Group \(SequenceKey.display(key))" : title,
                                  submenu: []))
        }
        guard items[index].submenu != nil, items[index].batch != true else {
            throw Conflict.blocked(items[index].title)
        }
        try insert(item, at: path.dropFirst(), in: &items[index].submenu!, groupTitles: groupTitles)
    }
}

/// Only the legacy structured actions are translated. Unknown actions stay in the source file.
struct LegacyMenuEntry: Identifiable {
    let id = UUID()
    let title: String
    let action: String?
    let original: [String]
    let parents: [String]
    var keys: [String]
    var included = true

    @MainActor
    static func read(_ items: [PanelItem], prefix: [String] = [], parents: [String] = []) -> [Self] {
        items.flatMap { item -> [Self] in
            // Use the character produced by SwiftKey's keyboard layout for shifted punctuation.
            var key = item.key
            if key.hasPrefix("shift+") {
                let base = String(key.dropFirst("shift+".count))
                if base.count == 1, base.first?.isLetter == true {
                    key = base.uppercased()
                } else if base.count == 1, let code = KeyTranslator.keyCode(forLatin: base),
                          let shifted = KeyTranslator.latin(code, shift: true) {
                    key = shifted
                }
            }
            let keys = prefix + [key]
            let action: String?
            switch item.action {
            case .group(let children):
                return read(children, prefix: keys, parents: parents + [item.label])
            case .app(let target): action = "launch://" + target
            case .url(let target): action = "open://" + target
            case .micro(let target): action = "micro://" + target
            case .open(let panel): action = "panel://" + panel.rawValue
            case .window(let command): action = "window://" + command.rawValue
            case .layout(let name): action = "layout://" + name
            case .unsupported: action = nil
            }
            let fallback = action?.components(separatedBy: "://").last ?? "Unknown action"
            let title = item.label.isEmpty ? fallback : item.label
            return [Self(title: title, action: action, original: keys, parents: parents, keys: keys)]
        }
    }

    struct Review {
        var menu: [MenuItem]
        var issues: [UUID: String] = [:]
        var added = Set<UUID>()
    }

    static func review(_ entries: [Self], in menu: [MenuItem]) -> Review {
        var result = Review(menu: menu)
        for entry in entries {
            guard let action = entry.action else {
                result.issues[entry.id] = "Unsupported action"
                continue
            }
            guard entry.included else { continue }
            if let existing = MenuSequence.rows(result.menu).first(where: {
                $0.item.action == action && $0.item.title == entry.title && $0.item.submenu == nil
            }), entry.original == entry.keys {
                result.issues[entry.id] = "Already in menu at \(existing.display)"
                continue
            }
            let item = MenuItem(id: entry.id, key: "", title: entry.title, action: action)
            do {
                let titles = entry.keys.dropLast() == entry.original.dropLast() ? entry.parents : []
                result.menu = try MenuSequence.placing(item, at: entry.keys, in: result.menu, groupTitles: titles)
                result.added.insert(entry.id)
            } catch {
                result.issues[entry.id] = error.localizedDescription
            }
        }
        return result
    }
}
