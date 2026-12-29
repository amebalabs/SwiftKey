import BobukCore
// Switch Window: the open windows of every app, in the order to switch through them, and their
// search. Pure logic: the SwiftKey target reads the windows with public Accessibility and
// CGWindowListCopyWindowInfo (no titles from it) and hands them here. Window titles stay in memory.
import Foundation

/// One row of the window list: a window of an app, or an app whose windows are all on another
/// Space or in full screen (public Accessibility cannot see those, so the row only goes to the app).
public struct OpenWindow: Identifiable, Equatable, Sendable {
    /// Stable within one collection: the pid and the window's index in its app.
    public let id: String
    public let pid: Int32
    public let bundleID: String?
    public let appName: String
    /// The window title as Accessibility reports it; empty for an untitled window and for an
    /// "on another Space" row.
    public let title: String
    /// The index of the window in its app's Accessibility list (front window first); -1 for an
    /// "on another Space" row.
    public let index: Int
    public let isMinimized: Bool
    public let isOnOtherSpace: Bool

    public init(pid: Int32, bundleID: String?, appName: String, title: String, index: Int,
                isMinimized: Bool = false, isOnOtherSpace: Bool = false) {
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.index = index
        self.isMinimized = isMinimized
        self.isOnOtherSpace = isOnOtherSpace
        id = isOnOtherSpace ? "\(pid):space" : "\(pid):\(index)"
    }

    /// An "on another Space" row for an app.
    public static func otherSpace(pid: Int32, bundleID: String?, appName: String) -> OpenWindow {
        OpenWindow(pid: pid, bundleID: bundleID, appName: appName, title: "", index: -1, isOnOtherSpace: true)
    }

    /// What the row shows: the title, the app name for an untitled window, or
    /// "<App> — on another Space".
    public var displayTitle: String {
        if isOnOtherSpace { return "\(appName) — on another Space" }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? appName : trimmed
    }
}

/// The windows of one app as Accessibility listed them.
public struct WindowSwitchApp: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        public var title: String
        public var isMinimized: Bool

        public init(title: String, isMinimized: Bool = false) {
            self.title = title
            self.isMinimized = isMinimized
        }
    }

    public var pid: Int32
    public var bundleID: String?
    public var name: String
    /// Standard windows and dialogs in Accessibility order, front window first. Empty when the
    /// app has none here or did not answer in time.
    public var windows: [Window]
    /// The app answered Accessibility. A hung app gets no rows, not even "on another Space".
    public var answered: Bool

    public init(pid: Int32, bundleID: String?, name: String, windows: [Window], answered: Bool = true) {
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.windows = windows
        self.answered = answered
    }
}

/// What CGWindowListCopyWindowInfo tells about apps: owners only, never titles.
public struct WindowSwitchScreen: Equatable, Sendable {
    /// Owners of the normal (layer 0) windows on screen, front to back; repeats allowed.
    public var frontToBack: [Int32]
    /// Owners of normal windows anywhere (`.optionAll`): on screen, on another Space, in full screen.
    public var withWindows: Set<Int32>

    public init(frontToBack: [Int32] = [], withWindows: Set<Int32> = []) {
        self.frontToBack = frontToBack
        self.withWindows = withWindows
    }
}

