import BobukCore
import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// One part of a glob between slashes, compiled once. Text is folded: lowercased and precomposed.
enum GlobSegment: Equatable, Sendable {
    /// `**`: any number of folders, none included.
    case anyFolders
    case literal(String)
    /// An fnmatch pattern with `*`, `?`, `[...]` or `\`.
    case pattern([CChar])

    init(_ folded: String) {
        if folded == "**" { self = .anyFolders }
        else if folded.contains(where: { "*?[\\".contains($0) }) { self = .pattern(Array(folded.utf8CString)) }
        else { self = .literal(folded) }
    }

    func matches(_ name: Substring) -> Bool {
        switch self {
        case .anyFolders: true
        case .literal(let text): text == name
        case .pattern(let pattern): String(name).withCString { fnmatch(pattern, $0, 0) == 0 }
        }
    }

    /// `segments` match all of `names`.
    static func match(_ segments: ArraySlice<GlobSegment>, _ names: ArraySlice<Substring>) -> Bool {
        guard let first = segments.first else { return names.isEmpty }
        if first == .anyFolders {
            let rest = segments.dropFirst()
            // A trailing `**` matches what is inside, not the folder itself (`tmp/**` is not `tmp`).
            if rest.isEmpty { return !names.isEmpty }
            var remaining = names
            while true {
                if match(rest, remaining) { return true }
                if remaining.isEmpty { return false }
                remaining = remaining.dropFirst()
            }
        }
        guard let name = names.first, first.matches(name) else { return false }
        return match(segments.dropFirst(), names.dropFirst())
    }
}

/// Upper and lower case never differ, and an accented name matches however it was typed.
func foldPath(_ text: String) -> String {
    let lower = text.lowercased()
    return lower.utf8.allSatisfy { $0 < 0x80 } ? lower : lower.precomposedStringWithCanonicalMapping
}

/// An unclosed `[` makes a glob ambiguous, so the pattern is refused.
func globProblem(_ pattern: String) -> String? {
    var open = false
    var escaped = false
    var start = false
    for character in pattern {
        if escaped { escaped = false; start = false; continue }
        if character == "\\" { escaped = true; continue }
        if open {
            if character == "]" && !start { open = false }
            start = false
        } else if character == "[" {
            open = true
            start = true
        }
    }
    if escaped { return "ends with \\" }
    return open ? "has an unclosed [" : nil
}

/// The files and folders that launcha's file search leaves out, written as a .gitignore file in the
/// home folder (`man gitignore`): a name without a slash (`node_modules`, `*.tmp`) matches at any
/// depth; a pattern with a slash matches from home (`Projects/old` is `~/Projects/old`, `**/old` is
/// any `old`); `build/` matches folders only; `!` re-includes, though never inside an ignored folder;
/// the last matching line wins. Upper and lower case never differ, as with Git on a Mac.
/// Folder verdicts are cached for the life of the object.
public final class LaunchaIgnorePatterns: @unchecked Sendable {
    public struct Problem: Equatable, Sendable {
        public let pattern: String
        public let message: String
        public var description: String { "“\(pattern)” \(message). It is skipped." }
    }

    public let problems: [Problem]
    private let rules: [GitIgnoreRule]
    private let home: String
    private let lock = NSLock()
    private var folders: [String: Bool] = [:]

    public var isEmpty: Bool { rules.isEmpty }

    public init(_ lines: [String] = [], home: String) {
        var rules: [GitIgnoreRule] = []
        var problems: [Problem] = []
        for line in lines {
            if let rule = GitIgnoreRule.rule(line) { rules.append(rule); continue }
            let pattern = line.trimmingCharacters(in: .whitespaces)
            guard !pattern.isEmpty, !pattern.hasPrefix("#") else { continue }
            problems.append(Problem(pattern: pattern, message: globProblem(pattern) ?? "is not a pattern"))
        }
        self.rules = rules
        self.problems = problems
        self.home = home.hasSuffix("/") ? String(home.dropLast()) : home
    }

    /// `path` is absolute and standardized; paths outside home are never ignored. `isFolder` is
    /// asked only when a folders-only line matches the path itself.
    public func ignores(_ path: String, isFolder: () -> Bool = { false }) -> Bool {
        guard !rules.isEmpty, path.hasPrefix(home + "/") else { return false }
        let names = foldPath(String(path.dropFirst(home.count + 1))).split(separator: "/")
        guard !names.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return folderIgnored(names.dropLast()) || evaluate(names[...], isFolder: isFolder)
    }

