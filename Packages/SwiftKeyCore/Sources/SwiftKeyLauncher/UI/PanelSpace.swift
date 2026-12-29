import BobukCore
import AppKit

extension LauncherPanel {
    /// The cached `panel`, unless it belongs to another Space. For an ordered-out window
    /// `isOnActiveSpace` tells whether ordering it front puts it on the active Space; a panel that
    /// stayed with a previous full-screen Space opens key but out of sight until SwiftKey restarts.
    /// Such a panel is closed without dismissing what is opening now, and the caller makes a new one.
    static func onActiveSpace<Panel: LauncherPanel>(_ panel: Panel?, name: String) -> Panel? {
        guard let panel else { return nil }
        guard !panel.isOnActiveSpace else { return panel }
        TingLog.windows.notice("\(name, privacy: .public) panel was on another space, replaced")
        panel.onDismiss = nil
        panel.dismissesOnResignKey = false
        panel.close()
        return nil
    }
}
