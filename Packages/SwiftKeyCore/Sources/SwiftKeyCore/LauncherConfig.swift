import BobukCore
import Foundation

/// A SwiftKey window a binding can open.
public enum TingPanel: String, Equatable, Sendable, Codable, CaseIterable {
    case launcha, clipbawd, schedule, chatta, emojja
    /// Switch Window: search and switch the open windows. An older SwiftKey keeps it as unsupported.
    case windows
}

/// One binding: a key and what it does.
public struct PanelItem: Equatable, Sendable, Codable {
    public enum Action: Equatable, Sendable {
        case group([PanelItem])
        /// Bundle identifier, e.g. "com.apple.Safari", or the path of an app that has none,
        /// e.g. "~/Applications/Some App.app" (see `PanelItem.appPath`).
        case app(String)
        /// Absolute URL string, e.g. "https://github.com".
        case url(String)
        /// A micro-app id, e.g. "format-json". The micro-app does not have to be loaded.
        case micro(String)
        /// A SwiftKey window: launcha, clipbawd, schedule, chatta, emojja or windows (Switch Window).
        case open(TingPanel)
        /// Move or resize the focused macOS window.
        case window(WindowCommand)
        /// Restore the saved window layout with this name (`WindowLayout`). An older SwiftKey keeps
        /// it as unsupported.
        case layout(String)
        /// An action this SwiftKey does not know, such as a window command or a panel from a newer
        /// SwiftKey: `field` is its JSON key, `value` its text. It does not run, and is saved unchanged.
        case unsupported(field: String, value: String)
    }

    /// A `BobukCore.SequenceKey` name.
    public var key: String
    public var label: String
    public var action: Action

    public init(key: String, label: String, action: Action) {
        self.key = key
        self.label = label
        self.action = action
    }

    public static func group(_ key: String, _ label: String, _ items: [PanelItem]) -> PanelItem { PanelItem(key: key, label: label, action: .group(items)) }
    public static func app(_ key: String, _ label: String, _ bundleID: String) -> PanelItem { PanelItem(key: key, label: label, action: .app(bundleID)) }

    /// The expanded path of an `app` target written as a path ("/…" or "~/…"): an app without a
    /// bundle identifier, such as an AppleScript applet (#77). Nil for a bundle identifier,
    /// which never starts with "/" or "~".
    public static func appPath(_ target: String) -> String? {
        guard target.hasPrefix("/") || target.hasPrefix("~") else { return nil }
        return (target as NSString).expandingTildeInPath
    }
    public static func url(_ key: String, _ label: String, _ url: String) -> PanelItem { PanelItem(key: key, label: label, action: .url(url)) }
    public static func micro(_ key: String, _ label: String, _ id: String) -> PanelItem { PanelItem(key: key, label: label, action: .micro(id)) }
    public static func open(_ key: String, _ label: String, _ panel: TingPanel) -> PanelItem { PanelItem(key: key, label: label, action: .open(panel)) }
    public static func window(_ key: String, _ label: String, _ command: WindowCommand) -> PanelItem {
        PanelItem(key: key, label: label, action: .window(command))
    }
    public static func layout(_ key: String, _ label: String, _ name: String) -> PanelItem {
        PanelItem(key: key, label: label, action: .layout(name))
    }

    public var isGroup: Bool {
        if case .group = action { return true }
        return false
    }
    /// Children of a group; nil for an action.
    public var children: [PanelItem]? {
        if case .group(let items) = action { return items }
        return nil
    }

    // JSON: {"key": "a", "label": "Apps", "items": [...]} | {..., "app": "com.x"} | {..., "url": "https://..."}
    // | {..., "micro": "format-json"} | {..., "open": "clipbawd"} | {..., "window": "left-half"}
    // | {..., "layout": "work-laptop"}.
    // Decoding: exactly one of "items"/"app"/"url"/"micro"/"open"/"window"/"layout" must be present; "key" is normalized with
    // BobukCore.SequenceKey.normalize ("A" → "a"); an invalid key or a wrong number of action fields throws
    // DecodingError.dataCorrupted. "label" is optional and defaults to "".
    // Unknown fields are ignored, except that an item without a known action field keeps its one
    // other text field as an `unsupported` action, as does an unknown "open" or "window" value: a
    // config from a newer SwiftKey still loads, and saving keeps those bindings (#68).
    // Encoding writes "key", "label" and exactly one action field.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ItemCodingKeys.self)
        let rawKey = try container.decode(String.self, forKey: .key)
        guard let key = BobukCore.SequenceKey.normalize(rawKey) else {
            throw DecodingError.dataCorruptedError(forKey: .key, in: container,
                                                   debugDescription: "Invalid key \"\(rawKey)\". Use any key but Esc, Delete and the arrows: a letter, a digit, a sign such as [ or /, space, return, tab, f1...f24 or stop.")
        }
        let items = try container.decodeIfPresent([PanelItem].self, forKey: .items)
        let app = try container.decodeIfPresent(String.self, forKey: .app)
        let url = try container.decodeIfPresent(String.self, forKey: .url)
        let micro = try container.decodeIfPresent(String.self, forKey: .micro)
        let open = try container.decodeIfPresent(String.self, forKey: .open).map { value in
            TingPanel(rawValue: value).map(Action.open) ?? .unsupported(field: "open", value: value)
        }
        let window = try container.decodeIfPresent(String.self, forKey: .window).map { value in
            WindowCommand(rawValue: value).map(Action.window) ?? .unsupported(field: "window", value: value)
        }
        let layout = try container.decodeIfPresent(String.self, forKey: .layout)
        var actions: [Action] = [items.map(Action.group), app.map(Action.app), url.map(Action.url), micro.map(Action.micro),
                                 open, window, layout.map(Action.layout)]
            .compactMap { $0 }
        if actions.isEmpty, let other = try Self.unknownAction(in: decoder) { actions = [other] }
        guard actions.count == 1, let action = actions.first else {
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: container.codingPath,
                debugDescription: "Binding \"\(rawKey)\" needs exactly one of \"items\", \"app\", \"url\", \"micro\", \"open\", \"window\" or \"layout\"."))
        }
        self.key = key
        self.label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        self.action = action
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: ItemCodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(label, forKey: .label)
        switch action {
        case .group(let items): try container.encode(items, forKey: .items)
        case .app(let bundleID): try container.encode(bundleID, forKey: .app)
        case .url(let url): try container.encode(url, forKey: .url)
        case .micro(let id): try container.encode(id, forKey: .micro)
        case .open(let panel): try container.encode(panel, forKey: .open)
        case .window(let command): try container.encode(command, forKey: .window)
        case .layout(let name): try container.encode(name, forKey: .layout)
        case .unsupported(let field, let value):
            var other = encoder.container(keyedBy: AnyItemKey.self)
            try other.encode(value, forKey: AnyItemKey(field))
        }
    }

    /// The one text field of an item that has no known action field: an action of a newer SwiftKey.
    /// Nil when there is none or more than one.
    private static func unknownAction(in decoder: Decoder) throws -> Action? {
        let container = try decoder.container(keyedBy: AnyItemKey.self)
        let known = Set(["key", "label"])
        let fields = container.allKeys.filter { !known.contains($0.stringValue) }
        guard fields.count == 1, let field = fields.first,
              let value = try? container.decode(String.self, forKey: field) else { return nil }
        return .unsupported(field: field.stringValue, value: value)
    }

    private enum ItemCodingKeys: String, CodingKey {
        case key, label, items, app, url, micro, open, window, layout
    }

    private struct AnyItemKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

