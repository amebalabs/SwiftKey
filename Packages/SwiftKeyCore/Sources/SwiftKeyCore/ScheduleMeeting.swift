import BobukCore
import Foundation

private enum TrueConfSyntax {
    static let cidAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-~")
    static let forbiddenDelimiters = CharacterSet(charactersIn: "\\@#&=?/%")
        .union(.whitespacesAndNewlines)
        .union(.controlCharacters)

    static func normalizeHost(_ rawHost: String) -> String? {
        var host = rawHost.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty,
              !host.hasPrefix("."),
              !host.contains(".."),
              !host.contains(":"),
              host.rangeOfCharacter(from: forbiddenDelimiters) == nil else { return nil }
        return host
    }

    static func isValidCID(_ cid: String) -> Bool {
        !cid.isEmpty && cid.rangeOfCharacter(from: forbiddenDelimiters) == nil
    }
}

public enum ScheduleMeetingPlatform: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case googleMeet, zoom, microsoftTeams, webex, jitsi, whereby, around, slack
    case goToMeeting, ringCentral, amazonChime, dialpad, blueJeans, demodesk, livestorm, butter, gather, trueConf

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .googleMeet: "Google Meet"
        case .zoom: "Zoom"
        case .microsoftTeams: "Microsoft Teams"
        case .webex: "Webex"
        case .jitsi: "Jitsi Meet"
        case .whereby: "Whereby"
        case .around: "Around"
        case .slack: "Slack Huddle"
        case .goToMeeting: "GoTo Meeting"
        case .ringCentral: "RingCentral"
        case .amazonChime: "Amazon Chime"
        case .dialpad: "Dialpad"
        case .blueJeans: "BlueJeans"
        case .demodesk: "Demodesk"
        case .livestorm: "Livestorm"
        case .butter: "Butter"
        case .gather: "Gather"
        case .trueConf: "TrueConf"
        }
    }

    /// Direct native-app deep link when supported by the platform for a web meeting URL.
    public func appURL(for url: URL) -> URL? {
        switch self {
        case .trueConf: Self.trueConfAppURL(for: url)
        default: nil
        }
    }

    private static func trueConfAppURL(for url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        if let port = url.port, port != 80, port != 443 { return nil }
        if let query = url.query, !query.isEmpty { return nil }
        if let fragment = url.fragment, !fragment.isEmpty { return nil }
        guard let rawHost = url.host, let host = TrueConfSyntax.normalizeHost(rawHost) else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[parts.count - 2].lowercased() == "c" else { return nil }
        let cid = parts[parts.count - 1]
        guard TrueConfSyntax.isValidCID(cid),
              let encodedCID = cid.addingPercentEncoding(withAllowedCharacters: TrueConfSyntax.cidAllowed),
              !encodedCID.isEmpty else { return nil }
        let raw = "trueconf:%5Cc%5C\(encodedCID)@\(host)%23vcs&h=\(host)%23vcs%5C\(host)&templogin=1&autoclose=1"
        return URL(string: raw)
    }
}

/// Custom or self-hosted server domain mapped to a meeting platform.
public struct ScheduleMeetingHost: Identifiable, Equatable, Hashable, Sendable, Codable {
    public let host: String
    public let platform: ScheduleMeetingPlatform

    public var id: String { "\(platform.rawValue):\(host)" }
    public var isWildcard: Bool { host.hasPrefix("*.") }
    public var domain: String { isWildcard ? String(host.dropFirst(2)) : host }

    public func matches(_ candidateHost: String) -> Bool {
        if isWildcard {
            return candidateHost.hasSuffix("." + domain) && candidateHost.count > domain.count + 1
        }
        return candidateHost == host
    }

    public init?(host rawHost: String, platform: ScheduleMeetingPlatform) {
        guard let normalized = ScheduleSettings.normalizeHost(rawHost) else { return nil }
        self.host = normalized
        self.platform = platform
    }

    internal init(normalizedHost: String, platform: ScheduleMeetingPlatform) {
        self.host = normalizedHost
        self.platform = platform
    }

