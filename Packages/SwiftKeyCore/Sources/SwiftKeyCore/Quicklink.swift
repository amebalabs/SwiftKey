import BobukCore
import Foundation

/// A named link that launcha finds by name or alias, optionally opened with a chosen app or by a
/// global hotkey. The link is a web URL, a deep link (`slack://…`), or a local file or folder.
/// JSON: `{ "name": "SwiftKey", "link": "https://github.com/bobuk-io/ting", "alias": "tr",
/// "openWith": "com.google.Chrome", "hotkey": "⌥⌘T" }`; all but `link` are optional.
public struct Quicklink: Equatable, Sendable, Codable {
    public var name: String
    public var link: String
    /// Another name launcha matches, such as a short abbreviation. Empty for none.
    public var alias: String
    /// Bundle identifier or path of the app that opens the link; nil opens it with the default app.
    public var openWith: String?
    /// Global hotkey that opens the link without launcha.
    public var hotkey: Hotkey?

    public init(name: String, link: String, alias: String = "", openWith: String? = nil, hotkey: Hotkey? = nil) {
        self.name = name
        self.link = link
        self.alias = alias
        self.openWith = openWith
        self.hotkey = hotkey
    }

    /// The name, or the link when the name is empty.
    public var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? link : trimmed
    }

    /// The URL to open, nil when the link is not one. A path (`/…`, `~/…`) is a file URL;
    /// text without a scheme that looks like a host (`github.com/x`) gets `https://`.
    public var url: URL? { Self.url(for: link) }

    public static func url(for link: String) -> URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("/") || text.hasPrefix("~") {
            return URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
        }
        if let url = URL(string: text), let scheme = url.scheme, !scheme.isEmpty,
           // "github.com:443/x" parses with the scheme "github.com": a dotted scheme followed by a
           // port is a host. "x-apple.systempreferences:…" is a real scheme.
           !scheme.contains(".") || !(text.dropFirst(scheme.count + 1).first?.isNumber ?? true) {
            return url
        }
        guard !text.contains(" "), text.contains("."), let url = URL(string: "https://" + text), url.host != nil else { return nil }
        return url
    }

    /// The name a new quicklink gets from its link: the file name, else the host without `www.`.
    public static func suggestedName(for link: String) -> String {
        guard let url = url(for: link) else { return "" }
        if url.isFileURL { return FileManager.default.displayName(atPath: url.path) }
        if let host = url.host, !host.isEmpty { return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        return url.scheme ?? ""
    }

    /// Its id is `quicklink:<link>`, plus `|<openWith>` when the link opens with a chosen app, so
    /// one link opened with two apps is two rows; launch history keeps it while both stay the same.
    public var candidate: LaunchaCandidate {
        let alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = "quicklink:" + link + (openWith.map { "|" + $0 } ?? "")
        return LaunchaCandidate(id: id, name: title, target: .url(link), searchNames: alias.isEmpty ? [] : [alias])
    }

    private enum CodingKeys: String, CodingKey { case name, link, alias, openWith, hotkey }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        link = try container.decode(String.self, forKey: .link)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        alias = try container.decodeIfPresent(String.self, forKey: .alias) ?? ""
        let app = try container.decodeIfPresent(String.self, forKey: .openWith)?.trimmingCharacters(in: .whitespacesAndNewlines)
        openWith = app?.isEmpty == false ? app : nil
        hotkey = try container.decodeIfPresent(Hotkey.self, forKey: .hotkey)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(link, forKey: .link)
        if !alias.isEmpty { try container.encode(alias, forKey: .alias) }
        try container.encodeIfPresent(openWith, forKey: .openWith)
        try container.encodeIfPresent(hotkey, forKey: .hotkey)
    }
}

/// The Settings editor: one optional hotkey per quicklink, by its index in `LauncherConfig.quicklinks`.
public enum QuicklinkRules {
    /// Why `hotkey` cannot open the quicklink at `index` (nil for a new one): invalid, or held by a
    /// SwiftKey key, a micro-app, a window command, an app or another quicklink.
    public static func problem(for hotkey: Hotkey, at index: Int?, in config: LauncherConfig) -> String? {
        if !hotkey.isValid { return AppShortcutRules.Problem.invalidKey.description }
        if let owner = LauncherHotkey.owner(of: hotkey, in: config) { return owner.conflict(for: hotkey) }
        if let other = config.microHotkeys.first(where: { $0.hasTarget && $0.hotkey == hotkey }) {
            return "\(hotkey.display) already starts \(other.micro)."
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
        if let other = config.quicklinks.indices.first(where: { $0 != index && config.quicklinks[$0].hotkey == hotkey }) {
            return "\(hotkey.display) already opens \(config.quicklinks[other].title)."
        }
        return nil
    }

    /// The quicklink that `hotkey` opens, for the conflict messages of other shortcuts.
    public static func owner(of hotkey: Hotkey, in config: LauncherConfig) -> Quicklink? {
        config.quicklinks.first { $0.hotkey == hotkey }
    }

    /// Sets or removes the hotkey of the quicklink at `index`. A refused key changes nothing.
    public static func assign(_ hotkey: Hotkey?, at index: Int, in config: inout LauncherConfig) throws {
        guard config.quicklinks.indices.contains(index) else { return }
        if let hotkey, let problem = problem(for: hotkey, at: index, in: config) {
            throw LaunchaShortcutProblem(message: problem)
        }
        config.quicklinks[index].hotkey = hotkey
    }
}
