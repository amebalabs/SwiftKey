import BobukCore
// Global hotkeys: the leader, optional launcha and clipbawd keys and direct application, micro-app, window and layout shortcuts.
// Each is any non-modifier key, alone or with modifiers. Registered through BobukKit's
// `GlobalHotkeyCenter` (Carbon `RegisterEventHotKey`, no Accessibility or Input Monitoring
// permission, press and release). This layer adds SwiftKey's slots and the role messages. Keys that
// macOS never reports (Stop, Again…) work only while `extendedKeys` is set (extended key capture).
import AppKit
import BobukSystem
import SwiftKeyCore

@MainActor
final class HotkeyService {
    /// The hotkeys SwiftKey registers. The raw value is the Carbon hotkey id.
    enum Slot: Hashable, Sendable {
        case leader, alternateLeader
        case launcha
        case clipbawd
        case chatta
        case emojja
        case schedule
        case windowSwitch
        case menu(Int)
        case application(Int)
        case micro(Int)
        case window(Int)
        case quicklink(Int)
        /// A saved window layout, by its index in `HotkeyAssignments.layouts`.
        case layout(Int)

        /// Far above any application index.
        static let clipbawdID: UInt32 = 0x7FFF_0000
        /// Micro-app shortcuts take ids from here up to `menuBase`.
        static let microBase: UInt32 = 0x4000_0000
        /// YAML menu shortcuts are separate from micro-apps and layouts.
        static let menuBase: UInt32 = 0x6000_0000
        static let layoutBase: UInt32 = 0x7000_0000
        /// Window-command shortcuts take ids from here up to `microBase`; applications stay below.
        static let windowBase: UInt32 = 0x3000_0000
        /// Quicklink shortcuts take ids from here up to `windowBase`.
        static let quicklinkBase: UInt32 = 0x2000_0000

        init(_ launcher: LauncherHotkey) {
            switch launcher {
            case .leader: self = .leader
            case .alternateLeader: self = .alternateLeader
            case .launcha: self = .launcha
            case .clipbawd: self = .clipbawd
            case .chatta: self = .chatta
            case .emojja: self = .emojja
            case .schedule: self = .schedule
            case .windowSwitch: self = .windowSwitch
            }
        }

        var rawValue: UInt32 {
            switch self {
            case .alternateLeader: Self.clipbawdID + 1
            case .chatta: Self.clipbawdID + 2
            case .emojja: Self.clipbawdID + 3
            case .schedule: Self.clipbawdID + 4
            case .windowSwitch: Self.clipbawdID + 5
            case .leader: 1
            case .launcha: 2
            case .clipbawd: Self.clipbawdID
            case .menu(let index): Self.menuBase + UInt32(index)
            case .application(let index): UInt32(index) + 3
            case .micro(let index): Self.microBase + UInt32(index)
            case .window(let index): Self.windowBase + UInt32(index)
            case .quicklink(let index): Self.quicklinkBase + UInt32(index)
            case .layout(let index): Self.layoutBase + UInt32(index)
            }
        }

        init?(rawValue: UInt32) {
            switch rawValue {
            case 0: return nil
            case 1: self = .leader
            case 2: self = .launcha
            case Self.clipbawdID: self = .clipbawd
            case Self.clipbawdID + 1: self = .alternateLeader
            case Self.clipbawdID + 2: self = .chatta
            case Self.clipbawdID + 3: self = .emojja
            case Self.clipbawdID + 4: self = .schedule
            case Self.clipbawdID + 5: self = .windowSwitch
            case Self.layoutBase..<Self.clipbawdID: self = .layout(Int(rawValue - Self.layoutBase))
            case Self.menuBase..<Self.layoutBase: self = .menu(Int(rawValue - Self.menuBase))
            case Self.microBase..<Self.menuBase: self = .micro(Int(rawValue - Self.microBase))
            case Self.windowBase..<Self.microBase: self = .window(Int(rawValue - Self.windowBase))
            case Self.quicklinkBase..<Self.windowBase: self = .quicklink(Int(rawValue - Self.quicklinkBase))
            default: self = .application(Int(rawValue - 3))
            }
        }

