import BobukCore
import Foundation

/// A command that moves or resizes the focused macOS window.
public enum WindowCommand: String, CaseIterable, Codable, Identifiable, Sendable {
    case leftHalf = "left-half"
    case rightHalf = "right-half"
    case topHalf = "top-half"
    case bottomHalf = "bottom-half"
    case topLeftQuarter = "top-left-quarter"
    case topRightQuarter = "top-right-quarter"
    case bottomLeftQuarter = "bottom-left-quarter"
    case bottomRightQuarter = "bottom-right-quarter"
    case firstThird = "first-third"
    case centerThird = "center-third"
    case lastThird = "last-third"
    case firstTwoThirds = "first-two-thirds"
    case centerTwoThirds = "center-two-thirds"
    case lastTwoThirds = "last-two-thirds"
    case cycleThirds = "cycle-thirds"
    case cycleLeftWidth = "cycle-left-width"
    case cycleRightWidth = "cycle-right-width"
    case smallerWidth = "smaller-width"
    case largerWidth = "larger-width"
    case maximize
    case maximizeHeight = "maximize-height"
    case maximizeWidth = "maximize-width"
    case center
    case restore
    case previousDisplay = "previous-display"
    case nextDisplay = "next-display"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .leftHalf: "Left Half"
        case .rightHalf: "Right Half"
        case .topHalf: "Top Half"
        case .bottomHalf: "Bottom Half"
        case .topLeftQuarter: "Top Left Quarter"
        case .topRightQuarter: "Top Right Quarter"
        case .bottomLeftQuarter: "Bottom Left Quarter"
        case .bottomRightQuarter: "Bottom Right Quarter"
        case .firstThird: "First Third"
        case .centerThird: "Center Third"
        case .lastThird: "Last Third"
        case .firstTwoThirds: "First Two Thirds"
        case .centerTwoThirds: "Center Two Thirds"
        case .lastTwoThirds: "Last Two Thirds"
        case .cycleThirds: "Cycle Thirds"
        case .cycleLeftWidth: "Cycle Left Width"
        case .cycleRightWidth: "Cycle Right Width"
        case .smallerWidth: "Smaller Width"
        case .largerWidth: "Larger Width"
        case .maximize: "Maximize"
        case .maximizeHeight: "Maximize Height"
        case .maximizeWidth: "Maximize Width"
        case .center: "Center"
        case .restore: "Restore"
        case .previousDisplay: "Previous Display"
        case .nextDisplay: "Next Display"
        }
    }

    public var detail: String {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: "Fill one half of the current display."
        case .topLeftQuarter, .topRightQuarter, .bottomLeftQuarter, .bottomRightQuarter:
            "Fill one quarter of the current display."
        case .firstThird, .centerThird, .lastThird: "Fill one third of the current display."
        case .firstTwoThirds, .centerTwoThirds, .lastTwoThirds: "Fill two thirds of the current display."
        case .cycleThirds: "Each press moves to the next third: first, center, last, then first again."
        case .cycleLeftWidth: "Cycle through 1/2, 2/3, and 1/3, anchored to the left edge."
        case .cycleRightWidth: "Cycle through 1/2, 2/3, and 1/3, anchored to the right edge."
        case .smallerWidth: "30 points narrower; a window at a screen edge stays at that edge. Height stays."
        case .largerWidth: "30 points wider; a window at a screen edge stays at that edge. Height stays."
        case .maximize: "Fill the usable area of the current display."
        case .maximizeHeight: "Fill the height of the current display and keep the width."
        case .maximizeWidth: "Fill the width of the current display and keep the height."
        case .center: "Keep the current size and center the window."
        case .restore: "Return to the frame before SwiftKey first moved this window."
        case .previousDisplay, .nextDisplay: "Move to another display and keep the relative position."
        }
    }
}

/// A direct global shortcut for one window command, independent of leader sequences.
public struct WindowShortcut: Equatable, Codable, Identifiable, Sendable {
    public var command: WindowCommand
    public var hotkey: Hotkey

    public init(command: WindowCommand, hotkey: Hotkey) {
        self.command = command
        self.hotkey = hotkey
    }

    public var id: WindowCommand { command }
}

/// A window shortcut whose command this SwiftKey does not know, from a newer SwiftKey: saved back
/// unchanged, never registered (#68).
public struct UnsupportedWindowShortcut: Equatable, Codable, Sendable {
    public var command: String
    public var hotkey: Hotkey

    public init(command: String, hotkey: Hotkey) {
        self.command = command
        self.hotkey = hotkey
    }
}

/// Window movement preferences. Missing values in older configs get these defaults.
public struct WindowManagementSettings: Equatable, Codable, Sendable {
    public static let gapRange: ClosedRange<Double> = 0...64

