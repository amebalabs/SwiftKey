import BobukCore
import Foundation

/// A shortcut of the macOS Shortcuts app, as `shortcuts list --show-identifiers` prints it.
/// Only the name and the identifier are read, never the actions of the shortcut.
public struct AppleShortcut: Equatable, Sendable, Identifiable {
    /// The identifier, a UUID: `shortcuts run` takes it, so a renamed shortcut still runs.
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// Identity is "shortcut:" + the identifier in lower case. "shortcut" also matches, so the
    /// word lists every shortcut.
    public var candidate: LaunchaCandidate {
        var url = URLComponents()
        url.scheme = "shortcuts"
        url.host = "run-shortcut"
        url.queryItems = [URLQueryItem(name: "name", value: name)]
        return LaunchaCandidate(id: "shortcut:" + id.lowercased(), name: name,
                                target: .url(url.string ?? "shortcuts:"), searchNames: ["shortcut"])
    }

    /// One shortcut per line, `Name (UUID)`. A name may itself contain parentheses, so the
    /// identifier is the last parenthesized part. Lines without a UUID and repeated
    /// identifiers are skipped.
    public static func parse(_ output: String) -> [AppleShortcut] {
        var seen: Set<String> = []
        var result: [AppleShortcut] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { continue }
            let id = String(line[open.upperBound..<line.index(before: line.endIndex)])
            guard UUID(uuidString: id) != nil else { continue }
            let name = line[..<open.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, seen.insert(id.lowercased()).inserted else { continue }
            result.append(AppleShortcut(id: id, name: name))
        }
        return result
    }
}
