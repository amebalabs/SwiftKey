import BobukCore
import Foundation

// MARK: - Candidates

/// One thing launcha can open: an app, a URL or a micro-app.
public struct LaunchaCandidate: Hashable, Sendable, Identifiable {
    public enum Target: Hashable, Sendable {
        /// Bundle identifier, e.g. "com.apple.Safari".
        case app(String)
        /// Absolute URL string.
        case url(String)
        /// Micro-app id: what a `micro` binding to it would hold.
        case micro(String)
        case menu([String])
    }

    /// Stable identity. Launch history is stored under this value, so it must not change
    /// between runs for the same app or URL.
    public var id: String
    /// Name shown in the list and used for matching.
    public var name: String
    public var target: Target
    /// Alternative names used for matching, without changing the displayed name or history id.
    public var searchNames: [String]

    public init(id: String, name: String, target: Target, searchNames: [String] = []) {
        self.id = id
        self.name = name
        self.target = target
        self.searchNames = searchNames
    }

    /// App candidate. Identity is "app:" + the bundle identifier in lower case
    /// (bundle identifiers are case-insensitive).
    public static func app(bundleID: String, name: String) -> LaunchaCandidate {
        LaunchaCandidate(id: "app:" + bundleID.lowercased(), name: name, target: .app(bundleID))
    }

    /// URL candidate. Identity is "url:" + the URL string as given.
    public static func url(_ url: String, name: String) -> LaunchaCandidate {
        LaunchaCandidate(id: "url:" + url, name: name, target: .url(url))
    }

    /// Micro-app candidate. Identity is "micro:" + the micro-app id.
    public static func micro(id: String, name: String) -> LaunchaCandidate {
        LaunchaCandidate(id: "micro:" + id, name: name, target: .micro(id))
    }

    /// Menu item candidate. Identity is "menu:" + the key path joined by spaces. Keys never
    /// contain a space (Space is the named key "space"), so the identity is unambiguous and stays
    /// the same across reloads while the item keeps its keys.
    public static func menu(path: [String], name: String) -> LaunchaCandidate {
        LaunchaCandidate(id: "menu:" + path.joined(separator: " "), name: name, target: .menu(path))
    }

}

// MARK: - Micro-app candidates

/// What a launcha start of a micro-app candidate hands to the micro-app flow.
public enum LaunchaMicroStart: Hashable, Sendable {
    /// A working micro-app: the same start as a binding to this id.
    case id(String)
    /// A broken file: show this file's own errors (or start it, if it works by now).
    case file(String)
}

/// A micro-app as launcha lists it: the searchable candidate and what the row shows.
public struct LaunchaMicroCandidate: Equatable, Sendable, Identifiable {
    public var candidate: LaunchaCandidate
    public var start: LaunchaMicroStart
    /// The file name in the micro-apps folder, such as `dns-lookup.yaml`.
    public var file: String
    /// The `description` of a working micro-app; empty for a broken file.
    public var description: String
    /// Why a broken file does not work, in one line; `nil` for a working micro-app.
    public var problem: String?
    /// `nil` shows the default icon.
    public var icon: MicroIcon?

    public init(candidate: LaunchaCandidate, start: LaunchaMicroStart, file: String, description: String, problem: String?,
                icon: MicroIcon? = nil) {
        self.icon = icon
        self.candidate = candidate
        self.start = start
        self.file = file
        self.description = description
        self.problem = problem
    }

    public var id: String { candidate.id }
    public var isWorking: Bool { problem == nil }
}

extension LaunchaCandidate {
    /// Candidate of a broken micro-app file. Identity is "micro-file:" + the file name, so it
    /// never collides with a working micro-app or another broken file that claims the same id.
    public static func brokenMicroFile(_ file: String, name: String) -> LaunchaCandidate {
        LaunchaCandidate(id: "micro-file:" + file, name: name, target: .micro(file))
    }
}