    /// Space in points at screen edges and between adjacent tiles.
    public var gap: Double = 0
    /// Keep the Stage Manager recent-apps strip clear when macOS is set to show it.
    public var respectStageManager = false
    public var shortcuts: [WindowShortcut] = []
    /// Entries of "shortcuts" with a command from a newer SwiftKey; written after `shortcuts`.
    public var unsupportedShortcuts: [UnsupportedWindowShortcut] = []
    /// Saved window layouts (`WindowLayout`), in Settings order. Written only when not empty.
    public var layouts: [WindowLayout] = []

    public init() {}

    private enum CodingKeys: String, CodingKey { case gap, respectStageManager, shortcuts, layouts }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = WindowManagementSettings()
        let gap = try container.decodeIfPresent(Double.self, forKey: .gap) ?? defaults.gap
        self.gap = min(max(gap, Self.gapRange.lowerBound), Self.gapRange.upperBound)
        respectStageManager = try container.decodeIfPresent(Bool.self, forKey: .respectStageManager)
            ?? defaults.respectStageManager
        shortcuts = defaults.shortcuts
        for entry in try container.decodeIfPresent([UnsupportedWindowShortcut].self, forKey: .shortcuts) ?? [] {
            if let command = WindowCommand(rawValue: entry.command) {
                shortcuts.append(WindowShortcut(command: command, hotkey: entry.hotkey))
            } else {
                unsupportedShortcuts.append(entry)
            }
        }
        layouts = try container.decodeIfPresent([WindowLayout].self, forKey: .layouts) ?? defaults.layouts
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(gap, forKey: .gap)
        try container.encode(respectStageManager, forKey: .respectStageManager)
        let kept = shortcuts.map { UnsupportedWindowShortcut(command: $0.command.rawValue, hotkey: $0.hotkey) }
        try container.encode(kept + unsupportedShortcuts, forKey: .shortcuts)
        if !layouts.isEmpty { try container.encode(layouts, forKey: .layouts) }
    }
}

public enum WindowShortcutRules {
    public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
        case invalidKey
        case leader
        case launcha
        case clipbawd
        case chatta
        case emojja
        case schedule
        case windowSwitch
        case window(String)
        /// The name of the layout that holds the key.
        case layout(String)
        case micro(String)
        case application(String)
        /// The title of the quicklink that holds the key.
        case quicklink(name: String)

        public var description: String {
            switch self {
            case .invalidKey: "Press a non-modifier key, optionally with modifiers."
            case .leader: "This key is reserved for the leader. Choose another shortcut."
            case .launcha: "This key is reserved for Search. Choose another shortcut."
            case .clipbawd: "This key is reserved for clipbawd. Choose another shortcut."
            case .chatta: "This key is reserved for chatta. Choose another shortcut."
            case .emojja: "This key is reserved for emojja. Choose another shortcut."
            case .schedule: "This key is reserved for My Schedule. Choose another shortcut."
            case .windowSwitch: "This key is reserved for Switch Window. Choose another shortcut."
            case .window(let name): "This key already runs \(name). Choose another shortcut."
            case .layout(let name): WindowLayoutRules.conflict(layout: name)
            case .micro(let id): "This key already starts the micro-app \(id). Choose another shortcut."
            case .application(let name): "This key already opens \(name). Choose another shortcut."
            case .quicklink(let name): "This key already opens \(name). Choose another shortcut."
            }
        }
    }

    public static func problem(for hotkey: Hotkey, command: WindowCommand, in config: LauncherConfig) -> Problem? {
        if !hotkey.isValid { return .invalidKey }
        switch LauncherHotkey.owner(of: hotkey, in: config) {
        case .leader, .alternateLeader: return .leader
        case .launcha: return .launcha
        case .clipbawd: return .clipbawd
        case .chatta: return .chatta
        case .emojja: return .emojja
        case .schedule: return .schedule
        case .windowSwitch: return .windowSwitch
        case nil: break
        }
        if let existing = config.windowManagement.shortcuts.first(where: { $0.command != command && $0.hotkey == hotkey }) {
            return .window(existing.command.title)
        }
        if let layout = WindowLayoutRules.owner(of: hotkey, in: config) { return .layout(layout.name) }
        if let micro = config.microHotkeys.first(where: { $0.hasTarget && $0.hotkey == hotkey }) {
            return .micro(micro.micro)
        }
        if let app = config.appHotkeys.first(where: { $0.hotkey == hotkey }) {
            return .application(app.name)
        }
        if let link = QuicklinkRules.owner(of: hotkey, in: config) { return .quicklink(name: link.title) }
        return nil
    }

    /// Validate before mutation: rejection must never delete the previous assignment.
    public static func assign(command: WindowCommand, hotkey: Hotkey?, in config: inout LauncherConfig) throws {
        var next = config
        next.windowManagement.shortcuts.removeAll { $0.command == command }
        if let hotkey {
            if let problem = problem(for: hotkey, command: command, in: next) { throw problem }
            next.windowManagement.shortcuts.append(WindowShortcut(command: command, hotkey: hotkey))
        }
        config = next
    }
}

