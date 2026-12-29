import BobukCore
import AppKit
import SwiftKeyCore

extension StageManagerLayout {
    /// The strip as System Settings and the Dock place it now.
    @MainActor static var current: StageManagerLayout? {
        let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")
        let dock = UserDefaults(suiteName: "com.apple.dock")
        return layout(enabled: windowManager?.bool(forKey: "GloballyEnabled") == true,
                      autoHide: windowManager?.bool(forKey: "AutoHide") == true,
                      dockOrientation: dock?.string(forKey: "orientation"),
                      rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft)
    }
}
