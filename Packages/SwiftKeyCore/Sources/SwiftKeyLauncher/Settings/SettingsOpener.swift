import SwiftKeyCore
import AppKit

@MainActor
enum SettingsOpener {
    static var show: ((SettingsPage) -> Void)?

    /// ⌘, as in every Mac app. SwiftKey is not the active app while a launcher panel has the
    /// keys, so its menu never sees the shortcut; the panels check for it themselves.
    /// Matched by the Latin layout, so it also works with Ukrainian or Russian input.
    nonisolated static func isShortcut(latin: String?, flags: NSEvent.ModifierFlags) -> Bool {
        latin == "," && flags.intersection([.command, .shift, .option, .control]) == .command
    }

    static func open(page: SettingsPage? = nil) { show?(page ?? .general) }
}