/// Platform-neutral rectangle math for window placement.
public struct WindowRect: Equatable, Codable, Sendable {
    public var originX: Double
    public var originY: Double
    public var width: Double
    public var height: Double

    public init(originX: Double, originY: Double, width: Double, height: Double) {
        self.originX = originX
        self.originY = originY
        self.width = width
        self.height = height
    }

    public var minX: Double { originX }
    public var minY: Double { originY }
    public var maxX: Double { originX + width }
    public var maxY: Double { originY + height }
    public var midX: Double { originX + width / 2 }
    public var midY: Double { originY + height / 2 }
}

public enum WindowGeometry {
    /// Points of leeway when matching window frames or edges.
    public static let tolerance: Double = 2
    /// Points `smallerWidth` and `largerWidth` change the width by.
    public static let widthStep: Double = 30
    /// `smallerWidth` stops at this fraction of the usable width.
    public static let minimumWidthFraction: Double = 0.25

    /// The destination of a command on `visibleFrame`. Display movement and restore need service state.
    public static func frame(for command: WindowCommand, current: WindowRect,
                             visibleFrame: WindowRect, gap rawGap: Double) -> WindowRect? {
        let gap = max(0, rawGap)
        let available = inset(visibleFrame, by: gap)
        let two = columns(in: available, count: 2, gap: gap)
        let three = columns(in: available, count: 3, gap: gap)
        let rows = rows(in: available, count: 2, gap: gap)

        switch command {
        case .leftHalf: return two[0]
        case .rightHalf: return two[1]
        case .topHalf: return rows[1]
        case .bottomHalf: return rows[0]
        case .topLeftQuarter: return intersection(two[0], rows[1])
        case .topRightQuarter: return intersection(two[1], rows[1])
        case .bottomLeftQuarter: return intersection(two[0], rows[0])
        case .bottomRightQuarter: return intersection(two[1], rows[0])
        case .firstThird: return three[0]
        case .centerThird: return three[1]
        case .lastThird: return three[2]
        case .firstTwoThirds: return union(three[0], three[1])
        case .centerTwoThirds:
            let width = union(three[0], three[1]).width
            return WindowRect(originX: available.midX - width / 2, originY: available.minY,
                              width: width, height: available.height)
        case .lastTwoThirds: return union(three[1], three[2])
        case .cycleThirds:
            // Only the column counts: an app may keep another height, or a minimum width wider than
            // the third (agterm keeps 640 pt), so any width from one third up to two still counts.
            let index = three.firstIndex {
                abs(current.minX - $0.minX) <= tolerance
                    && current.width >= $0.width - tolerance && current.width < $0.width * 2
            }
            return three[index.map { ($0 + 1) % three.count } ?? 0]
        case .cycleLeftWidth:
            return horizontalCycle(current: current, half: two[0], twoThirds: union(three[0], three[1]),
                                   third: three[0])
        case .cycleRightWidth:
            return horizontalCycle(current: current, half: two[1], twoThirds: union(three[1], three[2]),
                                   third: three[2])
        case .smallerWidth: return resizedWidth(current, by: -widthStep, in: available)
        case .largerWidth: return resizedWidth(current, by: widthStep, in: available)
        case .maximize: return available
        case .maximizeHeight:
            let width = min(max(1, current.width), available.width)
            return WindowRect(originX: min(max(current.originX, available.minX), available.maxX - width),
                              originY: available.minY, width: width, height: available.height)
        case .maximizeWidth:
            let height = min(max(1, current.height), available.height)
            return WindowRect(originX: available.minX, originY: min(max(current.originY, available.minY), available.maxY - height),
                              width: available.width, height: height)
        case .center:
            let width = min(max(1, current.width), available.width)
            let height = min(max(1, current.height), available.height)
            return WindowRect(originX: available.midX - width / 2, originY: available.midY - height / 2,
                              width: width, height: height)
        case .restore, .previousDisplay, .nextDisplay: return nil
        }
    }

    /// Keeps a window's relative center while moving it to another display. Its size is preserved
    /// when possible and reduced only when it cannot fit in the destination's usable area.
    public static func movedFrame(_ current: WindowRect, from source: WindowRect,
                                  to destination: WindowRect, gap rawGap: Double) -> WindowRect {
        let gap = max(0, rawGap)
        let source = inset(source, by: gap)
        let destination = inset(destination, by: gap)
        let xFraction = source.width > 0 ? (current.midX - source.minX) / source.width : 0.5
        let yFraction = source.height > 0 ? (current.midY - source.minY) / source.height : 0.5
        let width = min(max(1, current.width), destination.width)
        let height = min(max(1, current.height), destination.height)
        let centerX = destination.minX + min(max(xFraction, 0), 1) * destination.width
        let centerY = destination.minY + min(max(yFraction, 0), 1) * destination.height
        return WindowRect(
            originX: min(max(centerX - width / 2, destination.minX), destination.maxX - width),
            originY: min(max(centerY - height / 2, destination.minY), destination.maxY - height),
            width: width,
            height: height)
    }