    private enum CodingKeys: String, CodingKey {
        case host, platform
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawHost = try container.decode(String.self, forKey: .host)
        guard let normalized = ScheduleSettings.normalizeHost(rawHost) else {
            throw DecodingError.dataCorruptedError(forKey: .host, in: container, debugDescription: "Invalid meeting host")
        }
        self.host = normalized
        self.platform = try container.decode(ScheduleMeetingPlatform.self, forKey: .platform)
    }
}

public struct ScheduleMeetingLink: Identifiable, Equatable, Sendable {
    public var url: URL
    public var platform: ScheduleMeetingPlatform
    public var id: String { url.absoluteString }

    /// Direct native-app deep link when supported by the platform.
    public var nativeAppURL: URL? { platform.appURL(for: url) }

    public init(url: URL, platform: ScheduleMeetingPlatform) {
        self.url = url
        self.platform = platform
    }
}

/// Finds the first known video-meeting URL. Raw event notes are inspected transiently and never retained.
public enum ScheduleMeetingDetector {
    private enum PathRule {
        case any
        case contains(String)
        case segmentPrefixes([String])

        func matches(path: String, allowSubpath: Bool) -> Bool {
            switch self {
            case .any:
                return true
            case .contains(let needle):
                return path.contains(needle)
            case .segmentPrefixes(let prefixes):
                let parts = path.split(separator: "/").map { $0.lowercased() }
                guard parts.count >= 2 else { return false }
                if prefixes.contains(parts[0]) && !parts[1].isEmpty { return true }
                guard allowSubpath else { return false }
                return zip(parts, parts.dropFirst()).contains { prefixes.contains($0.0) && !$0.1.isEmpty }
            }
        }
    }

    private struct PlatformRule {
        let platform: ScheduleMeetingPlatform
        var domains: [String] = []
        var exactDomains: [String] = []
        var hostLabel: String? = nil
        var schemes: [String] = []
        var pathRule: PathRule = .any

        func matchesHost(_ host: String) -> Bool {
            if exactDomains.contains(host) { return true }
            if domains.contains(where: { hostMatches(host, $0) }) { return true }
            if let hostLabel, host.split(separator: ".").contains(Substring(hostLabel)) { return true }
            return false
        }
    }

