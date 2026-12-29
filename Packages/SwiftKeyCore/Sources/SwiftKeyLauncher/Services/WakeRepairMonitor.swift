import BobukCore
// Watches wake, unlock and screen changes and asks for one repair `WakeRepairTrigger.delay`
// seconds after the last of them.
import AppKit
import SwiftKeyCore

@MainActor
final class WakeRepairMonitor {
    /// Runs once per burst of triggers; the argument is the last one.
    var onRepair: ((WakeRepairTrigger) -> Void)?

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pending: DispatchWorkItem?

    func start() {
        guard observers.isEmpty else { return }
        let names: [(NotificationCenter, Notification.Name, WakeRepairTrigger)] = [
            (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, .didWake),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked),
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification, .screenParametersChanged),
        ]
        for (center, name, trigger) in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.receive(trigger) }
            }
            observers.append((center, token))
        }
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        pending?.cancel()
        pending = nil
    }

    func receive(_ trigger: WakeRepairTrigger) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.pending = nil
                self?.onRepair?(trigger)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + WakeRepairTrigger.delay, execute: work)
    }
}