public enum UnknownKeyBehavior: String, Codable, Sendable, CaseIterable {
    case shake, close
}

public enum Appearance: String, Codable, Sendable, CaseIterable {
    case system, light, dark
}

/// Where launcha ranks apps that are already running, when `LaunchaSettings.appSwitching` is on.
public enum RunningAppsOrder: String, Codable, Sendable, CaseIterable {
    /// Running apps first within each match group.
    case higher
    /// Running apps last within each match group: launcha is mostly for apps that are not open.
    case lower
    /// No preference (default).
    case any
}

/// Launcha settings: the name search panel.
/// JSON: {"hotkey": Hotkey string or null, "doubleTap": Bool, "doubleTapWindow": seconds, "calculator": Bool,
///       "converter": Bool, "appSwitching": Bool, "runningApps": "higher" | "lower" | "any",
///       "ignore": [gitignore line], "respectGitignore": Bool, "fileLayoutSwap": Bool, "windows": Bool, ...}.
/// Every key is optional when decoding; a missing key takes the default below.
public struct LaunchaSettings: Equatable, Sendable, Codable {
    /// Allowed range of `doubleTapWindow`. Decoding clamps to it.
    public static let doubleTapWindowRange: ClosedRange<Double> = 0.1...1.0

    /// Separate global hotkey for launcha. nil (default) means no separate hotkey.
    public var hotkey: Hotkey? = nil
    /// A double tap of the leader opens Search. On by default.
    public var doubleTap: Bool = true
    /// Maximum seconds between the two leader presses of a double tap.
    public var doubleTapWindow: Double = 0.3
    /// A query of digits and an operator shows its value first. On by default.
    public var calculator: Bool = true
    /// A conversion such as `5 yd to m`, `255 to hex` or `now + 2 days` shows its value first. On by default.
    public var converter: Bool = true
    /// Rank apps also by how often you switch to them outside launcha. Off by default: SwiftKey then
    /// keeps a local record of the apps you bring to the front.
    public var appSwitching: Bool = false
    /// Where running apps go in the results. Used only with `appSwitching`. An unknown value reads as `.any`.
    public var runningApps: RunningAppsOrder = .any
    /// Files and folders that file search leaves out: the lines of a .gitignore in the home folder
    /// (see `LaunchaIgnorePatterns`), kept as written, comments included. Empty by default.
    public var ignore: [String] = []
    /// File search also leaves out what Git ignores in repositories: their .gitignore files,
    /// .git/info/exclude and the global gitignore (`core.excludesFile`). Off by default.
    public var respectGitignore: Bool = false
    /// File search also finds names typed on the other keyboard layout (Russian or Ukrainian ↔ US),
    /// as app search does. Off by default: each search takes ~40 ms longer per extra layout.
    public var fileLayoutSwap: Bool = false
    /// Lists the basic System Settings panes, such as Wi-Fi or Sound. Off by default.
    public var systemSettings: Bool = false
    /// Lists the shortcuts of the Shortcuts app and runs them. Off by default: listing starts
    /// `shortcuts list` on every launcha open.
    public var shortcuts: Bool = false
    /// Lists open windows whose title or app matches the query, below the apps. Off by default and
    /// needs Accessibility, and without it launcha never reads windows.
    public var windows: Bool = false

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case hotkey, doubleTap, doubleTapWindow, calculator, converter, appSwitching, runningApps, ignore, respectGitignore, fileLayoutSwap, systemSettings, shortcuts, windows
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = LaunchaSettings()
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
        doubleTap = try container.decodeIfPresent(Bool.self, forKey: .doubleTap) ?? defaults.doubleTap
        let window = try container.decodeIfPresent(Double.self, forKey: .doubleTapWindow) ?? defaults.doubleTapWindow
        let range = LaunchaSettings.doubleTapWindowRange
        doubleTapWindow = min(max(window, range.lowerBound), range.upperBound)
        calculator = try container.decodeIfPresent(Bool.self, forKey: .calculator) ?? defaults.calculator
        converter = try container.decodeIfPresent(Bool.self, forKey: .converter) ?? defaults.converter
        appSwitching = try container.decodeIfPresent(Bool.self, forKey: .appSwitching) ?? defaults.appSwitching
        runningApps = (try? container.decodeIfPresent(String.self, forKey: .runningApps))
            .flatMap { $0.flatMap(RunningAppsOrder.init(rawValue:)) } ?? defaults.runningApps
        ignore = try container.decodeIfPresent([String].self, forKey: .ignore) ?? defaults.ignore
        respectGitignore = try container.decodeIfPresent(Bool.self, forKey: .respectGitignore) ?? defaults.respectGitignore
        fileLayoutSwap = try container.decodeIfPresent(Bool.self, forKey: .fileLayoutSwap) ?? defaults.fileLayoutSwap
        systemSettings = try container.decodeIfPresent(Bool.self, forKey: .systemSettings) ?? defaults.systemSettings
        shortcuts = try container.decodeIfPresent(Bool.self, forKey: .shortcuts) ?? defaults.shortcuts
        windows = try container.decodeIfPresent(Bool.self, forKey: .windows) ?? defaults.windows
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let hotkey {
            try container.encode(hotkey, forKey: .hotkey)
        } else {
            try container.encodeNil(forKey: .hotkey)
        }
        try container.encode(doubleTap, forKey: .doubleTap)
        try container.encode(doubleTapWindow, forKey: .doubleTapWindow)
        try container.encode(calculator, forKey: .calculator)
        try container.encode(converter, forKey: .converter)
        try container.encode(appSwitching, forKey: .appSwitching)
        try container.encode(runningApps, forKey: .runningApps)
        try container.encode(ignore, forKey: .ignore)
        try container.encode(respectGitignore, forKey: .respectGitignore)
        try container.encode(fileLayoutSwap, forKey: .fileLayoutSwap)
        try container.encode(systemSettings, forKey: .systemSettings)
        try container.encode(shortcuts, forKey: .shortcuts)
        try container.encode(windows, forKey: .windows)
    }
}

/// Micro-apps settings: maximum allowed run timeout and result panel layout.
/// JSON: {"maxTimeout": seconds, "resultWidth": points, "resultTextSize": points, "runningPanelDelay": milliseconds}.
/// Every key is optional when decoding; a missing key takes the default below.
public struct MicroAppsSettings: Equatable, Sendable, Codable {
    /// Default maximum `timeout` a micro-app file may ask for, in seconds.
    public static let defaultMaxTimeout = MicroAppChecker.maxTimeLimit
    /// Allowed range of `maxTimeout`. Decoding clamps to it.
    public static let maxTimeoutRange: ClosedRange<Int> = 60...86_400

