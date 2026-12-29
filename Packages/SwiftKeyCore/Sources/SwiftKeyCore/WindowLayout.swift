import BobukCore
import Foundation

// Saved window layouts (#112): named sets of window frames that SwiftKey captures from the open
// windows and puts back on a leader binding or a hotkey. Everything here is pure: the service in
// the app reads and moves the windows.

/// The display a saved window was on, as macOS named it then.
/// JSON: {"uuid": String, "name": String, "width": points, "height": points}.
public struct LayoutDisplay: Equatable, Codable, Sendable {
    /// `CGDisplayCreateUUIDFromDisplayID`: stable for one physical display across launches.
    public var uuid: String
    public var name: String
    /// The size of the whole display in points.
    public var width: Double
    public var height: Double

    public init(uuid: String, name: String, width: Double, height: Double) {
        self.uuid = uuid
        self.name = name
        self.width = width
        self.height = height
    }
}

/// A frame as fractions of a display's visible area (the screen without the menu bar and the
/// Dock), with `y` measured from the top. Values outside 0…1 are kept: the window was partly off
/// the display. JSON: {"x", "y", "width", "height"}.
public struct LayoutFrame: Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// One window of a layout.
/// JSON: {"app": bundle ID, "title": String, "index": Int, "display": LayoutDisplay, "frame": LayoutFrame}.
public struct LayoutWindow: Equatable, Codable, Sendable {
    /// The bundle identifier of the app.
    public var app: String
    /// The title when the layout was saved; may be empty.
    public var title: String
    /// The position among the app's standard windows in its Accessibility list.
    public var index: Int
    public var display: LayoutDisplay
    public var frame: LayoutFrame

    public init(app: String, title: String, index: Int, display: LayoutDisplay, frame: LayoutFrame) {
        self.app = app
        self.title = title
        self.index = index
        self.display = display
        self.frame = frame
    }
}

/// A named layout. JSON: {"name": String, "hotkey": Hotkey string (optional), "windows": [LayoutWindow]}.
public struct WindowLayout: Equatable, Codable, Sendable, Identifiable {
    public var name: String
    /// A direct global hotkey that restores the layout.
    public var hotkey: Hotkey?
    public var windows: [LayoutWindow]
    /// Old layout:// targets may still exist in YAML, drafts or dynamic menus.
    public fileprivate(set) var previousNames: [String] = []

    public init(name: String, hotkey: Hotkey? = nil, windows: [LayoutWindow]) {
        self.name = name
        self.hotkey = hotkey
        self.windows = windows
    }

    public var id: String { Self.key(name) }

    /// Names compare without regard to case or surrounding spaces.
    public static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The bundle IDs of the layout, in the order they first appear.
    public var apps: [String] {
        var seen: Set<String> = []
        return windows.map(\.app).filter { seen.insert($0).inserted }
    }

    private enum CodingKeys: String, CodingKey { case name, hotkey, windows, previousNames }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
        previousNames = try container.decodeIfPresent([String].self, forKey: .previousNames) ?? []
        windows = try container.decodeIfPresent([LayoutWindow].self, forKey: .windows) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(hotkey, forKey: .hotkey)
        try container.encode(windows, forKey: .windows)
        if !previousNames.isEmpty { try container.encode(previousNames, forKey: .previousNames) }
    }
}

extension WindowManagementSettings {
    /// The layouts that work: a non-empty name, the first of each name (without regard to case).
    /// A duplicate or nameless layout stays in the file and gets a LauncherConfigIssue.
    public var activeLayouts: [WindowLayout] {
        var seen: Set<String> = []
        return layouts.filter { layout in
            let key = WindowLayout.key(layout.name)
            return !key.isEmpty && seen.insert(key).inserted
        }
    }

    /// The active layout with this name, without regard to case.
    public func layout(named name: String) -> WindowLayout? {
        let key = WindowLayout.key(name)
        guard !key.isEmpty else { return nil }
        let active = activeLayouts
        // Explicit names in a hand-edited configuration always win.
        return active.first { $0.id == key }
            ?? active.first { $0.previousNames.contains { WindowLayout.key($0) == key } }
    }
}

// MARK: Geometry

/// A display as the app sees it now. Rects use AppKit's desktop coordinates (y grows upward).
public struct LayoutScreen: Equatable, Sendable {
    public var uuid: String
    public var name: String
    public var frame: WindowRect
    public var visibleFrame: WindowRect
    /// The main display: the one with the menu bar (`CGMainDisplayID`).
    public var isMain: Bool

    public init(uuid: String, name: String, frame: WindowRect, visibleFrame: WindowRect, isMain: Bool) {
        self.uuid = uuid
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.isMain = isMain
    }