    private static let rules: [PlatformRule] = [
        PlatformRule(platform: .googleMeet, domains: ["meet.google.com"]),
        PlatformRule(platform: .zoom, domains: ["zoom.us", "zoom.com", "zoomgov.com"]),
        PlatformRule(platform: .microsoftTeams, domains: ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"]),
        PlatformRule(platform: .microsoftTeams, exactDomains: ["aka.ms"], pathRule: .contains("jointeamsmeeting")),
        PlatformRule(platform: .webex, domains: ["webex.com", "webexgov.com", "wbx2.com"]),
        PlatformRule(platform: .jitsi, domains: ["meet.jit.si", "8x8.vc", "jitsi.net"]),
        PlatformRule(platform: .whereby, domains: ["whereby.com"]),
        PlatformRule(platform: .around, domains: ["around.co"]),
        PlatformRule(platform: .slack, domains: ["app.slack.com", "slack.com"], pathRule: .contains("/huddle")),
        PlatformRule(platform: .goToMeeting, domains: ["gotomeeting.com", "goto.com"]),
        PlatformRule(platform: .ringCentral, domains: ["ringcentral.com"]),
        PlatformRule(platform: .amazonChime, domains: ["chime.aws"]),
        PlatformRule(platform: .dialpad, domains: ["dialpad.com"]),
        PlatformRule(platform: .blueJeans, domains: ["bluejeans.com"]),
        PlatformRule(platform: .demodesk, domains: ["demodesk.com"]),
        PlatformRule(platform: .livestorm, domains: ["livestorm.co"]),
        PlatformRule(platform: .butter, domains: ["butter.us"]),
        PlatformRule(platform: .gather, domains: ["gather.town"]),
        PlatformRule(platform: .trueConf, domains: ["trueconf.com", "trueconf.ru", "trueconf.online", "trueconf.net"],
                     hostLabel: "trueconf", schemes: ["trueconf"], pathRule: .segmentPrefixes(["c", "webrtc"])),
    ]

    private static let customSchemes: [String: ScheduleMeetingPlatform] = {
        var map: [String: ScheduleMeetingPlatform] = [:]
        for rule in rules {
            for scheme in rule.schemes { map[scheme.lowercased()] = rule.platform }
        }
        return map
    }()

    private static let customSchemeRegex: NSRegularExpression? = {
        let joined = customSchemes.keys.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        guard !joined.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: #"(?i)\b(?:"# + joined + #"):[^\s<>()\[\]"']+"#)
    }()

    public static func find(eventURL: URL?, location: String?, notes: String?,
                            meetingHosts: [ScheduleMeetingHost] = []) -> ScheduleMeetingLink? {
        let texts = [location, notes].compactMap { $0 }
        let candidates = ([eventURL].compactMap { $0 }) + texts.flatMap(links(in:))
        for url in candidates {
            if let platform = platform(for: url, meetingHosts: meetingHosts) {
                return ScheduleMeetingLink(url: url, platform: platform)
            }
        }
        return nil
    }

    static func isWebURL(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
    }

    public static func platform(for url: URL, meetingHosts: [ScheduleMeetingHost] = []) -> ScheduleMeetingPlatform? {
        let scheme = url.scheme?.lowercased() ?? ""
        if let schemePlatform = customSchemes[scheme] {
            return isValidCustomSchemeURL(url, scheme: scheme, meetingHosts: meetingHosts) ? schemePlatform : nil
        }
        guard isWebURL(url), let rawHost = url.host?.lowercased() else { return nil }
        var host = rawHost
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, !host.hasPrefix(".") else { return nil }
        let path = url.path.lowercased()
        if let matched = rules.first(where: { $0.matchesHost(host) && $0.pathRule.matches(path: path, allowSubpath: false) }) {
            return matched.platform
        }
        if let entry = bestCustomHost(for: host, in: meetingHosts),
           hasNonEmptyPath(path) {
            let pathRule = rules.first { $0.platform == entry.platform }?.pathRule ?? .any
            if pathRule.matches(path: path, allowSubpath: true) {
                return entry.platform
            }
        }
        return nil
    }

    private static func hasNonEmptyPath(_ path: String) -> Bool {
        path.split(separator: "/").contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func bestCustomHost(for host: String, in meetingHosts: [ScheduleMeetingHost]) -> ScheduleMeetingHost? {
        if let exact = meetingHosts.first(where: { !$0.isWildcard && $0.matches(host) }) {
            return exact
        }
        return meetingHosts
            .filter { $0.isWildcard && $0.matches(host) }
            .max { $0.domain.count < $1.domain.count }
    }

    private static func links(in text: String) -> [URL] {
        var found: [(Int, URL)] = []
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, options: [], range: range) {
                if let url = match.url { found.append((match.range.location, url)) }
            }
        }
        if let regex = customSchemeRegex {
            let trailing = CharacterSet(charactersIn: ".,;:!?)]}>")
            for match in regex.matches(in: text, options: [], range: range) {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                let raw = String(text[swiftRange]).trimmingCharacters(in: trailing)
                if let url = parseCustomSchemeURL(raw) {
                    found.append((match.range.location, url))
                }
            }
        }
        found.sort { $0.0 < $1.0 }
        return found.map(\.1)
    }

    private static func parseCustomSchemeURL(_ raw: String) -> URL? {
        if let url = URL(string: raw) { return url }
        let escaped = raw.replacingOccurrences(of: "\\", with: "%5C")
        return URL(string: escaped)
    }

    private static func isValidCustomSchemeURL(_ url: URL, scheme: String,
                                               meetingHosts: [ScheduleMeetingHost]) -> Bool {
        switch scheme {
        case "trueconf": isValidTrueConfSchemeURL(url, meetingHosts: meetingHosts)
        default: false
        }
    }

