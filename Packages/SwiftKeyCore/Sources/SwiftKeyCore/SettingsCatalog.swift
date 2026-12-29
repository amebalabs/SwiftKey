import BobukCore
import Foundation

public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case general, appearance, search
    case editor, quicklinks, microApps, snippets
    case clipbawd, windows, schedule, emojja, chatta
    case advanced, about

    public enum Group: String, CaseIterable, Sendable {
        case launcher = "Launcher"
        case library = "Menus & Actions"
        case features = "Features"
        case app = "SwiftKey"
        public var pages: [SettingsPage] { SettingsPage.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .general, .appearance, .search: .launcher
        case .editor, .quicklinks, .microApps, .snippets: .library
        case .clipbawd, .windows, .schedule, .emojja, .chatta: .features
        case .advanced, .about: .app
        }
    }
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance & Sound"
        case .search: "Search"
        case .editor: "Menu Editor"
        case .snippets: "Snippets"
        case .about: "About & Updates"
        case .quicklinks: "Quicklinks"
        case .windows: "Windows"
        case .schedule: "My Schedule"
        case .clipbawd: "Clipboard History"
        case .chatta: "Chat"
        case .emojja: "Emoji & Symbols"
        case .microApps: "Micro-apps"
        case .advanced: "Configuration"
        }
    }
    public var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .search: "magnifyingglass"
        case .editor: "list.bullet.indent"
        case .snippets: "doc.on.doc"
        case .about: "info"
        case .quicklinks: "link"
        case .windows: "rectangle.split.2x1"
        case .schedule: "calendar"
        case .clipbawd: "list.clipboard"
        case .chatta: "bubble.left.and.bubble.right.fill"
        case .emojja: "face.smiling"
        case .microApps: "square.stack.3d.up"
        case .advanced: "externaldrive.fill"
        }
    }
}

/// Search points to real sections, rather than matching only category names.
public struct SettingsSearchItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let page: SettingsPage
    public let title: String
    public let keywords: String
}

