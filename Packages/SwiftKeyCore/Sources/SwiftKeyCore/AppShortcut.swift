import BobukCore
import Foundation

/// A direct global shortcut for an app selected in launcha, independent of leader sequences.
public struct AppShortcut: Equatable, Sendable, Codable, Identifiable {
    /// The same stable identity used by launcha's index and launch history.
    public var id: String
    public var name: String
    /// Retain the indexed app path; do not resolve another copy by bundle identifier.
    public var path: String
    public var hotkey: Hotkey

    public init(id: String, name: String, path: String, hotkey: Hotkey) {
        self.id = id
        self.name = name
        self.path = path
        self.hotkey = hotkey
    }

    public var hasValidTarget: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (path as NSString).isAbsolutePath && (path as NSString).pathExtension.lowercased() == "app"
    }
}

public enum AppShortcutRules {
    public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
        case invalidKey, invalidTarget, leader, launcha, clipbawd, chatta, emojja, schedule, windowSwitch, micro, window(String), layout(String), quicklink(name: String)

        public var description: String {
            switch self {
            case .invalidKey: "Press a non-modifier key, optionally with modifiers."
            case .invalidTarget: "Choose an application with an absolute .app path."
            case .leader: "This key is reserved for the leader. Choose another shortcut."
            case .launcha: "This key is reserved for Search. Choose another shortcut."
            case .clipbawd: "This key is reserved for clipbawd. Choose another shortcut."
            case .chatta: "This key is reserved for chatta. Choose another shortcut."
            case .emojja: "This key is reserved for emojja. Choose another shortcut."
            case .schedule: "This key is reserved for My Schedule. Choose another shortcut."
            case .windowSwitch: "This key is reserved for Switch Window. Choose another shortcut."
            case .micro: "This key starts a micro-app. Choose another shortcut."
            case .window(let name): "This key already runs \(name). Choose another shortcut."
            case .layout(let name): WindowLayoutRules.conflict(layout: name)
            case .quicklink(let name): "This key already opens \(name). Choose another shortcut."
            }
        }
    }

    /// Reserved keys, micro-app, window-command, layout and quicklink hotkeys always win over apps.
    public static func problem(for hotkey: Hotkey, in config: LauncherConfig) -> Problem? {
        if let reserved = reservedProblem(for: hotkey, in: config) { return reserved }
        if config.microHotkeys.contains(where: { $0.hasTarget && $0.hotkey == hotkey }) { return .micro }
        if let shortcut = config.windowManagement.shortcuts.first(where: { $0.hotkey == hotkey }) {
            return .window(shortcut.command.title)
        }
        if let layout = WindowLayoutRules.owner(of: hotkey, in: config) { return .layout(layout.name) }
        if let link = QuicklinkRules.owner(of: hotkey, in: config) { return .quicklink(name: link.title) }
        return nil
    }

    /// Invalid keys and SwiftKey's launcher keys; shared by app and micro-app shortcuts.
    static func reservedProblem(for hotkey: Hotkey, in config: LauncherConfig) -> Problem? {
        if !hotkey.isValid { return .invalidKey }
        switch LauncherHotkey.owner(of: hotkey, in: config) {
        case .leader, .alternateLeader: return .leader
        case .launcha: return .launcha
        case .clipbawd: return .clipbawd
        case .chatta: return .chatta
        case .emojja: return .emojja
        case .schedule: return .schedule
        case .windowSwitch: return .windowSwitch
        case nil: return nil
        }
    }

    /// Validate before mutation: rejection must never delete a previous assignment.
    public static func assign(_ shortcut: AppShortcut, in config: inout LauncherConfig) throws {
        guard shortcut.hasValidTarget else { throw Problem.invalidTarget }
        if let problem = problem(for: shortcut.hotkey, in: config) { throw problem }
        config.appHotkeys.removeAll { $0.id == shortcut.id || $0.hotkey == shortcut.hotkey }
        config.appHotkeys.append(shortcut)
    }

    /// First valid assignment wins in a hand-written file. Reserved keys always win over apps.
    public static func active(in config: LauncherConfig) -> [AppShortcut] {
        HotkeyAssignments(config).applications
    }
}