    private func evaluate(_ names: ArraySlice<Substring>, isFolder: () -> Bool) -> Bool {
        var ignored = false
        for rule in rules where rule.negated == ignored {
            if rule.matches(names, isFolder: isFolder) { ignored = !rule.negated }
        }
        return ignored
    }

    private func folderIgnored(_ names: ArraySlice<Substring>) -> Bool {
        guard !names.isEmpty else { return false }
        let key = names.joined(separator: "/")
        if let cached = folders[key] { return cached }
        let result = folderIgnored(names.dropLast()) || evaluate(names, isFolder: { true })
        folders[key] = result
        return result
    }
}

/// One line of a .gitignore file, as Git reads it. Matching ignores case, as Git does on a Mac
/// (`core.ignorecase`).
public struct GitIgnoreRule: Equatable, Sendable {
    public let negated: Bool
    /// The pattern ended with `/`: it matches folders only.
    public let foldersOnly: Bool
    /// The pattern has a slash before its end: it matches from the folder of its file.
    /// Otherwise it matches a name at any depth.
    public let anchored: Bool
    let segments: [GlobSegment]

    /// The rules of a .gitignore file, in order. Blank lines, comments and broken globs are skipped.
    public static func parse(_ text: String) -> [GitIgnoreRule] {
        text.split(whereSeparator: \.isNewline).compactMap { rule(String($0)) }
    }

    static func rule(_ raw: String) -> GitIgnoreRule? {
        var line = raw
        while line.hasSuffix(" ") && !line.hasSuffix("\\ ") { line.removeLast() }
        guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
        var negated = false
        if line.hasPrefix("!") { negated = true; line.removeFirst() }
        else if line.hasPrefix("\\#") || line.hasPrefix("\\!") { line.removeFirst() }
        var foldersOnly = false
        if line.hasSuffix("/") { foldersOnly = true; line.removeLast() }
        let anchored = line.contains("/")
        if line.hasPrefix("/") { line.removeFirst() }
        guard !line.isEmpty, globProblem(line) == nil else { return nil }
        return GitIgnoreRule(negated: negated, foldersOnly: foldersOnly, anchored: anchored,
                             segments: foldPath(line).split(separator: "/").map { GlobSegment(String($0)) })
    }

    /// `names` lead from the rule file's folder to the path; already folded.
    func matches(_ names: ArraySlice<Substring>, isFolder: () -> Bool) -> Bool {
        let hit: Bool
        if anchored {
            hit = GlobSegment.match(segments[...], names)
        } else {
            hit = names.last.map { segments[0].matches($0) } ?? false
        }
        return hit && (!foldersOnly || isFolder())
    }
}

/// Where Git keeps the global excludes file: `core.excludesFile` from `$XDG_CONFIG_HOME/git/config`
/// (or `~/.config/git/config`), then `~/.gitconfig`, the last one winning; without it
/// `$XDG_CONFIG_HOME/git/ignore` (or `~/.config/git/ignore`). `include` directives are not followed.
public enum GitGlobalExcludes {
    public static func path(home: String, xdgConfigHome: String? = nil, read: (String) -> String?) -> String {
        let xdg = xdgConfigHome.flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.config"
        var found: String?
        for config in [xdg + "/git/config", home + "/.gitconfig"] {
            if let text = read(config), let value = excludesFile(in: text) { found = value }
        }
        guard let found else { return xdg + "/git/ignore" }
        if found == "~" || found.hasPrefix("~/") { return home + found.dropFirst() }
        return found.hasPrefix("/") ? found : home + "/" + found
    }

    /// The last `excludesFile` of the `[core]` section in a Git config file.
    static func excludesFile(in text: String) -> String? {
        var inCore = false
        var value: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                let name = line.dropFirst().prefix { $0 != "]" && $0 != " " && $0 != "\"" }
                inCore = name.lowercased() == "core"
                continue
            }
            guard inCore, let equals = line.firstIndex(of: "=") else { continue }
            guard line[..<equals].trimmingCharacters(in: .whitespaces).lowercased() == "excludesfile" else { continue }
            var text = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("\"") {
                text = String(text.dropFirst().prefix { $0 != "\"" })
            } else if let comment = text.firstIndex(where: { $0 == "#" || $0 == ";" }) {
                text = text[..<comment].trimmingCharacters(in: .whitespaces)
            }
            if !text.isEmpty { value = text }
        }
        return value
    }
}