    /// Default width of the micro-app result card, in points.
    public static let defaultResultWidth = 580
    /// Allowed range of `resultWidth`. Decoding clamps to it.
    public static let resultWidthRange: ClosedRange<Int> = 480...1200

    /// Default body text size of the micro-app result panel, in points.
    public static let defaultResultTextSize = 13
    /// Allowed range of `resultTextSize`. Decoding clamps to it.
    public static let resultTextSizeRange: ClosedRange<Int> = 11...24

    /// Default time a run works with no panel before its working card shows, in milliseconds.
    public static let defaultRunningPanelDelay = 0
    /// Allowed range of `runningPanelDelay`. Decoding clamps to it.
    public static let runningPanelDelayRange: ClosedRange<Int> = 0...2000

    /// Longest `timeout` a micro-app file may ask for, in seconds. A micro-app still defaults to
    /// 60s and may set any whole number of seconds from 1 up to this limit.
    public var maxTimeout: Int = defaultMaxTimeout
    /// Width of the micro-app result card, in points.
    public var resultWidth: Int = defaultResultWidth
    /// Body text size in the micro-app result panel, in points.
    public var resultTextSize: Int = defaultResultTextSize
    /// How long a run works with no panel before its working card shows, in milliseconds. A run
    /// that asks or finishes sooner goes straight to its question or result.
    public var runningPanelDelay: Int = defaultRunningPanelDelay

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case maxTimeout, resultWidth, resultTextSize, runningPanelDelay
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = MicroAppsSettings()
        let timeout = try container.decodeIfPresent(Int.self, forKey: .maxTimeout) ?? defaults.maxTimeout
        maxTimeout = min(max(timeout, Self.maxTimeoutRange.lowerBound), Self.maxTimeoutRange.upperBound)
        let width = try container.decodeIfPresent(Int.self, forKey: .resultWidth) ?? defaults.resultWidth
        resultWidth = min(max(width, Self.resultWidthRange.lowerBound), Self.resultWidthRange.upperBound)
        let textSize = try container.decodeIfPresent(Int.self, forKey: .resultTextSize) ?? defaults.resultTextSize
        resultTextSize = min(max(textSize, Self.resultTextSizeRange.lowerBound), Self.resultTextSizeRange.upperBound)
        let delay = try container.decodeIfPresent(Int.self, forKey: .runningPanelDelay) ?? defaults.runningPanelDelay
        runningPanelDelay = min(max(delay, Self.runningPanelDelayRange.lowerBound), Self.runningPanelDelayRange.upperBound)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(maxTimeout, forKey: .maxTimeout)
        try container.encode(resultWidth, forKey: .resultWidth)
        try container.encode(resultTextSize, forKey: .resultTextSize)
        try container.encode(runningPanelDelay, forKey: .runningPanelDelay)
    }
}

/// Chatta settings: AI agent chat window and defaults for `chatta:` micro-app steps.
/// JSON: {"hotkey": Hotkey string or null, "agent": preset id or null, "model": String or null,
///        "effort": String or null, "idleTimeoutMinutes": Int (0 = never), "allowTools": Bool}.
/// Every key is optional when decoding; a missing key takes the default below.
public struct ChattaSettings: Equatable, Sendable, Codable {
    public enum ChatProvider: String, Sendable, Codable {
        case acp
        case openAICompatible
    }

    public struct OpenAICompatible: Equatable, Sendable, Codable {
        public var baseURL: String
        public var model: String

        public init(baseURL: String, model: String) {
            self.baseURL = baseURL
            self.model = model
        }
    }

    /// Provider for the window's Chat mode. Configure SwiftKey and micro-apps use ACP.
    public var chatProvider: ChatProvider = .acp
    public var openAICompatible: OpenAICompatible?

    /// Default inactivity minutes before closing an idle agent subprocess.
    public static let defaultIdleTimeoutMinutes = 15
    /// Allowed range of `idleTimeoutMinutes` (0 disables idle disconnect). Decoding clamps to it.
    public static let idleTimeoutMinutesRange: ClosedRange<Int> = 0...240
    /// Allowed reasoning effort levels for ACP agents.
    public static let effortChoices = ["low", "medium", "high", "xhigh", "max"]

    /// Separate global hotkey for Chatta. nil (default) means no separate hotkey.
    public var hotkey: Hotkey? = nil
    /// Preferred ACP agent preset id (e.g. "antigravity", "codex", "claude"). nil auto-detects.
    public var agent: String? = nil
    /// Optional default model ID or name substring pre-selected on connect and in `chatta:` steps.
    public var model: String? = nil
    /// Optional default reasoning effort ("low", "medium", "high", "xhigh", "max").
    public var effort: String? = nil
    /// Minutes of inactivity in `.ready` state before closing the agent subprocess (0 = never).
    public var idleTimeoutMinutes: Int = defaultIdleTimeoutMinutes
    /// Allow built-in agent tools (such as web search) in Chatta's Chat mode. Off by default.
    public var allowTools: Bool = false
    /// Size of the chat text, 1 = 100% (`ChatTextScale.range`). ⌘+ / ⌘− / ⌘0 in the window change it.
    public var textScale: Double = ChatTextScale.standard
    /// The key that sends from the composer: ⌘↩ (default) or ↩.
    public var sendKey: ChatSendKey = .commandReturn

    public var idleTimeout: Duration? {
        idleTimeoutMinutes > 0 ? .seconds(idleTimeoutMinutes * 60) : nil
    }

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case hotkey, agent, model, effort, idleTimeoutMinutes, allowTools, textScale, sendKey
        case chatProvider, openAICompatible
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ChattaSettings()
        chatProvider = try container.decodeIfPresent(String.self, forKey: .chatProvider)
            .flatMap(ChatProvider.init(rawValue:)) ?? defaults.chatProvider
        openAICompatible = try container.decodeIfPresent(OpenAICompatible.self, forKey: .openAICompatible)
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
        let rawAgent = try container.decodeIfPresent(String.self, forKey: .agent)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        agent = rawAgent.flatMap { $0.isEmpty ? nil : $0 }
        let rawModel = try container.decodeIfPresent(String.self, forKey: .model)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        model = rawModel.flatMap { $0.isEmpty ? nil : $0 }
        let rawEffort = try container.decodeIfPresent(String.self, forKey: .effort)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        effort = rawEffort.flatMap { Self.effortChoices.contains($0) ? $0 : nil }
        let minutes = try container.decodeIfPresent(Int.self, forKey: .idleTimeoutMinutes) ?? defaults.idleTimeoutMinutes
        idleTimeoutMinutes = min(max(minutes, Self.idleTimeoutMinutesRange.lowerBound), Self.idleTimeoutMinutesRange.upperBound)
        allowTools = try container.decodeIfPresent(Bool.self, forKey: .allowTools) ?? defaults.allowTools
        textScale = ChatTextScale.clamped(try container.decodeIfPresent(Double.self, forKey: .textScale) ?? defaults.textScale)
        // An unknown key name keeps the default instead of rejecting the whole file.
        let rawSendKey = try container.decodeIfPresent(String.self, forKey: .sendKey)
        sendKey = rawSendKey.flatMap(ChatSendKey.init(rawValue:)) ?? defaults.sendKey
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let hotkey {
            try container.encode(hotkey, forKey: .hotkey)
        } else {
            try container.encodeNil(forKey: .hotkey)
        }
        try container.encodeIfPresent(agent, forKey: .agent)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(effort, forKey: .effort)
        try container.encode(idleTimeoutMinutes, forKey: .idleTimeoutMinutes)
        try container.encode(allowTools, forKey: .allowTools)
        try container.encode(textScale, forKey: .textScale)
        try container.encode(sendKey, forKey: .sendKey)
        if chatProvider != .acp { try container.encode(chatProvider, forKey: .chatProvider) }
        try container.encodeIfPresent(openAICompatible, forKey: .openAICompatible)
    }
}