    public var display: LayoutDisplay {
        LayoutDisplay(uuid: uuid, name: name, width: frame.width, height: frame.height)
    }
}

public enum WindowDisplays {
    /// The display a window is on: the one it overlaps most. With no overlap at all, the first.
    /// Window commands and layouts share this rule.
    public static func indexOfLargestOverlap(_ window: WindowRect, among displays: [WindowRect]) -> Int? {
        displays.indices.max { overlap(window, displays[$0]) < overlap(window, displays[$1]) }
    }

    /// The area two rects share, 0 when they do not touch.
    public static func overlap(_ lhs: WindowRect, _ rhs: WindowRect) -> Double {
        let width = min(lhs.maxX, rhs.maxX) - max(lhs.minX, rhs.minX)
        let height = min(lhs.maxY, rhs.maxY) - max(lhs.minY, rhs.minY)
        return width > 0 && height > 0 ? width * height : 0
    }
}

public enum WindowLayoutGeometry {
    /// `frame` as fractions of `visibleFrame`, y from the top. Both rects in AppKit coordinates.
    public static func fractions(of frame: WindowRect, in visibleFrame: WindowRect) -> LayoutFrame {
        let width = max(visibleFrame.width, 1), height = max(visibleFrame.height, 1)
        return LayoutFrame(x: (frame.minX - visibleFrame.minX) / width,
                           y: (visibleFrame.maxY - frame.maxY) / height,
                           width: frame.width / width,
                           height: frame.height / height)
    }

    /// The frame that `fractions` give on `visibleFrame`, in AppKit coordinates.
    public static func frame(for fractions: LayoutFrame, in visibleFrame: WindowRect) -> WindowRect {
        let width = fractions.width * visibleFrame.width
        let height = fractions.height * visibleFrame.height
        return WindowRect(originX: visibleFrame.minX + fractions.x * visibleFrame.width,
                          originY: visibleFrame.maxY - fractions.y * visibleFrame.height - height,
                          width: width, height: height)
    }

    /// The screen a saved window goes to: the same display by UUID, then one with the same name
    /// and size, then the main display. Nil only without screens.
    public static func screen(for display: LayoutDisplay, among screens: [LayoutScreen]) -> Int? {
        if let index = screens.firstIndex(where: { !display.uuid.isEmpty && $0.uuid == display.uuid }) { return index }
        if let index = screens.firstIndex(where: {
            $0.name == display.name && abs($0.frame.width - display.width) < 1 && abs($0.frame.height - display.height) < 1
        }) { return index }
        return screens.firstIndex(where: \.isMain) ?? screens.indices.first
    }
}

// MARK: Capture

/// A window as capture reads it: already a standard window, not minimized, not full screen and on
/// the current Space. `frame` is in AppKit coordinates.
public struct CapturedWindow: Equatable, Sendable {
    public var index: Int
    public var title: String
    public var frame: WindowRect

    public init(index: Int, title: String, frame: WindowRect) {
        self.index = index
        self.title = title
        self.frame = frame
    }
}

public enum WindowLayoutCapture {
    /// The saved form of a window of `app`: its display by the largest overlap, its frame as
    /// fractions of that display's visible area. Nil without screens.
    public static func window(app: String, _ window: CapturedWindow, screens: [LayoutScreen]) -> LayoutWindow? {
        guard let index = WindowDisplays.indexOfLargestOverlap(window.frame, among: screens.map(\.frame)) else { return nil }
        let screen = screens[index]
        return LayoutWindow(app: app, title: window.title, index: window.index, display: screen.display,
                            frame: WindowLayoutGeometry.fractions(of: window.frame, in: screen.visibleFrame))
    }

    /// A window is on the current Space when the window server shows a window of its app with the
    /// same bounds (within `WindowGeometry.tolerance`).
    public static func isOnScreen(_ frame: WindowRect, among onScreen: [WindowRect]) -> Bool {
        onScreen.contains {
            abs($0.minX - frame.minX) <= WindowGeometry.tolerance && abs($0.minY - frame.minY) <= WindowGeometry.tolerance
                && abs($0.width - frame.width) <= WindowGeometry.tolerance
                && abs($0.height - frame.height) <= WindowGeometry.tolerance
        }
    }
}

// MARK: Matching

/// A window of a running app at restore time.
public struct LiveWindowInfo: Equatable, Sendable {
    /// The position among the app's standard windows in its Accessibility list.
    public var index: Int
    public var title: String

    public init(index: Int, title: String) {
        self.index = index
        self.title = title
    }
}

