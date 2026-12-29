import BobukCore
// The Accessibility window: shown when a micro-app needs Accessibility and SwiftKey does not have it,
// or from Settings. It opens Privacy & Security › Accessibility and lets the person drag SwiftKey
// into its list, then closes by itself once macOS gives SwiftKey access.
import AppKit
import BobukSystem
import SwiftUI

/// Whether SwiftKey may use Accessibility. Read again while the window is open.
@MainActor
@Observable
final class AccessibilityAccess {
    private(set) var isTrusted: Bool
    @ObservationIgnored private let check: () -> Bool

    init(check: @escaping () -> Bool = { AccessibilityPermission.isTrusted }) {
        self.check = check
        isTrusted = check()
    }

    /// Reads the state again. `true` when access has just turned on.
    @discardableResult
    func refresh() -> Bool {
        let was = isTrusted
        isTrusted = check()
        return !was && isTrusted
    }
}

@MainActor
final class AccessibilityWindowController {
    static let pollInterval: TimeInterval = 1
    let access: AccessibilityAccess
    let presentsWindow: Bool
    private(set) var isOpen = false
    var showHelp: (() -> Void)?
    var onGranted: (() -> Void)?

    init(access: AccessibilityAccess, presentsWindow: Bool) {
        self.access = access
        self.presentsWindow = presentsWindow
    }

    /// SwiftKey owns the permission guide and monitors the permission grant.
    func show() {
        access.refresh()
        guard !access.isTrusted else { return }
        isOpen = true
        if presentsWindow { showHelp?() }
    }

    func close() {
        isOpen = false
        if access.refresh() { onGranted?() }
    }
}