extension MicroAppCatalog {
    /// The micro-apps launcha lists, in file-name order: every file of the folder except those
    /// with `hidden: true`. A working micro-app starts by its id; a broken file is listed as not
    /// working and starts by its file name, so its own errors are shown, also when its `id`
    /// collides with another file. A broken file counts as hidden when its `hidden` key could be read.
    /// Bindings do not matter for the list. The name is the label of the first `micro` binding
    /// (depth-first) with a label that finds this file, else the `name` key (also of a broken
    /// file, when it could be read), else the id.
    public func launchaCandidates(bindings items: [Item]) -> [LaunchaMicroCandidate] {
        var labels: [String: String] = [:]
        for binding in BindingTree.flatten(items) {
            if case .micro(let id) = binding.item.action, !binding.item.label.isEmpty, labels[id] == nil {
                labels[id] = binding.item.label
            }
        }
        /// The label of a binding whose id finds `entry`.
        func label(for entry: MicroAppEntry) -> String? {
            let ids = [entry.bindingID, entry.explicitID, entry.fileID].compactMap { $0 }
            for id in ids {
                guard let label = labels[id] else { continue }
                switch resolve(id) {
                case .working(_, let found), .broken(let found): if found.file == entry.file { return label }
                case .missing: continue
                }
            }
            return nil
        }
        return entries.compactMap { entry in
            guard !entry.isHidden else { return nil }
            let id = entry.bindingID
            if let app = entry.app {
                let name = label(for: entry) ?? app.shownName
                return LaunchaMicroCandidate(candidate: .micro(id: app.id, name: name), start: .id(app.id),
                                             file: entry.file, description: app.description, problem: nil, icon: icon(app.id))
            }
            let name = label(for: entry) ?? entry.brokenName ?? id
            let problem = entry.issues.first.map { "line \($0.line): \($0.message)" } ?? "the file has errors"
            return LaunchaMicroCandidate(candidate: .brokenMicroFile(entry.file, name: name), start: .file(entry.file),
                                         file: entry.file, description: "", problem: problem)
        }
    }
}

// MARK: - Name matching

/// How a query matches a name. Smaller is better. BobukKit's `FuzzyMatchKind`:
/// exact, prefix, wordStart, initials, substring, then scattered letters and typos.
public typealias MatchQuality = FuzzyMatchKind

public enum NameMatcher {
    /// Best match of `query` against `name`, or nil. Also tries `query` as if it was typed
    /// with the wrong keyboard layout (Russian or Ukrainian ↔ US), see `KeyboardLayoutSwap`.
    /// An empty query (or one without letters or digits) returns nil.
    public static func match(_ query: String, name: String) -> MatchQuality? {
        FuzzyMatcher.match(query, in: name)?.kind
    }

    /// Lower case without diacritics: "Café" → "cafe", "Ёлка" → "елка".
    public static func fold(_ text: String) -> String { FuzzyMatcher.fold(text) }

    /// Folded words of a query: split at every character that is not a letter or a digit.
    static func words(in query: String) -> [String] { FuzzyMatcher.words(in: query) }
}

// MARK: - Launch history

/// What happened when launcha tried to open a candidate.
public enum LaunchOutcome: Equatable, Sendable {
    /// SwiftKey opened the app or URL.
    case opened
    /// The app was already running and SwiftKey activated it.
    case activated
    /// Opening failed. Not counted.
    case failed
    /// The candidate was shown in Finder. Not counted.
    case revealed

    /// True for outcomes that count as a launch.
    public var counts: Bool { self == .opened || self == .activated }
}

/// Successful SwiftKey launches per candidate id: event times inside the rolling window, and the
/// last launch time (kept after its events leave the window). Time is always passed in.
public struct LaunchHistory: Equatable, Sendable, Codable {
    /// Events count when they are not older than this: 7 days.
    public static let window: TimeInterval = 7 * 24 * 60 * 60
    /// At most this many events per id. The oldest go first.
    public static let maxEventsPerEntry = 500
    /// At most this many ids. The ids with the oldest last launch go first.
    public static let maxEntries = 1000

    public struct Entry: Equatable, Sendable, Codable {
        /// Launch times inside the window, oldest first.
        public var events: [Date]
        /// Time of the latest successful launch.
        public var lastLaunch: Date

        public init(events: [Date], lastLaunch: Date) {
            self.events = events
            self.lastLaunch = lastLaunch
        }
    }