/// A saved window and the live window it goes to, by their positions in the arrays given to `match`.
public struct LayoutMatch: Equatable, Sendable {
    public var saved: Int
    public var live: Int

    public init(saved: Int, live: Int) {
        self.saved = saved
        self.live = live
    }
}

public enum WindowLayoutMatcher {
    /// Matches the saved and live windows of one app. Pass 1 pairs an exact non-empty title; each
    /// live window is used once, and equal titles pair in index order. Pass 2 pairs the saved
    /// windows left with the live windows left, both in ascending index order.
    public static func match(saved: [LayoutWindow], live: [LiveWindowInfo]) -> [LayoutMatch] {
        let savedOrder = saved.indices.sorted { (saved[$0].index, $0) < (saved[$1].index, $1) }
        let liveOrder = live.indices.sorted { (live[$0].index, $0) < (live[$1].index, $1) }
        var matches: [LayoutMatch] = []
        var usedLive: Set<Int> = []
        var matchedSaved: Set<Int> = []
        for savedIndex in savedOrder where !saved[savedIndex].title.isEmpty {
            guard let liveIndex = liveOrder.first(where: {
                !usedLive.contains($0) && live[$0].title == saved[savedIndex].title
            }) else { continue }
            usedLive.insert(liveIndex)
            matchedSaved.insert(savedIndex)
            matches.append(LayoutMatch(saved: savedIndex, live: liveIndex))
        }
        let savedLeft = savedOrder.filter { !matchedSaved.contains($0) }
        let liveLeft = liveOrder.filter { !usedLive.contains($0) }
        for (savedIndex, liveIndex) in zip(savedLeft, liveLeft) {
            matches.append(LayoutMatch(saved: savedIndex, live: liveIndex))
        }
        return matches
    }
}

// MARK: Report

/// What went wrong with one app of a restore.
public enum WindowLayoutProblem: Equatable, Sendable {
    case notInstalled(app: String)
    case didNotLaunch(app: String)
    case didNotAnswer(app: String)
    case missingWindows(app: String, placed: Int, total: Int)

    public var description: String {
        switch self {
        case .notInstalled(let app): "\(app) is not installed"
        case .didNotLaunch(let app): "\(app) did not open"
        case .didNotAnswer(let app): "\(app) did not answer"
        case .missingWindows(let app, let placed, let total):
            "\(app) opened \(placed) of \(total) window\(total == 1 ? "" : "s")"
        }
    }

    /// One toast for a whole restore: «work-laptop: Xcode is not installed; Google Chrome opened
    /// 1 of 3 windows». Nil for a full success.
    public static func message(layout: String, problems: [WindowLayoutProblem]) -> String? {
        guard !problems.isEmpty else { return nil }
        return "\(layout): " + problems.map(\.description).joined(separator: "; ")
    }

    /// A readable name for an app SwiftKey cannot find: the last part of its bundle ID.
    public static func fallbackName(bundleID: String) -> String {
        bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}

// MARK: Rules

public enum WindowLayoutRules {
    public enum Problem: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
        case emptyName
        case duplicateName(String)
        case previousName(String, String)
        case notFound(String)
        case noWindows

        public var description: String {
            switch self {
            case .emptyName: "Name the layout."
            case .duplicateName(let name): "There is already a layout named \(name)."
            case .previousName(let name, let current): "“\(name)” is an earlier name for “\(current)”. Choose another layout name."
            case .notFound(let name): "No layout named \(name)."
            case .noWindows: "SwiftKey found no windows to save. Minimized and full-screen windows and windows on other Spaces are left out."
            }
        }

        public var errorDescription: String? { description }
    }

    /// The text of a hotkey conflict with a layout.
    public static func conflict(layout name: String) -> String {
        "This key already restores layout \(name). Choose another shortcut."
    }

    /// The active layout whose hotkey is `hotkey`.
    public static func owner(of hotkey: Hotkey, in config: LauncherConfig, excluding name: String? = nil) -> WindowLayout? {
        let excluded = name.map(WindowLayout.key)
        return config.windowManagement.activeLayouts.first { $0.hotkey == hotkey && WindowLayout.key($0.name) != excluded }
    }