/// Switch Window settings: the list of open windows.
/// JSON: {"hotkey": Hotkey string or null}. Every key is optional; a missing key takes the default.
public struct WindowSwitchSettings: Equatable, Sendable, Codable {
    /// Global hotkey that opens Switch Window. nil (default) means none.
    public var hotkey: Hotkey? = nil

    public init() {}

    private enum CodingKeys: String, CodingKey { case hotkey }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let hotkey {
            try container.encode(hotkey, forKey: .hotkey)
        } else {
            try container.encodeNil(forKey: .hotkey)
        }
    }
}

/// Emojja settings: the emoji and symbols picker.
/// JSON: {"hotkey": Hotkey string or null, "skinTone": "none", "light", "medium-light", "medium",
///        "medium-dark" or "dark"}. Every key is optional; a missing or unknown value takes the default.
public struct EmojjaSettings: Equatable, Sendable, Codable {
    /// Global hotkey that opens Emojja. nil (default) means none.
    public var hotkey: Hotkey? = nil
    /// The skin tone of emoji that have one.
    public var skinTone: EmojjaSkinTone = .none

    public init() {}

    private enum CodingKeys: String, CodingKey { case hotkey, skinTone }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
        let tone = try container.decodeIfPresent(String.self, forKey: .skinTone)
        skinTone = tone.flatMap(EmojjaSkinTone.init(rawValue:)) ?? .none
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let hotkey {
            try container.encode(hotkey, forKey: .hotkey)
        } else {
            try container.encodeNil(forKey: .hotkey)
        }
        try container.encode(skinTone, forKey: .skinTone)
    }
}

public enum ScheduleShortcutAction: String, Equatable, Sendable, CaseIterable {
    case openEvent, joinMeeting

    public var title: String { self == .openEvent ? "Open event" : "Join meeting" }
}

public enum ScheduleShortcutRules {
    public static func defaultShortcut(for action: ScheduleShortcutAction) -> Hotkey {
        switch action {
        case .openEvent: .combo(keyCode: VirtualKey.returnKey, modifiers: .command)
        case .joinMeeting: .combo(keyCode: VirtualKey.returnKey, modifiers: [])
        }
    }

    public static func canonical(_ hotkey: Hotkey) -> Hotkey {
        guard case .combo(let keyCode, let modifiers) = hotkey, keyCode == VirtualKey.keypadEnter else { return hotkey }
        return .combo(keyCode: VirtualKey.returnKey, modifiers: modifiers)
    }

    public static func problem(for hotkey: Hotkey, action: ScheduleShortcutAction,
                               settings: ScheduleSettings) -> String? {
        let hotkey = canonical(hotkey)
        if hotkey.isValid, case .combo(let keyCode, let modifiers) = hotkey, !isReturn(keyCode),
           modifiers.isDisjoint(with: [.command, .control]) {
            // The menu reads such a key as a binding key: it would hide the binding while an event is selected.
            return "Use ⌘ or ⌃ with \(hotkey.display): without them it is a key of your bindings."
        }
        guard isAllowed(hotkey) else { return "That shortcut is reserved by the main menu." }
        let other: ScheduleShortcutAction = action == .openEvent ? .joinMeeting : .openEvent
        if hotkey == shortcut(for: other, in: settings) {
            return "\(hotkey.display) is already used to \(other.title.lowercased())."
        }
        return nil
    }

    public static func problem(for hotkey: Hotkey, action: ScheduleShortcutAction, in config: LauncherConfig) -> String? {
        let hotkey = canonical(hotkey)
        if let problem = problem(for: hotkey, action: action, settings: config.schedule) { return problem }
        if let owner = LauncherHotkey.owner(of: hotkey, in: config) { return owner.conflict(for: hotkey) }
        if let micro = config.microHotkeys.first(where: { $0.hotkey == hotkey }) {
            return "\(hotkey.display) already starts \(micro.micro)."
        }
        if let window = config.windowManagement.shortcuts.first(where: { $0.hotkey == hotkey }) {
            return "\(hotkey.display) already runs \(window.command.title)."
        }
        if let layout = WindowLayoutRules.owner(of: hotkey, in: config) {
            return "\(hotkey.display) already restores layout \(layout.name)."
        }
        if let app = config.appHotkeys.first(where: { $0.hotkey == hotkey }) {
            return "\(hotkey.display) already opens \(app.name)."
        }
        return nil
    }

    private static func isReturn(_ keyCode: UInt16) -> Bool {
        keyCode == VirtualKey.returnKey || keyCode == VirtualKey.keypadEnter
    }

    public static func shortcut(for action: ScheduleShortcutAction, in settings: ScheduleSettings) -> Hotkey {
        action == .openEvent ? settings.openShortcut : settings.joinShortcut
    }

    public static func normalized(_ hotkey: Hotkey, for action: ScheduleShortcutAction) -> Hotkey {
        let hotkey = canonical(hotkey)
        return isAllowed(hotkey) ? hotkey : defaultShortcut(for: action)
    }

    /// Return or Enter, alone or with modifiers, or a key with ⌘ or ⌃. Any other key, also with
    /// ⇧ or ⌥, is read as a binding key by the menu, so an event shortcut on it would hide a binding.
    private static func isAllowed(_ hotkey: Hotkey) -> Bool {
        guard hotkey.isValid, case .combo(let keyCode, let modifiers) = hotkey else { return false }
        guard isReturn(keyCode) || !modifiers.isDisjoint(with: [.command, .control]) else { return false }
        guard modifiers == .command else { return true }
        let protected = ["q", "w", ","].compactMap(KeyCodes.code(for:))
        return !protected.contains(keyCode) && keyCode != VirtualKey.up && keyCode != VirtualKey.down
    }
}

public enum SelectaSchedulePosition: String, Equatable, Sendable, Codable, CaseIterable {
    case top, bottom
}