    public private(set) var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    /// Records the outcome for `id` at `time`. Only `.opened` and `.activated` change the
    /// history. Returns true when the history changed. Also prunes events older than the window.
    @discardableResult
    public mutating func record(_ outcome: LaunchOutcome, id: String, at time: Date) -> Bool {
        guard outcome.counts else { return false }
        var entry = entries[id] ?? Entry(events: [], lastLaunch: time)
        let index = entry.events.firstIndex { $0 > time } ?? entry.events.endIndex
        entry.events.insert(time, at: index)
        entry.lastLaunch = max(entry.lastLaunch, time)
        if entry.events.count > LaunchHistory.maxEventsPerEntry {
            entry.events.removeFirst(entry.events.count - LaunchHistory.maxEventsPerEntry)
        }
        entries[id] = entry
        prune(now: time)
        return true
    }

    /// Records that the app `id` was in use at `time` (brought to the front outside launcha): at
    /// most one event per `session`, so switching back and forth counts once. Returns true when
    /// the history changed.
    @discardableResult
    public mutating func recordUse(id: String, at time: Date, session: TimeInterval = 30 * 60) -> Bool {
        if let last = entries[id]?.events.last, time >= last, time.timeIntervalSince(last) < session { return false }
        return record(.activated, id: id, at: time)
    }

    /// Launches of `id` with time ≥ `now` − 7 days. The boundary is inclusive.
    public func recentCount(id: String, now: Date) -> Int {
        guard let events = entries[id]?.events else { return 0 }
        let cutoff = now.addingTimeInterval(-LaunchHistory.window)
        return events.reduce(0) { $1 >= cutoff ? $0 + 1 : $0 }
    }

    public func lastLaunch(id: String) -> Date? {
        entries[id]?.lastLaunch
    }

    /// Drops events older than the window (keeping `lastLaunch`) and the oldest entries
    /// above `maxEntries`.
    public mutating func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-LaunchHistory.window)
        for id in entries.keys {
            entries[id]?.events.removeAll { $0 < cutoff }
        }
        guard entries.count > LaunchHistory.maxEntries else { return }
        let ordered = entries.sorted { lhs, rhs in
            lhs.value.lastLaunch != rhs.value.lastLaunch ? lhs.value.lastLaunch < rhs.value.lastLaunch : lhs.key < rhs.key
        }
        for (id, _) in ordered.prefix(entries.count - LaunchHistory.maxEntries) {
            entries[id] = nil
        }
    }

    /// Removes the history of one id.
    public mutating func forget(id: String) {
        entries[id] = nil
    }

    // Codable: {"entries": {"<id>": {"events": [...], "lastLaunch": ...}}}.
    // `encoded()`/`decode(_:)` write dates as seconds since 1970.

    /// JSON with sorted keys and dates as seconds since 1970, ending with "\n".
    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        var data = (try? encoder.encode(self)) ?? Data("{\"entries\":{}}".utf8)
        data.append(contentsOf: Array("\n".utf8))
        return data
    }

    /// Reads data written by `encoded()`. Throws a DecodingError for anything else.
    public static func decode(_ data: Data) throws -> LaunchHistory {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(LaunchHistory.self, from: data)
    }
}

// MARK: - Search

public struct LaunchaMatch: Equatable, Sendable {
    public var candidate: LaunchaCandidate
    /// nil for an empty query: every candidate is listed.
    public var quality: MatchQuality?
    /// Successful launches in the last 7 days.
    public var recentCount: Int
    public var lastLaunch: Date?
    /// Fuzzy alignment score of the best name; compare only within one query.
    public var score: Int
    /// The app is running (`LaunchaRanking.running`).
    public var isRunning = false

    public init(candidate: LaunchaCandidate, quality: MatchQuality?, recentCount: Int, lastLaunch: Date?, score: Int = 0) {
        self.candidate = candidate
        self.quality = quality
        self.recentCount = recentCount
        self.lastLaunch = lastLaunch
        self.score = score
    }

    /// 0: the query appears as typed (exact … substring); 1: scattered letters; 2: typos.
    /// An empty query is tier 0.
    var tier: Int {
        switch quality {
        case nil: return 0
        case let quality? where quality.isContiguous: return 0
        case .scattered?: return 1
        default: return 2
        }
    }
}