    /// Adds `layout`, or replaces the windows of the layout with the same name (its hotkey stays).
    public static func save(_ layout: WindowLayout, in config: inout LauncherConfig) throws {
        let name = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem.emptyName }
        let key = WindowLayout.key(name)
        if let index = config.windowManagement.layouts.firstIndex(where: { WindowLayout.key($0.name) == key }) {
            config.windowManagement.layouts[index].name = name
            config.windowManagement.layouts[index].windows = layout.windows
        } else {
            if let existing = config.windowManagement.layout(named: name) {
                throw Problem.previousName(name, existing.name)
            }
            config.windowManagement.layouts.append(WindowLayout(name: name, hotkey: layout.hotkey, windows: layout.windows))
        }
    }

    /// Renames a layout and the leader bindings that restore it. A refused name changes nothing.
    public static func rename(_ old: String, to new: String, in config: inout LauncherConfig) throws {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Problem.emptyName }
        let oldKey = WindowLayout.key(old), newKey = WindowLayout.key(name)
        guard let index = config.windowManagement.layouts.firstIndex(where: { WindowLayout.key($0.name) == oldKey }) else {
            throw Problem.notFound(old)
        }
        if newKey != oldKey, config.windowManagement.layouts.contains(where: { WindowLayout.key($0.name) == newKey }) {
            throw Problem.duplicateName(name)
        }
        if newKey != oldKey {
            if let existing = config.windowManagement.layout(named: name), existing.id != oldKey {
                throw Problem.previousName(name, existing.name)
            }
            var aliases = config.windowManagement.layouts[index].previousNames
            aliases.removeAll { [oldKey, newKey].contains(WindowLayout.key($0)) }
            aliases.append(config.windowManagement.layouts[index].name)
            config.windowManagement.layouts[index].previousNames = aliases
        }
        config.windowManagement.layouts[index].name = name
        config.items = renamed(config.items, from: oldKey, to: name)
    }

    /// Removes a layout. Its bindings stay and report `No layout named …`.
    public static func remove(_ name: String, in config: inout LauncherConfig) {
        let key = WindowLayout.key(name)
        if let index = config.windowManagement.layouts.firstIndex(where: { WindowLayout.key($0.name) == key }) {
            config.windowManagement.layouts.remove(at: index)
        }
    }

    /// Why `hotkey` cannot restore the layout `name`: invalid, or held by a SwiftKey key, a window
    /// command, another layout, a micro-app, an app or a quicklink.
    public static func problem(for hotkey: Hotkey, layout name: String, in config: LauncherConfig) -> WindowShortcutRules.Problem? {
        if let reserved = AppShortcutRules.reservedProblem(for: hotkey, in: config) {
            return WindowShortcutRules.Problem(reserved)
        }
        if let window = config.windowManagement.shortcuts.first(where: { $0.hotkey == hotkey }) {
            return .window(window.command.title)
        }
        if let other = owner(of: hotkey, in: config, excluding: name) { return .layout(other.name) }
        if let micro = config.microHotkeys.first(where: { $0.hasTarget && $0.hotkey == hotkey }) { return .micro(micro.micro) }
        if let app = config.appHotkeys.first(where: { $0.hotkey == hotkey }) { return .application(app.name) }
        if let link = QuicklinkRules.owner(of: hotkey, in: config) { return .quicklink(name: link.title) }
        return nil
    }

    /// Sets or removes the hotkey of a layout. A refused key changes nothing.
    public static func assign(_ hotkey: Hotkey?, toLayout name: String, in config: inout LauncherConfig) throws {
        let key = WindowLayout.key(name)
        guard let index = config.windowManagement.layouts.firstIndex(where: { WindowLayout.key($0.name) == key }) else {
            throw Problem.notFound(name)
        }
        if let hotkey, let problem = problem(for: hotkey, layout: name, in: config) { throw problem }
        config.windowManagement.layouts[index].hotkey = hotkey
    }

    private static func renamed(_ items: [PanelItem], from oldKey: String, to name: String) -> [PanelItem] {
        items.map { item in
            var item = item
            switch item.action {
            case .group(let children): item.action = .group(renamed(children, from: oldKey, to: name))
            case .layout(let target) where WindowLayout.key(target) == oldKey:
                item.action = .layout(name)
                if WindowLayout.key(item.label) == oldKey { item.label = name }
            default: break
            }
            return item
        }
    }
}

extension WindowShortcutRules.Problem {
    /// The same reason for a reserved key, in the words of window shortcuts.
    init?(_ reserved: AppShortcutRules.Problem) {
        switch reserved {
        case .invalidKey: self = .invalidKey
        case .leader: self = .leader
        case .launcha: self = .launcha
        case .clipbawd: self = .clipbawd
        case .chatta: self = .chatta
        case .emojja: self = .emojja
        case .schedule: self = .schedule
        case .windowSwitch: self = .windowSwitch
        case .invalidTarget, .micro, .window, .layout, .quicklink: return nil
        }
    }
}

extension WindowShortcutRules.Problem: LocalizedError {
    public var errorDescription: String? { description }
}
