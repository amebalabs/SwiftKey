import BobukCore
// Watches sleep, wake, locks, screen and Space changes and logs each one.
import AppKit
import SwiftKeyCore

@MainActor
final class SystemEventMonitor {
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let names: [(NotificationCenter, Notification.Name, SystemEvent)] = [
            (workspace, NSWorkspace.willSleepNotification, .willSleep),
            (workspace, NSWorkspace.didWakeNotification, .didWake),
            (workspace, NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (workspace, NSWorkspace.screensDidWakeNotification, .screensDidWake),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .sessionDidResignActive),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, .sessionDidBecomeActive),
            (workspace, NSWorkspace.activeSpaceDidChangeNotification, .activeSpaceChanged),
            (distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked),
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification, .screenParametersChanged),
        ]
        for (center, name, event) in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.receive(event) }
            }
            observers.append((center, token))
        }
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
    }

    func receive(_ event: SystemEvent) {
        switch event {
        case .screenParametersChanged, .didWake, .screensDidWake:
            TingLog.system.notice("system: \(event.rawValue, privacy: .public); screens: \(TingLog.screens(), privacy: .public)")
        default:
            TingLog.system.notice("system: \(event.rawValue, privacy: .public)")
        }
    }
}