/// What ranks launcha results besides the name.
public struct LaunchaRanking: Sendable {
    /// Launches through launcha and selecta.
    public var history: LaunchHistory
    /// Apps brought to the front outside launcha (`LaunchaSettings.appSwitching`); empty when off.
    /// Counts and last use add to `history`.
    public var usage: LaunchHistory
    /// Candidate ids of running apps.
    public var running: Set<String>
    public var runningOrder: RunningAppsOrder

    public init(history: LaunchHistory, usage: LaunchHistory = LaunchHistory(), running: Set<String> = [],
                runningOrder: RunningAppsOrder = .any) {
        self.history = history
        self.usage = usage
        self.running = running
        self.runningOrder = runningOrder
    }

    func recentCount(id: String, now: Date) -> Int {
        history.recentCount(id: id, now: now) + usage.recentCount(id: id, now: now)
    }

    func lastUse(id: String) -> Date? {
        [history.lastLaunch(id: id), usage.lastLaunch(id: id)].compactMap { $0 }.max()
    }
}

public enum LaunchaSearch {
    /// Candidates that match `query`, ranked. A query without letters or digits lists every
    /// candidate. Duplicate ids keep the first candidate. Order:
    /// 1. the query as typed (exact … substring), then scattered letters, then typos;
    /// 2. running apps first or last (`LaunchaRanking.runningOrder`, default no preference);
    /// 3. more successful launches in the last 7 days (at `now`), plus app use outside launcha;
    /// 4. later last launch or use (never launched is last);
    /// 5. better `MatchQuality`;
    /// 6. among scattered letters and typos: the higher alignment score;
    /// 7. the shorter name ("Safari" before "1Password for Safari" for "sfr");
    /// 8. name (localized, case-insensitive), then id.
    /// So a used app never beats an app whose name contains the query only because the user
    /// typed loosely. When nothing matches, a 3-letter query is tried again with one typo
    /// ("1pv" → 1Password); otherwise such typos would add noise to every short query.
    public static func results(for query: String, in candidates: [LaunchaCandidate],
                               history: LaunchHistory, now: Date) -> [LaunchaMatch] {
        results(for: query, in: candidates, ranking: LaunchaRanking(history: history), now: now)
    }

    public static func results(for query: String, in candidates: [LaunchaCandidate],
                               ranking: LaunchaRanking, now: Date) -> [LaunchaMatch] {
        rankedMatches(for: query, in: candidates, ranking: ranking, now: now, candidate: { $0 }).map(\.match)
    }

    /// Rank the original targets, retaining the first one's identity and payload when ids coincide.
    public static func ranked<Entry>(for query: String, in entries: [Entry], history: LaunchHistory,
                                     now: Date, candidate: (Entry) -> LaunchaCandidate) -> [Entry] {
        ranked(for: query, in: entries, ranking: LaunchaRanking(history: history), now: now, candidate: candidate)
    }

    public static func ranked<Entry>(for query: String, in entries: [Entry], ranking: LaunchaRanking,
                                     now: Date, candidate: (Entry) -> LaunchaCandidate) -> [Entry] {
        rankedMatches(for: query, in: entries, ranking: ranking, now: now, candidate: candidate).map(\.entry)
    }

    private static func rankedMatches<Entry>(for query: String, in entries: [Entry], ranking: LaunchaRanking,
                                             now: Date, candidate: (Entry) -> LaunchaCandidate)
        -> [(entry: Entry, match: LaunchaMatch)] {
        let prepared = FuzzyQuery(query)
        var matches = collect(prepared, fallback: false, in: entries, ranking: ranking, now: now, candidate: candidate)
        if matches.isEmpty, prepared.hasFallback {
            matches = collect(prepared, fallback: true, in: entries, ranking: ranking, now: now, candidate: candidate)
        }
        let order = ranking.runningOrder
        return matches.sorted { ranksBefore($0.match, $1.match, running: order) }
    }