/// Answers whether Git ignores a path, as `git check-ignore` does: the nearest repository's
/// .gitignore files from its root down, its `.git/info/exclude` and the global excludes file; the
/// last matching rule wins and an ignored folder ignores everything inside it. Files and verdicts
/// are cached for the life of the object, so make a new one when the files may have changed.
public final class GitIgnoreMatcher: @unchecked Sendable {
    public struct FileSystem: Sendable {
        public var exists: @Sendable (String) -> Bool
        public var isFolder: @Sendable (String) -> Bool
        public var read: @Sendable (String) -> String?

        public init(exists: @escaping @Sendable (String) -> Bool, isFolder: @escaping @Sendable (String) -> Bool,
                    read: @escaping @Sendable (String) -> String?) {
            self.exists = exists
            self.isFolder = isFolder
            self.read = read
        }

        public static let live = FileSystem(
            exists: { access($0, F_OK) == 0 },
            isFolder: { path in
                var folder: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
            },
            read: { try? String(contentsOfFile: $0, encoding: .utf8) })
    }

    private let fileSystem: FileSystem
    private let globalRules: [GitIgnoreRule]
    private let lock = NSLock()
    private var roots: [String: String?] = [:]
    private var rules: [String: [GitIgnoreRule]] = [:]
    private var ignoredFolders: [String: Bool] = [:]

    public init(globalExcludesFile: String?, fileSystem: FileSystem = .live) {
        self.fileSystem = fileSystem
        globalRules = globalExcludesFile.flatMap(fileSystem.read).map(GitIgnoreRule.parse) ?? []
    }

    /// `path` is absolute and standardized. Paths outside a repository are never ignored.
    public func ignores(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let parent = Self.parent(of: path)
        guard let root = repositoryRoot(parent) else { return false }
        if path.hasPrefix(root + "/.git/") { return true }
        return folderIgnored(parent, root: root) || evaluate(path, root: root, isFolder: { self.fileSystem.isFolder(path) })
    }

    private static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    private func repositoryRoot(_ folder: String) -> String? {
        if let cached = roots[folder] { return cached }
        let found: String?
        if folder.isEmpty { found = nil }
        else if fileSystem.exists(folder == "/" ? "/.git" : folder + "/.git") { found = folder }
        else if folder == "/" { found = nil }
        else { found = repositoryRoot(Self.parent(of: folder)) }
        roots[folder] = found
        return found
    }

    private func rules(in folder: String, root: String) -> [GitIgnoreRule] {
        if let cached = rules[folder] { return cached }
        var list: [GitIgnoreRule] = []
        if folder == root {
            list += globalRules
            if let text = fileSystem.read(root + "/.git/info/exclude") { list += GitIgnoreRule.parse(text) }
        }
        let file = folder + "/.gitignore"
        if fileSystem.exists(file), let text = fileSystem.read(file) { list += GitIgnoreRule.parse(text) }
        rules[folder] = list
        return list
    }

    private func evaluate(_ path: String, root: String, isFolder: () -> Bool) -> Bool {
        let names = foldPath(String(path.dropFirst(root.count))).split(separator: "/")
        let raw = path.dropFirst(root.count).split(separator: "/")
        var ignored = false
        var folder = root
        var folderKnown: Bool?
        let checkFolder = {
            if let known = folderKnown { return known }
            let value = isFolder()
            folderKnown = value
            return value
        }
        for depth in names.indices {
            for rule in rules(in: folder, root: root) where rule.negated == ignored {
                if rule.matches(names[depth...], isFolder: checkFolder) { ignored = !rule.negated }
            }
            folder += "/" + raw[depth]
        }
        return ignored
    }

    private func folderIgnored(_ folder: String, root: String) -> Bool {
        if folder == root || folder.count < root.count { return false }
        if let cached = ignoredFolders[folder] { return cached }
        let result = folderIgnored(Self.parent(of: folder), root: root) || evaluate(folder, root: root, isFolder: { true })
        ignoredFolders[folder] = result
        return result
    }
}