/// How much of an event's duration the main menu shows the in-progress row for.
public enum SelectaCurrentEventPercent: Int, Equatable, Sendable, Codable, CaseIterable {
    case quarter = 25
    case half = 50
    case threeQuarters = 75
    case full = 100
}

public enum ScheduleOpenTarget: String, Equatable, Sendable, Codable, CaseIterable {
    case mySchedule = "ting"
    case calendar

    public var title: String {
        switch self {
        case .mySchedule: "My Schedule"
        case .calendar: "Calendar"
        }
    }
}

/// Schedule settings: nil `calendars` includes all current and future calendars; an array is an explicit selection.
/// `meetingHosts` lists custom or self-hosted server domains mapped to a meeting platform.
/// `hotkey` opens My Schedule directly; nil (default) means none.
public struct ScheduleSettings: Equatable, Sendable, Codable {
    private var calendarIDs: [String]?
    private var normalizedMeetingHosts: [ScheduleMeetingHost]

    public var calendars: [String]? {
        get { calendarIDs }
        set { calendarIDs = newValue.map(Self.normalized) }
    }

    public var meetingHosts: [ScheduleMeetingHost] {
        get { normalizedMeetingHosts }
        set { normalizedMeetingHosts = Self.normalizedHosts(newValue) }
    }

    public var showInSelecta: Bool
    public var hideEventTitles: Bool
    public var selectaPosition: SelectaSchedulePosition
    public var selectaCurrentPercent: SelectaCurrentEventPercent
    public var openTarget: ScheduleOpenTarget
    public var openShortcut: Hotkey
    public var joinShortcut: Hotkey
    /// Global hotkey that opens My Schedule. nil (default) means none.
    public var hotkey: Hotkey?