    private static func collect<Entry>(_ prepared: FuzzyQuery, fallback: Bool, in entries: [Entry], ranking: LaunchaRanking,
                                       now: Date, candidate: (Entry) -> LaunchaCandidate)
        -> [(entry: Entry, match: LaunchaMatch)] {
        let listAll = prepared.isEmpty
        var seen: Set<String> = []
        var matches: [(entry: Entry, match: LaunchaMatch)] = []
        for entry in entries {
            let candidate = candidate(entry)
            guard seen.insert(candidate.id).inserted else { continue }
            let best = listAll ? nil
                : prepared.bestMatch(in: [candidate.name] + candidate.searchNames, fallback: fallback)?.match
            guard listAll || best != nil else { continue }
            var match = LaunchaMatch(candidate: candidate, quality: best?.kind,
                                     recentCount: ranking.recentCount(id: candidate.id, now: now),
                                     lastLaunch: ranking.lastUse(id: candidate.id), score: best?.score ?? 0)
            match.isRunning = ranking.running.contains(candidate.id)
            matches.append((entry, match))
        }
        return matches
    }

    static func ranksBefore(_ lhs: LaunchaMatch, _ rhs: LaunchaMatch, running: RunningAppsOrder = .any) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
        if running != .any, lhs.isRunning != rhs.isRunning { return lhs.isRunning == (running == .higher) }
        if lhs.recentCount != rhs.recentCount { return lhs.recentCount > rhs.recentCount }
        if lhs.lastLaunch != rhs.lastLaunch {
            guard let left = lhs.lastLaunch else { return false }
            guard let right = rhs.lastLaunch else { return true }
            return left > right
        }
        if lhs.quality != rhs.quality {
            return (lhs.quality?.rawValue ?? Int.max) < (rhs.quality?.rawValue ?? Int.max)
        }
        if lhs.tier > 0, lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.quality != nil, lhs.candidate.name.count != rhs.candidate.name.count {
            return lhs.candidate.name.count < rhs.candidate.name.count
        }
        let order = lhs.candidate.name.localizedCaseInsensitiveCompare(rhs.candidate.name)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.candidate.id < rhs.candidate.id
    }
}

// MARK: - Leader double tap

/// What a leader key press means.
public enum LeaderPress: Equatable, Sendable {
    /// A repeat while the key is held, or the leader is not released yet. Ignore it.
    case ignored
    /// An ordinary leader press: pass `.leader` to `LeaderMachine` at once.
    case single
    /// The second press of a double tap: close the leader menu and open launcha.
    case double
}

/// Recognizes a double tap of the leader. It never delays anything: the first press is a
/// `.single` at once (the menu opens), and the second press decides.
///
/// A press is `.double` when all are true:
/// - double tap is enabled;
/// - the previous counted press opened the menu (the menu was closed before it);
/// - the leader was released between the two presses;
/// - the menu is still open at the top level, with no sequence input in between;
/// - the second press comes at most `window` seconds after the first.
/// A press while the leader is still held (no release since the last press) is `.ignored`,
/// so key repeats never count twice. The caller must report releases.
///
/// If a release is lost (for example the hotkey was unregistered while the key was down),
/// a press more than `staleHold` seconds after the previous press counts as a new press.
/// Key repeats come much faster than that, so a held key stays ignored.
public struct LeaderDoubleTap: Sendable {
    /// Seconds without any press after which a missing release is assumed.
    public static let staleHold: TimeInterval = 2

    public var isEnabled: Bool
    public var window: TimeInterval
    private var heldKeys: Set<LauncherHotkey> = []
    public var isHeld: Bool { !heldKeys.isEmpty }
    private var firstPressAt: TimeInterval?
    /// The time of the last press, any monotonic clock; nil before the first one.
    public private(set) var lastPressAt: TimeInterval?

    public init(isEnabled: Bool = true, window: TimeInterval = 0.3) {
        self.isEnabled = isEnabled
        self.window = window
    }

    public init(_ settings: LaunchaSettings) {
        self.init(isEnabled: settings.doubleTap, window: settings.doubleTapWindow)
    }