        var role: String {
            switch self {
            case .leader, .alternateLeader: "be a leader"
            case .launcha: "open launcha"
            case .clipbawd: "open clipbawd"
            case .chatta: "open chatta"
            case .emojja: "open emojja"
            case .schedule: "open My Schedule"
            case .windowSwitch: "open Switch Window"
            case .menu: "run a menu item"
            case .application: "open an application"
            case .micro: "start a micro-app"
            case .quicklink: "open a quicklink"
            case .window: "move a window"
            case .layout: "restore a window layout"
            }
        }
    }

    typealias Status = GlobalHotkeyCenter.Status

    /// A registered hotkey was pressed. The time is in seconds since system start.
    var onPress: ((Slot, TimeInterval) -> Void)?
    /// A registered hotkey was released.
    var onRelease: ((Slot) -> Void)?
    var onStatusChange: ((Slot, Status) -> Void)?

    private let center: GlobalHotkeyCenter
    /// Every assigned hotkey, also those that failed: a later slot must not take the same key.
    private var registrationOrder: [Slot] = []
    private var hotkeys: [Slot: Hotkey] = [:]
    /// SwiftKey's own refusals (not a valid key, already used by another slot); never sent to Carbon.
    private var refusals: [Slot: String] = [:]
    /// The last status reported through `onStatusChange`.
    private var reported: [Slot: Status] = [:]

    static let signature = OSType(fourCharacterCode: "SWKY")

    /// `register` is the test backend instead of real global shortcuts.
    init(register: ((Hotkey, Slot) -> Status)? = nil) {
        let backend: ((Hotkey, UInt32) -> Status)? = register.map { register in
            { hotkey, id in register(hotkey, Slot(rawValue: id) ?? .leader) }
        }
        center = GlobalHotkeyCenter(signature: Self.signature, register: backend)
        center.onStatusChange = { [weak self] id, _ in
            guard let self, let slot = Slot(rawValue: id) else { return }
            self.report(slot)
        }
    }

    /// Reads hotkeys on `KeyCodes.extended` keys; nil turns them off (they fail with a reason).
    var extendedKeys: ExtendedKeySource? {
        get { center.extendedKeys }
        set { center.extendedKeys = newValue }
    }

    /// An extended key that no active hotkey took: for the open menu or a recorder.
    var onUnclaimedExtendedKey: ((ExtendedKeyEvent) -> Void)? {
        get { center.onUnclaimedExtendedKey }
        set { center.onUnclaimedExtendedKey = newValue }
    }

    /// Delivers an extended key as the source does (tests).
    func receiveExtended(_ event: ExtendedKeyEvent) { center.receiveExtended(event) }

    func status(_ slot: Slot) -> Status {
        if let reason = refusals[slot] { return .failed(reason) }
        return center.status(slot.rawValue)
    }

    func hotkey(_ slot: Slot) -> Hotkey? { hotkeys[slot] }

    /// Activates `hotkey` in `slot`, replacing the previous one. nil turns the slot off.
    /// A slot that goes off while its key is down reports a release, so callers never keep
    /// a stale "held" state.
    func activate(_ hotkey: Hotkey?, for slot: Slot) {
        if let hotkey, hotkey == hotkeys[slot], status(slot) == .active { return }
        deactivate(slot)
        guard let hotkey else { return }
        registrationOrder.append(slot)
        hotkeys[slot] = hotkey
        guard hotkey.isValid, case .combo = hotkey else {
            return refuse(slot, "\(hotkey.display) cannot \(slot.role). Choose a key that is not a modifier.")
        }
        if let other = hotkeys.keys.first(where: { $0 != slot && hotkeys[$0] == hotkey }) {
            let role: String
            switch other {
            case .leader, .alternateLeader: role = "the leader"
            case .launcha: role = "launcha"
            case .clipbawd: role = "clipbawd"
            case .chatta: role = "chatta"
            case .emojja: role = "emojja"
            case .schedule: role = "My Schedule"
            case .windowSwitch: role = "Switch Window"
            case .menu: role = "a menu item"
            case .application: role = "another application"
            case .micro: role = "another micro-app"
            case .quicklink: role = "another quicklink"
            case .window: role = "another window command"
            case .layout: role = "another window layout"
            }
            return refuse(slot, "\(hotkey.display) is already used for \(role).")
        }
        // Application, micro-app, window, layout and quicklink shortcuts run once per hold; the leaders see Carbon's repeats.
        let repeats: Bool
        switch slot {
        case .menu, .application, .micro, .window, .layout, .quicklink: repeats = false
        case .leader, .alternateLeader, .launcha, .clipbawd, .chatta, .emojja, .schedule, .windowSwitch: repeats = true
        }
        center.register(hotkey, id: slot.rawValue, repeats: repeats,
                        onPress: { [weak self] time in self?.onPress?(slot, time) },
                        onRelease: { [weak self] in self?.onRelease?(slot) })
    }

