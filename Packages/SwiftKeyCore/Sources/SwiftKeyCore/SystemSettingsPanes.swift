import BobukCore
import Foundation

/// A System Settings pane that launcha lists with `launcha.systemSettings` on.
public struct SystemSettingsPane: Hashable, Sendable {
    public var name: String
    /// What follows `x-apple.systempreferences:`: the pane's extension identifier, or
    /// identifier `*` scene for a page inside it (iCloud is the `icloud` scene of the Apple Account pane).
    public var pane: String
    /// Other words that find the pane, such as `dock` for Desktop & Dock.
    public var searchNames: [String]

    public init(_ name: String, pane: String, searchNames: [String] = []) {
        self.name = name
        self.pane = pane
        self.searchNames = searchNames
    }

    public var url: String { "x-apple.systempreferences:" + pane }

    /// Identity is "settings:" + the pane, so launch history follows the pane, not its name.
    public var candidate: LaunchaCandidate {
        LaunchaCandidate(id: "settings:" + pane, name: name, target: .url(url), searchNames: searchNames)
    }

    /// The basic panes, in the order of the System Settings sidebar.
    public static let all: [SystemSettingsPane] = [
        .init("Wi-Fi", pane: "com.apple.wifi-settings-extension", searchNames: ["wifi", "wireless"]),
        .init("Bluetooth", pane: "com.apple.BluetoothSettings"),
        .init("Network", pane: "com.apple.Network-Settings.extension", searchNames: ["ethernet", "firewall"]),
        .init("VPN", pane: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension"),
        .init("Battery", pane: "com.apple.Battery-Settings.extension", searchNames: ["power", "energy"]),
        .init("General", pane: "com.apple.systempreferences.GeneralSettings"),
        .init("Accessibility", pane: "com.apple.Accessibility-Settings.extension", searchNames: ["voiceover"]),
        .init("Appearance", pane: "com.apple.Appearance-Settings.extension", searchNames: ["dark mode", "accent color"]),
        .init("Desktop & Dock", pane: "com.apple.Desktop-Settings.extension",
              searchNames: ["mission control", "stage manager", "hot corners"]),
        .init("Displays", pane: "com.apple.Displays-Settings.extension",
              searchNames: ["monitor", "resolution", "night shift"]),
        .init("Menu Bar", pane: "com.apple.ControlCenter-Settings.extension", searchNames: ["control center"]),
        .init("Siri", pane: "com.apple.Siri-Settings.extension", searchNames: ["apple intelligence"]),
        .init("Spotlight", pane: "com.apple.Spotlight-Settings.extension"),
        .init("Wallpaper", pane: "com.apple.Wallpaper-Settings.extension"),
        .init("Notifications", pane: "com.apple.Notifications-Settings.extension"),
        .init("Sound", pane: "com.apple.Sound-Settings.extension", searchNames: ["volume", "audio", "microphone"]),
        .init("Focus", pane: "com.apple.Focus-Settings.extension", searchNames: ["do not disturb"]),
        .init("Screen Time", pane: "com.apple.Screen-Time-Settings.extension"),
        .init("Lock Screen", pane: "com.apple.Lock-Screen-Settings.extension", searchNames: ["screen saver"]),
        .init("Privacy & Security", pane: "com.apple.settings.PrivacySecurity.extension",
              searchNames: ["permissions", "filevault"]),
        .init("Touch ID & Password", pane: "com.apple.Touch-ID-Settings.extension", searchNames: ["fingerprint"]),
        .init("Users & Groups", pane: "com.apple.Users-Groups-Settings.extension"),
        .init("Game Center", pane: "com.apple.Game-Center-Settings.extension"),
        .init("iCloud", pane: "com.apple.systempreferences.AppleIDSettings*icloud", searchNames: ["apple account"]),
        .init("Internet Accounts", pane: "com.apple.Internet-Accounts-Settings.extension"),
        .init("Wallet & Apple Pay", pane: "com.apple.WalletSettingsExtension", searchNames: ["apple pay"]),
        .init("Keyboard", pane: "com.apple.Keyboard-Settings.extension",
              searchNames: ["keyboard shortcuts", "input sources", "dictation"]),
        .init("Trackpad", pane: "com.apple.Trackpad-Settings.extension", searchNames: ["gestures"]),
        .init("Printers & Scanners", pane: "com.apple.Print-Scan-Settings.extension", searchNames: ["printer", "scanner"]),
    ]
}