public enum WindowSwitch {
    /// The window list, in switching order:
    /// 1. windows of apps with a window on screen, apps front to back; inside an app, front window first;
    /// 2. windows of apps with no window on screen (hidden apps), in the order of `apps`;
    /// 3. minimized windows, apps in the same order;
    /// 4. one "on another Space" row per app that has normal windows somewhere but none
    ///    Accessibility can see here (they are on another Space or in full screen).
    public static func list(apps: [WindowSwitchApp], screen: WindowSwitchScreen) -> [OpenWindow] {
        var seen = Set<Int32>()
        let front = screen.frontToBack.filter { seen.insert($0).inserted }
        let rank = Dictionary(uniqueKeysWithValues: front.enumerated().map { ($1, $0) })
        // Apps with a window on screen front to back, then the rest in the given order.
        let ordered = apps.enumerated().sorted { lhs, rhs in
            switch (rank[lhs.element.pid], rank[rhs.element.pid]) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)

        func rows(of app: WindowSwitchApp, minimized: Bool) -> [OpenWindow] {
            app.windows.enumerated().compactMap { index, window in
                guard window.isMinimized == minimized else { return nil }
                return OpenWindow(pid: app.pid, bundleID: app.bundleID, appName: app.name, title: window.title,
                                  index: index, isMinimized: window.isMinimized)
            }
        }

        var list: [OpenWindow] = []
        for app in ordered where rank[app.pid] != nil { list += rows(of: app, minimized: false) }
        for app in ordered where rank[app.pid] == nil { list += rows(of: app, minimized: false) }
        for app in ordered { list += rows(of: app, minimized: true) }
        for app in ordered where app.answered && app.windows.isEmpty && rank[app.pid] == nil
            && screen.withWindows.contains(app.pid) {
            list.append(.otherSpace(pid: app.pid, bundleID: app.bundleID, appName: app.name))
        }
        return list
    }

    /// The rows matching `query`, best first. Each window matches on its title and on its app name
    /// (launcha's fuzzy match: typos and the wrong keyboard layout work); the better match counts.
    /// On an equal kind of match a title match beats an app-name match, then list order holds
    /// (for scattered and typo matches the better alignment first). An untitled window matches by
    /// its app name. An empty query keeps the whole list in order.
    public static func filter(_ windows: [OpenWindow], query: String) -> [OpenWindow] {
        ranked(windows, query: query).map(\.window)
    }

    /// `filter` with the kind of match, for callers that mix windows with other results.
    public static func ranked(_ windows: [OpenWindow], query: String) -> [(window: OpenWindow, match: FuzzyMatch?)] {
        let prepared = FuzzyQuery(query)
        guard !prepared.isEmpty else { return windows.map { ($0, nil) } }
        struct Found {
            var offset: Int
            var window: OpenWindow
            var match: FuzzyMatch
            var isTitle: Bool
        }
        func find(fallback: Bool) -> [Found] {
            windows.enumerated().compactMap { offset, window in
                // An untitled window shows its app name, but matches as the app.
                let text = window.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = window.isOnOtherSpace || text.isEmpty ? nil : prepared.match(text, fallback: fallback)
                let app = prepared.match(window.appName, fallback: fallback)
                switch (title, app) {
                case let (title?, app?):
                    // The title wins unless the app name is a better kind of match.
                    return app.kind < title.kind ? Found(offset: offset, window: window, match: app, isTitle: false)
                        : Found(offset: offset, window: window, match: title, isTitle: true)
                case let (title?, nil): return Found(offset: offset, window: window, match: title, isTitle: true)
                case let (nil, app?): return Found(offset: offset, window: window, match: app, isTitle: false)
                case (nil, nil): return nil
                }
            }
        }
        var found = find(fallback: false)
        if found.isEmpty, prepared.hasFallback { found = find(fallback: true) }
        return found.sorted { lhs, rhs in
            if lhs.match.kind != rhs.match.kind { return lhs.match.kind < rhs.match.kind }
            if lhs.isTitle != rhs.isTitle { return lhs.isTitle }
            // The query appears as typed in both: the more recent window wins, not alignment noise.
            // Scattered and typo matches still rank by how well the letters line up.
            if !lhs.match.kind.isContiguous, lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
            return lhs.offset < rhs.offset
        }.map { ($0.window, $0.match) }
    }

    /// The row selected when the list shows: the second row (the previous window) on an empty
    /// query, the first while typing; nil for an empty list.
    public static func initialSelection(query: String, count: Int) -> Int? {
        guard count > 0 else { return nil }
        let empty = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return empty && count > 1 ? 1 : 0
    }

    /// Windows launcha shows for a query, at most this many.
    public static let launchaLimit = 5

    /// The best windows for launcha: none for an empty query.
    public static func launchaMatches(_ windows: [OpenWindow], query: String) -> [OpenWindow] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return Array(filter(windows, query: query).prefix(launchaLimit))
    }
}