    /// Release all changed slots before claiming any key, including swaps on config reload.
    func apply(_ assignments: HotkeyAssignments?, menu: [Hotkey] = []) {
        var desired: [(Slot, Hotkey)] = []
        if let assignments {
            for launcher in LauncherHotkey.allCases {
                if let key = assignments.launchers[launcher] { desired.append((Slot(launcher), key)) }
            }
            for (index, key) in menu.enumerated() { desired.append((.menu(index), key)) }
            for (index, shortcut) in assignments.micros.enumerated() {
                desired.append((.micro(index), shortcut.hotkey))
            }
            for (index, shortcut) in assignments.windows.enumerated() {
                desired.append((.window(index), shortcut.hotkey))
            }
            for (index, layout) in assignments.layouts.enumerated() {
                if let hotkey = layout.hotkey { desired.append((.layout(index), hotkey)) }
            }
            for (index, link) in assignments.quicklinks.enumerated() {
                if let hotkey = link.hotkey { desired.append((.quicklink(index), hotkey)) }
            }
            for (index, shortcut) in assignments.applications.enumerated() {
                desired.append((.application(index), shortcut.hotkey))
            }
        }
        let keys = Dictionary(uniqueKeysWithValues: desired)
        // A newly added leader or YAML key also displaces a lower-priority
        // registration that already held the same key before this reload.
        var owners: [Hotkey: Slot] = [:]
        for (slot, key) in desired where owners[key] == nil { owners[key] = slot }
        for (slot, hotkey) in hotkeys where keys[slot] != hotkey || owners[hotkey] != slot {
            deactivate(slot)
        }
        for (slot, key) in desired { activate(key, for: slot) }
    }

    /// Unregisters every assigned hotkey and registers it again, after sleep or a change of
    /// screens. A key held meanwhile reports a release.
    func reregisterAll() {
        let current = registrationOrder.compactMap { slot in hotkeys[slot].map { (slot, $0) } }
        for (slot, _) in current { deactivate(slot) }
        for (slot, hotkey) in current { activate(hotkey, for: slot) }
    }

    /// Probe an OS conflict while SwiftKey's registrations are suspended for recording.
    func checkAvailable(_ hotkey: Hotkey) -> String? {
        let slot = Slot.application(Int(UInt32.max - 3))
        activate(hotkey, for: slot)
        defer { deactivate(slot) }
        if case .failed(let reason) = status(slot) { return reason }
        return nil
    }

    /// Delivers a press or release as Carbon does (tests). A held application shortcut reports once.
    func receive(_ slot: Slot, pressed: Bool, at time: TimeInterval = 0) {
        center.receive(slot.rawValue, pressed: pressed, at: time)
    }

    private func deactivate(_ slot: Slot) {
        registrationOrder.removeAll { $0 == slot }
        hotkeys[slot] = nil
        refusals[slot] = nil
        // The center reports the release of a key that is down and the new status.
        center.unregister(slot.rawValue)
        report(slot)
    }

    private func refuse(_ slot: Slot, _ reason: String) {
        refusals[slot] = reason
        report(slot)
    }

    private func report(_ slot: Slot) {
        let status = status(slot)
        guard reported[slot] != status else { return }
        reported[slot] = status
        onStatusChange?(slot, status)
    }
}
