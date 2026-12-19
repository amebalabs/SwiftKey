import BobukCore
import Foundation

/// What a global shortcut set in launcha starts. An app also needs its retained path, so
/// its shortcut is saved with `AppShortcutRules.assign`.
public enum LaunchaShortcutTarget: Hashable, Sendable {
    case app(id: String)
    /// A micro-app id, as `microHotkeys` names it.
    case micro(String)
    case launcher(LauncherHotkey)
    /// A quicklink by its index in `LauncherConfig.quicklinks`, as `QuicklinkRules` addresses it.
    case quicklink(Int)
}

/// Why launcha refuses a shortcut, in one line.
public struct LaunchaShortcutProblem: LocalizedError, Equatable, Sendable {
    public var message: String
    public var errorDescription: String? { message }
}

/// Global shortcuts as launcha shows and edits them: apps, micro-apps, quicklinks and SwiftKey's own panels.
public enum LaunchaShortcuts {
    /// The configured key of every target; the first entry of an app or a micro-app wins.
    public static func all(in config: LauncherConfig) -> [LaunchaShortcutTarget: Hotkey] {
        var keys: [LaunchaShortcutTarget: Hotkey] = [:]
        for slot in LauncherHotkey.allCases {
            if let hotkey = slot.configured(in: config) { keys[.launcher(slot)] = hotkey }
        }
        for shortcut in config.microHotkeys where keys[.micro(shortcut.micro)] == nil {
            keys[.micro(shortcut.micro)] = shortcut.hotkey
        }
        for (index, link) in config.quicklinks.enumerated() {
            if let hotkey = link.hotkey { keys[.quicklink(index)] = hotkey }
        }
        for shortcut in config.appHotkeys where keys[.app(id: shortcut.id)] == nil {
            keys[.app(id: shortcut.id)] = shortcut.hotkey
        }
        return keys
    }

    /// Why `hotkey` cannot go to `target`. An app shortcut of the same key is no problem:
    /// it is removed on save (see `replaced`).
    public static func problem(for hotkey: Hotkey, target: LaunchaShortcutTarget, in config: LauncherConfig) -> String? {
        if !hotkey.isValid { return AppShortcutRules.Problem.invalidKey.description }
        let launcher: LauncherHotkey?
        switch target {
        case .app: return AppShortcutRules.problem(for: hotkey, in: config)?.description
        case .micro, .quicklink: launcher = nil
        case .launcher(let slot): launcher = slot
        }
        if let owner = LauncherHotkey.owner(of: hotkey, in: config, excluding: launcher) { return owner.conflict(for: hotkey) }
        if let other = config.microHotkeys.first(where: { $0.hotkey == hotkey && target != .micro($0.micro) }) {
            return "\(hotkey.display) already starts \(other.micro)."
        }
        if let window = config.windowManagement.shortcuts.first(where: { $0.hotkey == hotkey }) {
            return "\(hotkey.display) already runs \(window.command.title)."
        }
        if let layout = WindowLayoutRules.owner(of: hotkey, in: config) {
            return "\(hotkey.display) already restores layout \(layout.name)."
        }
        if let other = config.quicklinks.indices.first(where: { config.quicklinks[$0].hotkey == hotkey && target != .quicklink($0) }) {
            return "\(hotkey.display) already opens \(config.quicklinks[other].title)."
        }
        return nil
    }

    /// The name of another app whose shortcut `hotkey` takes over.
    public static func replaced(by hotkey: Hotkey, target: LaunchaShortcutTarget, in config: LauncherConfig) -> String? {
        config.appHotkeys.first { $0.hotkey == hotkey && target != .app(id: $0.id) }?.name
    }

    /// Sets the key of a micro-app, a quicklink or a panel and frees it from apps; nil removes it.
    /// A refused key and a quicklink index out of range change nothing.
    public static func assign(_ hotkey: Hotkey?, to target: LaunchaShortcutTarget, in config: inout LauncherConfig) throws {
        if case .app = target { throw AppShortcutRules.Problem.invalidTarget }
        if case .quicklink(let index) = target, !config.quicklinks.indices.contains(index) { return }
        if let hotkey {
            if let problem = problem(for: hotkey, target: target, in: config) { throw LaunchaShortcutProblem(message: problem) }
            config.appHotkeys.removeAll { $0.hotkey == hotkey }
        }
        switch target {
        case .app: break
        case .micro(let id): MicroShortcutRules.assign(hotkey, to: id, in: &config)
        case .launcher(let slot): slot.set(hotkey, in: &config)
        case .quicklink(let index): config.quicklinks[index].hotkey = hotkey
        }
    }
}

extension LauncherHotkey {
    public func set(_ hotkey: Hotkey?, in config: inout LauncherConfig) {
        switch self {
        case .leader: config.leader = hotkey
        case .alternateLeader: config.alternateLeader = hotkey
        case .launcha: config.launcha.hotkey = hotkey
        case .clipbawd: config.clipbawd.hotkey = hotkey
        case .chatta: config.chatta.hotkey = hotkey
        case .emojja: config.emojja.hotkey = hotkey
        case .schedule: config.schedule.hotkey = hotkey
        case .windowSwitch: config.windowSwitch.hotkey = hotkey
        }
    }
}