public enum SettingsCatalog {
    public static let items: [SettingsSearchItem] = [
        .init(id: "menu", page: .general, title: "Menu shortcut and timing", keywords: "leader key hotkey hot key trigger hold delay reset menu show"),
        .init(id: "accessibility", page: .general, title: "Accessibility", keywords: "permissions access trust"),
        .init(id: "overlay", page: .appearance, title: "Menu overlay", keywords: "style horizontal layout screen display monitor panel notch toast"),
        .init(id: "search-key", page: .search, title: "Search shortcut", keywords: "hotkey hot key double press tap interval"),
        .init(id: "calculator", page: .search, title: "Calculator and conversions", keywords: "math units number bases dates converter"),
        .init(id: "ranking", page: .search, title: "App ranking", keywords: "switching running apps history usage"),
        .init(id: "folders", page: .search, title: "Files and folders", keywords: "desktop documents downloads icloud drive spotlight access keyboard layout"),
        .init(id: "editor", page: .editor, title: "Edit the main menu", keywords: "config editor yaml file bindings import save commands shortcuts quick menu sequence record group application key url open direct hotkey conflict list tree"),
        .init(id: "snippets", page: .snippets, title: "Snippets gallery", keywords: "community shared install snippets"),
        .init(id: "updates", page: .about, title: "Software updates", keywords: "version beta automatic check release"),
        .init(id: "about", page: .about, title: "About SwiftKey", keywords: "contact website support"),
        .init(id: "window-layouts", page: .windows, title: "Saved window layouts", keywords: "arrangement restore displays profile"),
        .init(id: "appearance", page: .appearance, title: "Panel appearance", keywords: "panel header selecta text size scale font bigger larger smaller zoom"),
        .init(id: "system", page: .general, title: "Startup and menu bar", keywords: "launch at login menu bar icon system"),
        .init(id: "sound", page: .appearance, title: "Sound and volume", keywords: "ting audio mute play wake output bluetooth airpods headphones late delay"),
        .init(id: "activation", page: .general, title: "Additional shortcuts", keywords: "activation second alternate unknown shake close shortcut hotkey app toggle hide"),
        .init(id: "extended-keys", page: .general, title: "Extended key capture (HID)", keywords: "stop again undo cut copy paste find f21 f22 f23 f24 hid input monitoring karabiner special extra keyboard keys"),
        .init(id: "emojja", page: .emojja, title: "Emoji & Symbols", keywords: "emojja emoji emojis symbols smiley picker skin tone hotkey characters"),
        .init(id: "launcha", page: .search, title: "Search sources", keywords: "launcha windows window titles fuzzy system settings preferences panes wifi bluetooth shortcuts automation"),
        .init(id: "launcha-ignore", page: .search, title: "Ignored files", keywords: "launcha file search ignore exclude skip hide patterns glob node_modules pycache gitignore global excludesfile git repository folders"),
        .init(id: "quicklinks", page: .quicklinks, title: "Quicklinks", keywords: "link url bookmark deeplink deep link file folder alias open with browser app hotkey shortcut launcha search"),
        .init(id: "windows", page: .windows, title: "Window management", keywords: "window resize move half quarter third two thirds maximize height width center restore display monitor screen hotkey shortcut gap tile respect stage manager recent apps strip layout layouts profile save restore arrangement"),
        .init(id: "window-switch", page: .windows, title: "Switch Window", keywords: "switch window windows open list search find raise focus minimized spaces hotkey shortcut accessibility"),
        .init(id: "schedule-access", page: .schedule, title: "My Schedule calendars", keywords: "calendar events agenda availability free busy daily plan today upcoming permission access select"),
        .init(id: "schedule-hotkey", page: .schedule, title: "My Schedule hotkey", keywords: "schedule calendar agenda open global hotkey shortcut key"),
        .init(id: "schedule-selecta", page: .schedule, title: "Now and Next in the main menu",
              keywords: "schedule calendar leader meeting join open shortcut hotkey record show hide event titles privacy " +
                  "position top bottom target keep current visible duration percentage"),
        .init(id: "schedule-servers", page: .schedule, title: "Meeting servers", keywords: "schedule calendar meeting self-hosted custom server host domain conference jitsi trueconf zoom webex teams"),
        .init(id: "clipbawd", page: .clipbawd, title: "Clipboard and hotkey", keywords: "clipbawd enable recording copy paste plain text rich formatting image video markdown"),
        .init(id: "storage", page: .clipbawd, title: "Clipboard history storage", keywords: "persistent persistence disk memory count size megabytes mib mb days age retention clear limit"),
        .init(id: "privacy", page: .clipbawd, title: "Clipboard privacy and exclusions", keywords: "never keep apps prefixes passwords private windows incognito browser automation permission"),
        .init(id: "links", page: .clipbawd, title: "Link previews", keywords: "clipboard clipbawd fetch titles icons images network"),
        .init(id: "chatta", page: .chatta, title: "Chat and agents", keywords: "chatta ai agent chat acp antigravity codex claude pi kimi gemini opencode model effort hotkey idle timeout sandbox tools web search configure text size font zoom scale bigger smaller send return enter key"),
        .init(id: "micro-apps", page: .microApps, title: "Micro-app library", keywords: "gallery install folder yaml errors broken reload"),
        .init(id: "authoring", page: .microApps, title: "Copy agent prompt", keywords: "coding agent configure chat create authoring"),
        .init(id: "micro-permissions", page: .microApps, title: "Micro-app permissions", keywords: "accessibility automation"),
        .init(id: "micro-limits", page: .microApps, title: "Result panel and limits", keywords: "timeout max width text font size delay"),
        .init(id: "config", page: .advanced, title: "Launcher preferences file", keywords: "json path location finder editor reload ting_config"),
        .init(id: "backup", page: .advanced, title: "Import and export", keywords: "backup configuration json restore"),
    ]

    public static func search(_ query: String) -> [SettingsSearchItem] {
        let words = NameMatcher.words(in: NameMatcher.fold(query))
        guard !words.isEmpty else { return items }
        let matches = items.filter { item in
            let haystack = NameMatcher.fold("\(item.title) \(item.page.title) \(item.keywords)")
            return words.allSatisfy { haystack.contains($0) }
        }
        // Put a matching section title before a passing mention in another page's keywords.
        let named = matches.filter { item in
            let title = NameMatcher.fold(item.title)
            return words.allSatisfy { title.contains($0) }
        }
        return named + matches.filter { !named.contains($0) }
    }
}
