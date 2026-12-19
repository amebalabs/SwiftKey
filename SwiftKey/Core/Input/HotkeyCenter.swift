import Combine
import Foundation
import SwiftKeyCore
import SwiftKeyLauncher

/// Connects the global hotkeys to the app: the main key from settings, the `hotkey:` of menu
/// items from the config, and the recorders that pause every hotkey while a new one is recorded.
final class HotkeyCenter: ObservableObject {
    /// The state of the main hotkey, for Settings.
    @Published private(set) var mainStatus: LauncherKeyStatus = .inactive
    /// The state of the launcha hotkey, for Settings.
    @Published private(set) var launchaStatus: LauncherKeyStatus = .inactive
    /// Item hotkeys that could not be registered, by item id, with the reason.
    @Published private(set) var itemProblems: [UUID: String] = [:]

    @MainActor var onRecording: ((Bool) -> Void)?
    @MainActor private(set) lazy var recordingGate = HotkeyRecordingGate { [weak self] in self?.onRecording?($0) }

    func clearItemProblems() { itemProblems.removeAll() }

    func update(_ registration: LauncherRegistration, status: LauncherKeyStatus) {
        switch registration {
        case .main: mainStatus = status
        case .search: launchaStatus = status
        case .item(let id):
            if case .failed(let reason) = status { itemProblems[id] = reason }
            else { itemProblems[id] = nil }
        }
    }

    /// Preserve YAML order so the first binding wins a duplicate.
    static func orderedKeys(_ menu: [MenuItem]) -> [(UUID, Hotkey)] {
        var result: [(UUID, Hotkey)] = []
        for item in menu {
            if let text = item.hotkey, let key = Hotkey(string: text) { result.append((item.id, key)) }
            if let children = item.submenu { result += orderedKeys(children) }
        }
        return result
    }
}