    /// A leader key-down at `time` (seconds, any monotonic clock).
    /// `menuOpenAtRoot`: the leader menu is open with an empty path, before this press.
    /// `menuOpen`: the leader menu is open at all, before this press.
    public mutating func press(at time: TimeInterval, menuOpen: Bool, menuOpenAtRoot: Bool, source: LauncherHotkey = .leader) -> LeaderPress {
        defer { lastPressAt = time }
        if isHeld, let last = lastPressAt, time - last > LeaderDoubleTap.staleHold || time < last {
            heldKeys.removeAll()
        }
        let wasHeld = isHeld
        heldKeys.insert(source)
        guard !wasHeld else { return .ignored }
        if isEnabled, menuOpen, menuOpenAtRoot, let first = firstPressAt, time >= first, time - first <= window {
            firstPressAt = nil
            return .double
        }
        firstPressAt = isEnabled && !menuOpen ? time : nil
        return .single
    }

    /// The leader key was released.
    public mutating func release(_ source: LauncherHotkey = .leader) {
        heldKeys.remove(source)
    }

    /// Any key, ⌫ or selection in the menu. The next leader press is not a double tap.
    public mutating func sequenceInput() {
        firstPressAt = nil
    }

    /// The menu closed for another reason. Keeps `isHeld`: the key state is physical.
    public mutating func reset() {
        firstPressAt = nil
    }

    /// After sleep, a lock or a change of screens: forget held keys and a pending double tap.
    /// Their releases may never have arrived, so the next press counts as a new `.single`.
    public mutating func forgetKeys() {
        heldKeys.removeAll()
        firstPressAt = nil
    }
}

// MARK: - Menu candidates

/// An item of the menu as launcha lists it.
public struct LaunchaMenuCandidate: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// An action: choosing it runs it like its key in the menu.
        case action
        /// A group: choosing it opens the menu there.
        case group
        /// A group with `batch`: choosing it runs its actions.
        case batch
        /// A `dynamic://` item: choosing it loads its menu and opens it. Its items are not listed.
        case dynamic
    }

    public var candidate: LaunchaCandidate
    /// Keys from the top level to the item.
    public var path: [String]
    /// Titles of the groups above the item, from the top level.
    public var breadcrumb: [String]
    /// The app's identifier of the item, from `Item.id`.
    public var itemID: String?
    public var kind: Kind

    public init(candidate: LaunchaCandidate, path: [String], breadcrumb: [String], itemID: String?, kind: Kind) {
        self.candidate = candidate
        self.path = path
        self.breadcrumb = breadcrumb
        self.itemID = itemID
        self.kind = kind
    }

    public var id: String { candidate.id }

    /// Every item of `items` that launcha lists, depth-first: actions, groups (and their items),
    /// batch groups and dynamic items. A hidden item and everything under it is left out. The
    /// name is the label, or the keys of the path when the label is empty. A second item with the
    /// same keys (a config error) is left out.
    public static func from(_ items: [Item]) -> [LaunchaMenuCandidate] {
        var result: [LaunchaMenuCandidate] = []
        var seen: Set<String> = []
        func visit(_ items: [Item], path: [String], breadcrumb: [String]) {
            for item in items where !item.flags.hidden {
                let itemPath = path + [item.key]
                let name = item.label.isEmpty ? itemPath.map(SequenceKey.display).joined(separator: " ") : item.label
                let kind: Kind
                switch item.action {
                case .group: kind = item.flags.batch ? .batch : .group
                case .dynamic: kind = .dynamic
                case .app, .url, .micro, .shell, .shortcut: kind = .action
                }
                let candidate = LaunchaCandidate.menu(path: itemPath, name: name)
                if seen.insert(candidate.id).inserted {
                    result.append(LaunchaMenuCandidate(candidate: candidate, path: itemPath, breadcrumb: breadcrumb,
                                                       itemID: item.id, kind: kind))
                }
                if case .group(let children) = item.action {
                    visit(children, path: itemPath, breadcrumb: breadcrumb + [name])
                }
            }
        }
        visit(items, path: [], breadcrumb: [])
        return result
    }
}

// MARK: - Micro-app candidates

extension LeaderDoubleTap {
    public mutating func press(at time: TimeInterval, machine: LeaderMachine, source: LauncherHotkey = .leader) -> LeaderPress {
        press(at: time, menuOpen: machine.isOpen, menuOpenAtRoot: machine.isOpen && machine.path.isEmpty, source: source)
    }
}