    public init(calendars: [String]? = nil, meetingHosts: [ScheduleMeetingHost] = [],
                showInSelecta: Bool = false, hideEventTitles: Bool = false,
                selectaPosition: SelectaSchedulePosition = .bottom, selectaCurrentPercent: SelectaCurrentEventPercent = .half,
                openTarget: ScheduleOpenTarget = .mySchedule,
                openShortcut: Hotkey = ScheduleShortcutRules.defaultShortcut(for: .openEvent),
                joinShortcut: Hotkey = ScheduleShortcutRules.defaultShortcut(for: .joinMeeting),
                hotkey: Hotkey? = nil) {
        self.hotkey = hotkey
        calendarIDs = calendars.map(Self.normalized)
        normalizedMeetingHosts = Self.normalizedHosts(meetingHosts)
        self.showInSelecta = showInSelecta
        self.hideEventTitles = hideEventTitles
        self.selectaPosition = selectaPosition
        self.selectaCurrentPercent = selectaCurrentPercent
        self.openTarget = openTarget
        self.openShortcut = ScheduleShortcutRules.normalized(openShortcut, for: .openEvent)
        self.joinShortcut = ScheduleShortcutRules.normalized(joinShortcut, for: .joinMeeting)
        if self.openShortcut == self.joinShortcut {
            self.joinShortcut = self.openShortcut == ScheduleShortcutRules.defaultShortcut(for: .joinMeeting)
                ? ScheduleShortcutRules.defaultShortcut(for: .openEvent)
                : ScheduleShortcutRules.defaultShortcut(for: .joinMeeting)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case calendars, meetingHosts, showInSelecta, hideEventTitles, selectaPosition, selectaCurrentPercent, openTarget, openShortcut, joinShortcut, hotkey
    }

    private struct LossyMeetingHost: Decodable {
        let value: ScheduleMeetingHost?
        init(from decoder: Decoder) throws {
            value = try? ScheduleMeetingHost(from: decoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedCalendarIDs: [String]?
        if container.contains(.calendars), !(try container.decodeNil(forKey: .calendars)) {
            decodedCalendarIDs = Self.normalized(try container.decode([String].self, forKey: .calendars))
        } else {
            decodedCalendarIDs = nil
        }
        let decodedHosts = (try? container.decode([LossyMeetingHost].self, forKey: .meetingHosts)) ?? []
        let showInSelecta = try container.decodeIfPresent(Bool.self, forKey: .showInSelecta) ?? false
        let hideEventTitles = try container.decodeIfPresent(Bool.self, forKey: .hideEventTitles) ?? false
        let selectaPosition = (try? container.decodeIfPresent(String.self, forKey: .selectaPosition))
            .flatMap { $0.flatMap(SelectaSchedulePosition.init(rawValue:)) } ?? .bottom
        let selectaCurrentPercent = (try? container.decode(SelectaCurrentEventPercent.self, forKey: .selectaCurrentPercent)) ?? .half
        let openTarget = (try? container.decodeIfPresent(String.self, forKey: .openTarget))
            .flatMap { $0.flatMap(ScheduleOpenTarget.init(rawValue:)) } ?? .mySchedule
        let openShortcut = try container.decodeIfPresent(Hotkey.self, forKey: .openShortcut)
            ?? ScheduleShortcutRules.defaultShortcut(for: .openEvent)
        let joinShortcut = try container.decodeIfPresent(Hotkey.self, forKey: .joinShortcut)
            ?? ScheduleShortcutRules.defaultShortcut(for: .joinMeeting)
        let hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
        self.init(calendars: decodedCalendarIDs, meetingHosts: decodedHosts.compactMap(\.value),
                  showInSelecta: showInSelecta, hideEventTitles: hideEventTitles,
                  selectaPosition: selectaPosition, selectaCurrentPercent: selectaCurrentPercent,
                  openTarget: openTarget, openShortcut: openShortcut, joinShortcut: joinShortcut, hotkey: hotkey)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let calendarIDs {
            try container.encode(calendarIDs, forKey: .calendars)
        } else {
            try container.encodeNil(forKey: .calendars)
        }
        if !normalizedMeetingHosts.isEmpty {
            try container.encode(normalizedMeetingHosts, forKey: .meetingHosts)
        }
        if showInSelecta { try container.encode(true, forKey: .showInSelecta) }
        if hideEventTitles { try container.encode(true, forKey: .hideEventTitles) }
        if selectaPosition != .bottom { try container.encode(selectaPosition.rawValue, forKey: .selectaPosition) }
        if selectaCurrentPercent != .half { try container.encode(selectaCurrentPercent, forKey: .selectaCurrentPercent) }
        if openTarget != .mySchedule { try container.encode(openTarget.rawValue, forKey: .openTarget) }
        if openShortcut != ScheduleShortcutRules.defaultShortcut(for: .openEvent) {
            try container.encode(openShortcut, forKey: .openShortcut)
        }
        if joinShortcut != ScheduleShortcutRules.defaultShortcut(for: .joinMeeting) {
            try container.encode(joinShortcut, forKey: .joinShortcut)
        }
        if let hotkey { try container.encode(hotkey, forKey: .hotkey) }
    }

    /// Normalizes a hostname, `*.domain` wildcard, or HTTP(S) URL to a lowercased host (preserving
    /// an explicit leading `*.`) without port, path, or trailing dots.
    public static func normalizeHost(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hasScheme = trimmed.contains("://")
        let candidate = hasScheme ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.user == nil, components.password == nil,
              let rawHost = components.host else { return nil }
        var host = rawHost.lowercased()
        let isWildcard = host.hasPrefix("*.")
        if isWildcard { host.removeFirst(2) }
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty,
              !host.hasPrefix("."),
              !host.contains(".."),
              !host.contains("*"),
              host.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !host.contains("/") else { return nil }
        return isWildcard ? "*.\(host)" : host
    }

    private static func normalized(_ ids: [String]) -> [String] { Array(Set(ids)).sorted() }
    private static func normalizedHosts(_ hosts: [ScheduleMeetingHost]) -> [ScheduleMeetingHost] {
        var byHost: [String: ScheduleMeetingPlatform] = [:]
        for entry in hosts { byHost[entry.host] = entry.platform }
        return byHost.sorted { $0.key < $1.key }
            .map { ScheduleMeetingHost(normalizedHost: $0.key, platform: $0.value) }
    }
}

/// The whole config file (`~/Library/Application Support/SwiftKey/config.json`).
/// JSON keys: "version", "leader" and "alternateLeader" (Hotkey strings or null), "showDelay", "unknownKey",
/// "appearance", "launchAtLogin", "showMenuBarIcon", "showPanelHeader", "textScale", "playSound", "extendedKeys",
/// "sound", "soundVolume", "wakeSoundOutput", "launcha" (`LaunchaSettings`), "clipbawd" (`ClipbawdSettings`),
/// "microApps" (`MicroAppsSettings`), "schedule" (`ScheduleSettings`), "chatta" (`ChattaSettings`),
/// "emojja" (`EmojjaSettings`), "windowSwitch" (`WindowSwitchSettings`), "windowManagement" (`WindowManagementSettings`, with its "layouts"), "appHotkeys", "appHotkeysToggle", "microHotkeys", "microIcons", "items".
/// Every key is optional when decoding; a missing key takes the default below.
public struct LauncherConfig: Equatable, Sendable, Codable {
    public static let currentVersion = 1

    public var version: Int = LauncherConfig.currentVersion
    /// There is no default leader: nil until the user records one.
    public var leader: Hotkey? = nil
    public var alternateLeader: Hotkey?

    /// Distinct configured leader keys, in settings order.
    public var leaders: [Hotkey] {
        [leader, alternateLeader == leader ? nil : alternateLeader].compactMap { $0 }
    }

    public var leaderDisplay: String { leaders.map(\.display).joined(separator: " or ") }

    /// Seconds before the menu becomes visible. Clamped to 0...2 when decoding.
    public var showDelay: Double = 0
    public var unknownKey: UnknownKeyBehavior = .shake
    /// Dark by default.
    public var appearance: Appearance = .system
    /// Theme preset and custom light/dark panel and accent colors (Amber by default).
    public var theme: ThemePaletteConfig = ThemePaletteConfig(preset: .amber)
    public var launchAtLogin: Bool = false
    public var showMenuBarIcon: Bool = true
    /// Show the title row above the Search panel.
    public var showPanelHeader: Bool = true
    /// Text size of selecta, launcha, Clipbawd and My Schedule, 0.8 to 2.0 (`ChatTextScale`); their width follows it.
    public var textScale: Double = ChatTextScale.standard
    public var playSound: Bool = false
    /// Extended key capture: read keys that macOS never reports (Stop, Again, Undo, F21…) straight
    /// from the keyboards through HID, so they can be leaders, hotkeys and menu keys. Needs Input
    /// Monitoring, so it is off by default.
    public var extendedKeys: Bool = false
    /// Name of a system sound without extension, e.g. "Glass". Played when `playSound` is on.
    public var sound: String = SystemSounds.defaultName
    /// Volume of `sound`, relative to the system output volume. Clamped to 0...1 when decoding.
    public var soundVolume: Double = 0.5
    /// Keep the audio output awake while selecta or launcha is open, so the ting is on time on a
    /// Bluetooth output (300-500 ms to wake). Off by default: it also wakes the output when nothing plays.
    public var wakeSoundOutput: Bool = false
    /// Launcha settings. Older files without "launcha" get the defaults.
    public var launcha: LaunchaSettings = LaunchaSettings()
    /// clipbawd settings. Older files without "clipbawd" get the defaults.
    public var clipbawd: ClipbawdSettings = ClipbawdSettings()
    /// Micro-apps settings. Older files without "microApps" get the defaults.
    public var microApps: MicroAppsSettings = MicroAppsSettings()
    /// My Schedule calendar selection. Older files without "schedule" show every calendar.
    public var schedule: ScheduleSettings = ScheduleSettings()
    /// Chatta settings. Older files without "chatta" get the defaults.
    public var chatta: ChattaSettings = ChattaSettings()
    /// Emojja settings. Older files without "emojja" get the defaults.
    public var emojja: EmojjaSettings = EmojjaSettings()
    /// Switch Window settings. Older files without "windowSwitch" get the defaults.
    public var windowSwitch: WindowSwitchSettings = WindowSwitchSettings()
    /// Focused-window commands, gaps and direct hotkeys. Older files get the defaults.
    public var windowManagement: WindowManagementSettings = WindowManagementSettings()
    /// Direct global shortcuts assigned from launcha; older files default to none.
    public var appHotkeys: [AppShortcut] = []
    /// An app shortcut pressed while its app is in front hides the app. Off by default: the
    /// shortcut only opens the app or brings it forward.
    public var appHotkeysToggle: Bool = false
    /// Direct global shortcuts that start micro-apps; written by hand, older files default to none.
    public var microHotkeys: [MicroShortcut] = []
    /// Micro-app id → icon (`MicroIcon` text), set in Settings; wins over the `icon` key of the file.
    public var microIcons: [String: String] = [:]
    /// Named links launcha finds by name or alias, with an optional app and hotkey. Older files have none.
    public var quicklinks: [Quicklink] = []
    /// Preserved for import from earlier releases. Only the YAML menu runs.
    public var items: [PanelItem] = []

    public init() {}

    private enum ConfigCodingKeys: String, CodingKey {
        case version, leader, alternateLeader, showDelay, unknownKey, appearance, theme
        case launchAtLogin, showMenuBarIcon, showPanelHeader, textScale, playSound, sound, soundVolume, wakeSoundOutput, extendedKeys
        case launcha, clipbawd, microApps, schedule, chatta, emojja, windowSwitch, windowManagement
        case appHotkeys, appHotkeysToggle, microHotkeys, microIcons, quicklinks, items
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ConfigCodingKeys.self)
        let defaults = LauncherConfig()
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? defaults.version
        leader = try container.decodeIfPresent(Hotkey.self, forKey: .leader)
        alternateLeader = try container.decodeIfPresent(Hotkey.self, forKey: .alternateLeader)
        let delay = try container.decodeIfPresent(Double.self, forKey: .showDelay) ?? defaults.showDelay
        showDelay = min(max(delay, 0), 2)
        unknownKey = try container.decodeIfPresent(UnknownKeyBehavior.self, forKey: .unknownKey) ?? defaults.unknownKey
        appearance = try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? defaults.appearance
        theme = try container.decodeIfPresent(ThemePaletteConfig.self, forKey: .theme) ?? defaults.theme
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        showMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? defaults.showMenuBarIcon
        showPanelHeader = try container.decodeIfPresent(Bool.self, forKey: .showPanelHeader) ?? defaults.showPanelHeader
        textScale = ChatTextScale.clamped(try container.decodeIfPresent(Double.self, forKey: .textScale) ?? defaults.textScale)
        playSound = try container.decodeIfPresent(Bool.self, forKey: .playSound) ?? defaults.playSound
        extendedKeys = try container.decodeIfPresent(Bool.self, forKey: .extendedKeys) ?? defaults.extendedKeys
        sound = try container.decodeIfPresent(String.self, forKey: .sound) ?? defaults.sound
        let volume = try container.decodeIfPresent(Double.self, forKey: .soundVolume) ?? defaults.soundVolume
        soundVolume = min(max(volume, 0), 1)
        wakeSoundOutput = try container.decodeIfPresent(Bool.self, forKey: .wakeSoundOutput) ?? defaults.wakeSoundOutput
        launcha = try container.decodeIfPresent(LaunchaSettings.self, forKey: .launcha) ?? defaults.launcha
        clipbawd = try container.decodeIfPresent(ClipbawdSettings.self, forKey: .clipbawd) ?? defaults.clipbawd
        microApps = try container.decodeIfPresent(MicroAppsSettings.self, forKey: .microApps) ?? defaults.microApps
        schedule = try container.decodeIfPresent(ScheduleSettings.self, forKey: .schedule) ?? defaults.schedule
        chatta = try container.decodeIfPresent(ChattaSettings.self, forKey: .chatta) ?? defaults.chatta
        emojja = try container.decodeIfPresent(EmojjaSettings.self, forKey: .emojja) ?? defaults.emojja
        windowSwitch = try container.decodeIfPresent(WindowSwitchSettings.self, forKey: .windowSwitch) ?? defaults.windowSwitch
        windowManagement = try container.decodeIfPresent(WindowManagementSettings.self, forKey: .windowManagement)
            ?? defaults.windowManagement
        appHotkeys = try container.decodeIfPresent([AppShortcut].self, forKey: .appHotkeys) ?? defaults.appHotkeys
        appHotkeysToggle = try container.decodeIfPresent(Bool.self, forKey: .appHotkeysToggle) ?? defaults.appHotkeysToggle
        microHotkeys = try container.decodeIfPresent([MicroShortcut].self, forKey: .microHotkeys) ?? defaults.microHotkeys
        microIcons = try container.decodeIfPresent([String: String].self, forKey: .microIcons) ?? defaults.microIcons
        quicklinks = try container.decodeIfPresent([Quicklink].self, forKey: .quicklinks) ?? defaults.quicklinks
        items = try container.decodeIfPresent([PanelItem].self, forKey: .items) ?? defaults.items
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: ConfigCodingKeys.self)
        try container.encode(version, forKey: .version)
        if let leader {
            try container.encode(leader, forKey: .leader)
        } else {
            try container.encodeNil(forKey: .leader)
        }
        try container.encodeIfPresent(alternateLeader, forKey: .alternateLeader)
        try container.encode(showDelay, forKey: .showDelay)
        try container.encode(unknownKey, forKey: .unknownKey)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(theme, forKey: .theme)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
        try container.encode(showPanelHeader, forKey: .showPanelHeader)
        if textScale != ChatTextScale.standard { try container.encode(textScale, forKey: .textScale) }
        try container.encode(playSound, forKey: .playSound)
        try container.encode(sound, forKey: .sound)
        try container.encode(soundVolume, forKey: .soundVolume)
        try container.encode(wakeSoundOutput, forKey: .wakeSoundOutput)
        try container.encode(extendedKeys, forKey: .extendedKeys)
        try container.encode(launcha, forKey: .launcha)
        try container.encode(clipbawd, forKey: .clipbawd)
        try container.encode(microApps, forKey: .microApps)
        try container.encode(schedule, forKey: .schedule)
        try container.encode(chatta, forKey: .chatta)
        try container.encode(emojja, forKey: .emojja)
        try container.encode(windowSwitch, forKey: .windowSwitch)
        try container.encode(windowManagement, forKey: .windowManagement)
        try container.encode(appHotkeys, forKey: .appHotkeys)
        try container.encode(appHotkeysToggle, forKey: .appHotkeysToggle)
        try container.encode(microHotkeys, forKey: .microHotkeys)
        if !microIcons.isEmpty { try container.encode(microIcons, forKey: .microIcons) }
        if !quicklinks.isEmpty { try container.encode(quicklinks, forKey: .quicklinks) }
        if !items.isEmpty { try container.encode(items, forKey: .items) }
    }
}

public enum LauncherConfigError: Error, Equatable {
    /// Not JSON, or the JSON does not match the format. The string is a human-readable reason.
    case invalidFormat(String)
    /// "version" is greater than LauncherConfig.currentVersion.
    case unsupportedVersion(Int)
}

public enum LauncherConfigCodec {
    /// Decodes a config. Throws `LauncherConfigError` only (wraps any DecodingError as `.invalidFormat`).
    public static func decode(_ data: Data) throws -> LauncherConfig {
        let decoder = JSONDecoder()
        do {
            if let version = try decoder.decode(VersionProbe.self, from: data).version, version > LauncherConfig.currentVersion {
                throw LauncherConfigError.unsupportedVersion(version)
            }
            return try decoder.decode(LauncherConfig.self, from: data)
        } catch let error as LauncherConfigError {
            throw error
        } catch let error as DecodingError {
            throw LauncherConfigError.invalidFormat(reason(for: error))
        } catch {
            throw LauncherConfigError.invalidFormat(error.localizedDescription)
        }
    }