    private static func isValidTrueConfSchemeURL(_ url: URL, meetingHosts: [ScheduleMeetingHost]) -> Bool {
        let raw = url.absoluteString
        guard raw.lowercased().hasPrefix("trueconf:"),
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              raw.rangeOfCharacter(from: .controlCharacters) == nil else { return false }

        if raw.lowercased().hasPrefix("trueconf://") {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  components.user == nil, components.password == nil,
                  components.query == nil, components.fragment == nil,
                  components.port == nil,
                  let host = components.host,
                  isRecognizedTrueConfHost(host, meetingHosts: meetingHosts) else { return false }
            let parts = url.path.split(separator: "/").map(String.init)
            guard parts.count == 2, parts[0].lowercased() == "c" else { return false }
            return TrueConfSyntax.isValidCID(parts[1])
        }

        let body = String(raw.dropFirst("trueconf:".count))
        let segments = body.split(separator: "&", omittingEmptySubsequences: false).map(String.init)
        guard let rawTarget = segments.first else { return false }
        let decodedTarget = decodeTrueConfDelimiters(rawTarget)
        guard decodedTarget.lowercased().hasPrefix(#"\c\"#) else { return false }

        let targetParts = decodedTarget.dropFirst(3).split(separator: "@", omittingEmptySubsequences: false).map(String.init)
        let cid: String
        let targetHost: String?
        switch targetParts.count {
        case 1:
            cid = targetParts[0]
            targetHost = nil
        case 2:
            cid = targetParts[0]
            guard let parsed = parseTrueConfHostSpec(targetParts[1], allowSecondHost: false) else { return false }
            targetHost = parsed
        default:
            return false
        }
        guard TrueConfSyntax.isValidCID(cid) else { return false }
        if let targetHost, !isRecognizedTrueConfHost(targetHost, meetingHosts: meetingHosts) {
            return false
        }

        var seenKeys: Set<String> = []
        var paramHost: String?
        for segment in segments.dropFirst() {
            let pair = segment.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard pair.count == 2 else { return false }
            let key = pair[0].lowercased()
            let value = pair[1]
            guard seenKeys.insert(key).inserted else { return false }
            switch key {
            case "templogin", "autoclose":
                guard value == "1" || value == "0" else { return false }
            case "h":
                let decoded = decodeTrueConfDelimiters(value)
                guard let hHost = parseTrueConfHostSpec(decoded, allowSecondHost: true),
                      isRecognizedTrueConfHost(hHost, meetingHosts: meetingHosts) else { return false }
                paramHost = hHost
            default:
                return false
            }
        }
        if let targetHost, let paramHost, targetHost != paramHost {
            return false
        }
        return true
    }

    private static func decodeTrueConfDelimiters(_ value: String) -> String {
        value
            .replacingOccurrences(of: "%5C", with: #"\"#)
            .replacingOccurrences(of: "%5c", with: #"\"#)
            .replacingOccurrences(of: "%23", with: "#")
    }

    private static func parseTrueConfHostSpec(_ spec: String, allowSecondHost: Bool) -> String? {
        let hashParts = spec.split(separator: "#", omittingEmptySubsequences: false).map(String.init)
        switch hashParts.count {
        case 1:
            return TrueConfSyntax.normalizeHost(hashParts[0])
        case 2:
            guard let firstHost = TrueConfSyntax.normalizeHost(hashParts[0]) else { return nil }
            let suffix = hashParts[1]
            if !allowSecondHost {
                return suffix.lowercased() == "vcs" ? firstHost : nil
            }
            let slashParts = suffix.split(separator: #"\"#, omittingEmptySubsequences: false).map(String.init)
            switch slashParts.count {
            case 1:
                return slashParts[0].lowercased() == "vcs" ? firstHost : nil
            case 2:
                guard slashParts[0].lowercased() == "vcs",
                      let secondHost = TrueConfSyntax.normalizeHost(slashParts[1]),
                      secondHost == firstHost else { return nil }
                return firstHost
            default:
                return nil
            }
        default:
            return nil
        }
    }

    private static func isRecognizedTrueConfHost(_ rawHost: String,
                                                 meetingHosts: [ScheduleMeetingHost]) -> Bool {
        guard let host = TrueConfSyntax.normalizeHost(rawHost) else { return false }
        if rules.first(where: { $0.platform == .trueConf })?.matchesHost(host) == true {
            return true
        }
        return bestCustomHost(for: host, in: meetingHosts)?.platform == .trueConf
    }

    private static func hostMatches(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }
}