    /// Keep a window inside the usable area when the app refuses the requested size. Do not
    /// disturb an axis that fit its slot, and keep the leading/top edge reachable if the
    /// smallest size the app accepts is larger than the whole usable area.
    public static func fittedOrigin(for actual: WindowRect, requested: WindowRect,
                                    visibleFrame: WindowRect, gap: Double) -> WindowRect {
        let available = inset(visibleFrame, by: gap)
        var fitted = actual
        if actual.width > requested.width, actual.minX < available.minX || actual.maxX > available.maxX {
            fitted.originX = max(available.minX, min(actual.minX, available.maxX - actual.width))
        }
        if actual.height > requested.height, actual.minY < available.minY || actual.maxY > available.maxY {
            fitted.originY = min(available.maxY - actual.height, max(actual.minY, available.minY))
        }
        return fitted
    }

    /// Changes only the width by `step`, between the minimum and `available`. A window touching one
    /// screen edge keeps that edge; touching both or neither, it keeps its center.
    private static func resizedWidth(_ current: WindowRect, by step: Double, in available: WindowRect) -> WindowRect {
        let width = step < 0
            ? min(current.width, max(current.width + step, available.width * minimumWidthFraction))
            : min(current.width + step, available.width)
        let left = abs(current.minX - available.minX) <= tolerance
        let right = abs(current.maxX - available.maxX) <= tolerance
        let originX = left && !right ? available.minX
            : right && !left ? available.maxX - width
            : current.midX - width / 2
        return WindowRect(originX: min(max(originX, available.minX), available.maxX - width),
                          originY: current.originY, width: width, height: current.height)
    }

    private static func inset(_ rect: WindowRect, by amount: Double) -> WindowRect {
        let xInset = min(max(0, amount), max(0, (rect.width - 1) / 2))
        let yInset = min(max(0, amount), max(0, (rect.height - 1) / 2))
        return WindowRect(originX: rect.originX + xInset, originY: rect.originY + yInset,
                          width: max(1, rect.width - xInset * 2), height: max(1, rect.height - yInset * 2))
    }

    private static func columns(in rect: WindowRect, count: Int, gap: Double) -> [WindowRect] {
        let totalGap = gap * Double(count - 1)
        let width = max(1, (rect.width - totalGap) / Double(count))
        return (0..<count).map { index in
            WindowRect(originX: rect.minX + Double(index) * (width + gap), originY: rect.minY,
                       width: width, height: rect.height)
        }
    }

    private static func rows(in rect: WindowRect, count: Int, gap: Double) -> [WindowRect] {
        let totalGap = gap * Double(count - 1)
        let height = max(1, (rect.height - totalGap) / Double(count))
        return (0..<count).map { index in
            WindowRect(originX: rect.minX, originY: rect.minY + Double(index) * (height + gap),
                       width: rect.width, height: height)
        }
    }

    private static func horizontalCycle(current: WindowRect, half: WindowRect,
                                        twoThirds: WindowRect, third: WindowRect) -> WindowRect {
        if approximatelyEqual(current, half) { return twoThirds }
        if approximatelyEqual(current, twoThirds) { return third }
        return half
    }

    /// Accessibility may round a requested frame to whole backing pixels, so cycling accepts a
    /// small difference instead of requiring exact equality with the previous destination.
    private static func approximatelyEqual(_ lhs: WindowRect, _ rhs: WindowRect) -> Bool {
        abs(lhs.originX - rhs.originX) <= tolerance
            && abs(lhs.originY - rhs.originY) <= tolerance
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }

    private static func union(_ lhs: WindowRect, _ rhs: WindowRect) -> WindowRect {
        let minX = min(lhs.minX, rhs.minX)
        let minY = min(lhs.minY, rhs.minY)
        return WindowRect(originX: minX, originY: minY, width: max(lhs.maxX, rhs.maxX) - minX,
                          height: max(lhs.maxY, rhs.maxY) - minY)
    }

    private static func intersection(_ lhs: WindowRect, _ rhs: WindowRect) -> WindowRect {
        let minX = max(lhs.minX, rhs.minX)
        let minY = max(lhs.minY, rhs.minY)
        return WindowRect(originX: minX, originY: minY, width: max(1, min(lhs.maxX, rhs.maxX) - minX),
                          height: max(1, min(lhs.maxY, rhs.maxY) - minY))
    }
}