    /// Pretty-printed JSON with sorted keys, without escaped slashes, ending with "\n".
    /// `decode(encode(c)) == c` for every config.
    public static func encode(_ config: LauncherConfig) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Encoding a LauncherConfig cannot fail: every field is a plain JSON value.
        var data = (try? encoder.encode(config)) ?? Data("{}".utf8)
        data.append(contentsOf: Array("\n".utf8))
        return data
    }

    /// Reads only "version", so a newer file is reported as such before its format is checked.
    private struct VersionProbe: Decodable {
        var version: Int?
    }

    private static func reason(for error: DecodingError) -> String {
        func at(_ path: [CodingKey], _ message: String) -> String {
            let location = path.reduce(into: "") { result, key in
                if let index = key.intValue {
                    result += "[\(index)]"
                } else {
                    result += result.isEmpty ? key.stringValue : "." + key.stringValue
                }
            }
            return location.isEmpty ? message : "\(location): \(message)"
        }
        switch error {
        case .dataCorrupted(let context):
            if context.codingPath.isEmpty, context.underlyingError != nil { return "Not valid JSON." }
            return at(context.codingPath, context.debugDescription)
        case .keyNotFound(let key, let context):
            return at(context.codingPath, "Missing \"\(key.stringValue)\".")
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return at(context.codingPath, context.debugDescription)
        @unknown default:
            return error.localizedDescription
        }
    }
}

public struct LauncherConfigIssue: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Two items in one group use the same key.
        case duplicateKey
        /// An app with an empty bundle identifier, a url with an empty string, or a micro-app binding without an id.
        case emptyTarget
        /// A url that does not parse as a URL with a scheme.
        case invalidURL
        /// A binding or window shortcut from a newer SwiftKey: kept in the file, but it does not run.
        case needsNewerTing
        /// The config has no leader yet.
        case missingLeader
        /// The leader is not `isValid`.
        case invalidLeader
        case invalidAlternateLeader
        /// The launcha hotkey is not `isValid` (for example a modifier on its own).
        case invalidLaunchaHotkey
        /// The launcha hotkey is the same as the leader.
        case launchaHotkeyConflict
        /// The clipbawd hotkey is not `isValid`.
        case invalidClipbawdHotkey
        /// The clipbawd hotkey is the same as the leader or the launcha hotkey.
        case clipbawdHotkeyConflict
        /// The chatta hotkey is not `isValid`.
        case invalidChattaHotkey
        /// The chatta hotkey conflicts with another reserved launcher hotkey.
        case chattaHotkeyConflict
        /// The emojja hotkey is not `isValid`.
        case invalidEmojjaHotkey
        /// The emojja hotkey conflicts with another reserved launcher hotkey.
        case emojjaHotkeyConflict
        /// The Switch Window hotkey is not `isValid`.
        case invalidWindowSwitchHotkey
        /// The Switch Window hotkey conflicts with another reserved launcher hotkey.
        case windowSwitchHotkeyConflict
        /// The My Schedule hotkey is not `isValid`.
        case invalidScheduleHotkey
        /// The My Schedule hotkey conflicts with another reserved launcher hotkey.
        case scheduleHotkeyConflict
        /// Invalid, reserved or duplicate application hotkey assignment.
        case appHotkey
        /// Invalid, reserved or duplicate focused-window hotkey assignment.
        case windowHotkey
        /// Invalid, reserved or duplicate micro-app hotkey assignment.
        case microHotkey
        /// Invalid, reserved or duplicate quicklink hotkey assignment.
        case quicklinkHotkey
        /// A window layout without a name, or with the name of an earlier layout: it is ignored.
        case layoutName
        /// Invalid, reserved or duplicate window layout hotkey assignment.
        case layoutHotkey
        /// A binding restores a layout that does not exist.
        case unknownLayout
    }

    public var kind: Kind
    /// Key sequence of the item. Empty for leader and launcha hotkey issues.
    public var sequence: [String]
    public var message: String

    public init(kind: Kind, sequence: [String], message: String) {
        self.kind = kind
        self.sequence = sequence
        self.message = message
    }
}

public enum LauncherConfigValidator {
    /// Leader issues first, then launcha and clipbawd hotkey issues, then micro-app and app hotkey issues, then all item issues depth-first in item order. For a duplicate key, report one issue per duplicate
    /// after the first, with the duplicate's sequence.
    public static func validate(_ config: LauncherConfig) -> [LauncherConfigIssue] {
        HotkeyAssignments(config).issues + bindingIssues(in: config)
    }

    public static func bindingIssues(in config: LauncherConfig, includeLegacyItems: Bool = true) -> [LauncherConfigIssue] {
        var issues: [LauncherConfigIssue] = []
        var layoutNames: Set<String> = []
        for (position, layout) in config.windowManagement.layouts.enumerated() {
            let key = WindowLayout.key(layout.name)
            if key.isEmpty {
                issues.append(LauncherConfigIssue(kind: .layoutName, sequence: [],
                                          message: "Window layout \(position + 1) has no name. It is ignored."))
            } else if !layoutNames.insert(key).inserted {
                issues.append(LauncherConfigIssue(kind: .layoutName, sequence: [],
                                          message: "There is more than one layout named \(layout.name). Only the first one works."))
            }
        }
        if includeLegacyItems {
            for layout in config.windowManagement.activeLayouts {
                layoutNames.formUnion(layout.previousNames.map(WindowLayout.key).filter { !$0.isEmpty })
            }
            validate(config.items, prefix: [], layouts: layoutNames, into: &issues)
        }
        for shortcut in config.windowManagement.unsupportedShortcuts {
            issues.append(LauncherConfigIssue(kind: .needsNewerTing, sequence: [],
                                      message: "The window shortcut \(shortcut.hotkey.display) (\"\(shortcut.command)\") needs a newer SwiftKey. It is kept but does not run."))
        }
        return issues
    }

    private static func validate(_ items: [PanelItem], prefix: [String], layouts: Set<String>, into issues: inout [LauncherConfigIssue]) {
        var seen: Set<String> = []
        for item in items {
            let sequence = prefix + [item.key]
            let name = sequence.map(BobukCore.SequenceKey.display).joined(separator: " ")
            if !seen.insert(item.key).inserted {
                issues.append(LauncherConfigIssue(kind: .duplicateKey, sequence: sequence,
                                          message: "\(name) is used more than once."))
            }
            switch item.action {
            case .group(let children):
                validate(children, prefix: sequence, layouts: layouts, into: &issues)
            case .app(let bundleID):
                if bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(LauncherConfigIssue(kind: .emptyTarget, sequence: sequence, message: "\(name) has no application."))
                }
            case .url(let url):
                if url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(LauncherConfigIssue(kind: .emptyTarget, sequence: sequence, message: "\(name) has no URL."))
                } else if URL(string: url)?.scheme?.isEmpty ?? true {
                    issues.append(LauncherConfigIssue(kind: .invalidURL, sequence: sequence, message: "\(name) has an invalid URL: \(url)"))
                }
            case .open, .window:
                break
            case .layout(let layout):
                if !layouts.contains(WindowLayout.key(layout)) {
                    issues.append(LauncherConfigIssue(kind: .unknownLayout, sequence: sequence,
                                              message: "No layout named \(layout) for \(name)."))
                }
            case .unsupported(let field, let value):
                issues.append(LauncherConfigIssue(kind: .needsNewerTing, sequence: sequence,
                                          message: "\(name) (\(field) \"\(value)\") needs a newer SwiftKey. It is kept but does not run."))
            case .micro(let id):
                // An id that is not loaded is fine: the binding shows as not working until the file appears.
                if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.append(LauncherConfigIssue(kind: .emptyTarget, sequence: sequence, message: "\(name) has no micro-app."))
                }
            }
        }
    }
}
