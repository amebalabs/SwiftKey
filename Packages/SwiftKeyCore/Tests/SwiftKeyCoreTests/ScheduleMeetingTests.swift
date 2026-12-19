import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct ScheduleMeetingDetectorTests {
    @Test(arguments: [
        ("https://meet.google.com/abc-defg-hij", ScheduleMeetingPlatform.googleMeet),
        ("https://acme.zoom.us/j/123", .zoom),
        ("https://teams.microsoft.com/l/meetup-join/abc", .microsoftTeams),
        ("https://company.webex.com/meet/person", .webex),
        ("https://meet.jit.si/ting", .jitsi),
        ("https://whereby.com/ting", .whereby),
        ("https://around.co/r/ting", .around),
        ("https://app.slack.com/huddle/T123/C456", .slack),
        ("https://meet.goto.com/123456", .goToMeeting),
        ("https://v.ringcentral.com/join/123", .ringCentral),
        ("https://chime.aws/123", .amazonChime),
        ("https://meet.dialpad.com/ting", .dialpad),
        ("https://bluejeans.com/123", .blueJeans),
        ("https://demodesk.com/meeting/ting", .demodesk),
        ("https://app.livestorm.co/p/ting", .livestorm),
        ("https://butter.us/ting", .butter),
        ("https://gather.town/app/ting", .gather),
        ("https://trueconf.com/c/3561429576", .trueConf),
        ("https://company.trueconf.com/c/3561429576", .trueConf),
        ("https://trueconf.ru/c/3561429576", .trueConf),
        ("https://my.trueconf.online/webrtc/3561429576", .trueConf),
        ("https://company.trueconf.net/c/weekly-sync", .trueConf),
        ("https://trueconf.company.com/c/3561429576", .trueConf),
        ("https://vc.trueconf.corp.local/webrtc/4159093693", .trueConf),
        ("trueconf://trueconf.com/c/3561429576", .trueConf),
        ("trueconf:%5Cc%5C3561429576", .trueConf),
        ("trueconf:%5Cc%5C3561429576&h=trueconf.company.com&templogin=1&autoclose=1", .trueConf),
    ])
    func recognizesKnownPlatforms(_ text: String, _ platform: ScheduleMeetingPlatform) throws {
        let url = try #require(URL(string: text))
        #expect(ScheduleMeetingDetector.platform(for: url) == platform)
    }

    @Test func recognizesCustomMeetingHosts() throws {
        let vcHost = try #require(ScheduleMeetingHost(host: "vc.company.com", platform: .trueConf))
        let vcURLHost = try #require(ScheduleMeetingHost(host: "https://VC.Company.com:8443/", platform: .trueConf))
        let vcWildcard = try #require(ScheduleMeetingHost(host: "*.vc.company.com", platform: .trueConf))
        let jitsiHost = try #require(ScheduleMeetingHost(host: "meet.company.com", platform: .jitsi))
        let jitsiWildcard = try #require(ScheduleMeetingHost(host: "*.meet.company.com", platform: .jitsi))
        let companyJitsi = try #require(ScheduleMeetingHost(host: "company.com", platform: .jitsi))
        let companyWildcardJitsi = try #require(ScheduleMeetingHost(host: "*.company.com", platform: .jitsi))

        let custom = try #require(URL(string: "https://vc.company.com/c/4159093693"))
        #expect(ScheduleMeetingDetector.platform(for: custom) == nil)
        #expect(ScheduleMeetingDetector.platform(for: custom, meetingHosts: [vcHost]) == .trueConf)
        #expect(ScheduleMeetingDetector.platform(for: custom, meetingHosts: [vcURLHost]) == .trueConf)
        // Explicit *. is required for subdomains, and *. does not match the apex host.
        #expect(ScheduleMeetingDetector.platform(for: custom, meetingHosts: [vcWildcard]) == nil)

        let clustered = try #require(URL(string: "https://tc10.vc.company.com/c/4159093693"))
        #expect(ScheduleMeetingDetector.platform(for: clustered, meetingHosts: [vcHost]) == nil)
        #expect(ScheduleMeetingDetector.platform(for: clustered, meetingHosts: [vcWildcard]) == .trueConf)

        let proxied = try #require(URL(string: "https://vc.company.com/trueconf/c/4159093693"))
        #expect(ScheduleMeetingDetector.platform(for: proxied, meetingHosts: [vcHost]) == .trueConf)

        let downloadOnCustom = try #require(URL(string: "https://vc.company.com/downloads"))
        #expect(ScheduleMeetingDetector.platform(for: downloadOnCustom, meetingHosts: [vcHost]) == nil)

        let fromCustomNotes = ScheduleMeetingDetector.find(
            eventURL: nil,
            location: nil,
            notes: "Client: https://vc.company.com/downloads Join: https://vc.company.com/c/4159093693",
            meetingHosts: [vcHost])
        #expect(fromCustomNotes == ScheduleMeetingLink(url: custom, platform: .trueConf))

        // Bare company.com as Jitsi must not match wiki.company.com ahead of a real Zoom link.
        let zoomURL = try #require(URL(string: "https://acme.zoom.us/j/123"))
        let wikiBeforeZoom = ScheduleMeetingDetector.find(
            eventURL: nil,
            location: nil,
            notes: "Notes: https://wiki.company.com/plan Join: https://acme.zoom.us/j/123",
            meetingHosts: [companyJitsi])
        #expect(wikiBeforeZoom == ScheduleMeetingLink(url: zoomURL, platform: .zoom))

        // Custom hosts require a non-empty path.
        for emptyPath in [
            "https://meet.company.com",
            "https://meet.company.com/",
            "https://meet.company.com/?room=standup",
            "https://meet.company.com/%20",
        ] {
            let url = try #require(URL(string: emptyPath))
            #expect(ScheduleMeetingDetector.platform(for: url, meetingHosts: [jitsiHost]) == nil)
        }

        let jitsiCustom = try #require(URL(string: "https://meet.company.com/standup"))
        let jitsiSub = try #require(URL(string: "https://eu.meet.company.com/standup"))
        #expect(ScheduleMeetingDetector.platform(for: jitsiCustom) == nil)
        #expect(ScheduleMeetingDetector.platform(for: jitsiCustom, meetingHosts: [jitsiHost]) == .jitsi)
        #expect(ScheduleMeetingDetector.platform(for: jitsiCustom, meetingHosts: [jitsiWildcard]) == nil)
        #expect(ScheduleMeetingDetector.platform(for: jitsiSub, meetingHosts: [jitsiHost]) == nil)
        #expect(ScheduleMeetingDetector.platform(for: jitsiSub, meetingHosts: [jitsiWildcard]) == .jitsi)

        // Most-specific custom host wins without falling through to broader wildcards.
        #expect(ScheduleMeetingDetector.platform(for: custom, meetingHosts: [companyWildcardJitsi, vcHost]) == .trueConf)
        #expect(ScheduleMeetingDetector.platform(for: downloadOnCustom, meetingHosts: [companyWildcardJitsi, vcHost]) == nil)
        #expect(ScheduleMeetingDetector.platform(for: jitsiCustom, meetingHosts: [companyWildcardJitsi, vcHost]) == .jitsi)
        #expect(ScheduleMeetingDetector.platform(for: clustered, meetingHosts: [companyWildcardJitsi, vcWildcard]) == .trueConf)

        // Custom-host trueconf: links work only when that host is configured as TrueConf.
        let customScheme = try #require(URL(string: "trueconf://vc.company.com/c/3561429576"))
        #expect(ScheduleMeetingDetector.platform(for: customScheme) == nil)
        #expect(ScheduleMeetingDetector.platform(for: customScheme, meetingHosts: [vcHost]) == .trueConf)

        let fullDeepLink = try #require(URL(string:
            "trueconf:%5Cc%5C4159093693@vc.company.com%23vcs&h=vc.company.com%23vcs%5Cvc.company.com&templogin=1&autoclose=1"))
        #expect(ScheduleMeetingDetector.platform(for: fullDeepLink) == nil)
        #expect(ScheduleMeetingDetector.platform(for: fullDeepLink, meetingHosts: [vcHost]) == .trueConf)

        let schemeInNotes = ScheduleMeetingDetector.find(
            eventURL: nil,
            location: nil,
            notes: #"Open directly: trueconf:\c\3561429576&h=vc.company.com."#,
            meetingHosts: [vcHost])
        #expect(schemeInNotes?.platform == .trueConf)
        #expect(schemeInNotes?.url.scheme == "trueconf")
        #expect(ScheduleMeetingDetector.find(
            eventURL: nil,
            location: nil,
            notes: #"Open directly: trueconf:\c\3561429576&h=vc.company.com."#) == nil)
    }

    @Test func searchesEventURLThenLocationThenNotes() throws {
        let zoom = try #require(URL(string: "https://acme.zoom.us/j/123"))
        let meeting = ScheduleMeetingDetector.find(
            eventURL: zoom,
            location: "Google Meet https://meet.google.com/location-link",
            notes: "Teams https://teams.microsoft.com/l/meetup-join/notes-link")
        #expect(meeting == ScheduleMeetingLink(url: zoom, platform: .zoom))

        let location = ScheduleMeetingDetector.find(
            eventURL: nil,
            location: "Room 2 · https://meet.google.com/location-link",
            notes: "Backup https://company.webex.com/meet/person")
        #expect(location?.platform == .googleMeet)

        let notes = ScheduleMeetingDetector.find(
            eventURL: nil,
            location: "Room 2",
            notes: "Join with Microsoft Teams: https://teams.microsoft.com/l/meetup-join/notes-link")
        #expect(notes?.platform == .microsoftTeams)
    }

    @Test func rejectsUnknownAndLookalikeHosts() throws {
        let vcHost = try #require(ScheduleMeetingHost(host: "vc.company.com", platform: .trueConf))
        for text in [
            "https://example.com/call",
            "https://example.com/c/123456",
            "https://meet.google.com.evil.example/abc",
            "https://trueconf.com/downloads",
            "https://trueconf.ru/",
            "https://trueconf.company.com/blog",
            "https://trueconf.company.com/c/",
            "trueconf:",
            "trueconf://",
            "trueconf:login=alice&password=secret",
            "trueconf:%5Cc%5C3561429576&h=evil.example",
            "trueconf:%5Cc%5C3561429576@evil.example%23vcs",
            "trueconf:%5Cc%5C3561429576@vc.company.com%23vcs&h=trueconf.com",
            "trueconf:%5Cc%5C3561429576&h=vc.company.com&login=alice&password=secret",
            "trueconf:%5Cc%5C3561429576&call=alice",
            "trueconf:call=alice@trueconf.com",
            "trueconf://trueconf.com/c/123/extra",
            "trueconf://trueconf.com/c/123?foo=1",
            "trueconf:%5Cc%5C3561429576&h=vc.company.com&h=vc.company.com",
            "mailto:a@example.com",
        ] {
            let url = try #require(URL(string: text))
            #expect(ScheduleMeetingDetector.platform(for: url) == nil)
            #expect(ScheduleMeetingDetector.platform(for: url, meetingHosts: [vcHost]) == nil)
        }
        #expect(ScheduleMeetingDetector.find(eventURL: nil, location: nil,
                                             notes: "Docs: https://example.com/project") == nil)
        #expect(ScheduleMeetingDetector.find(eventURL: nil, location: nil,
                                             notes: "TrueConf note with unrelated link https://forum.example.com/c/general/12") == nil)
    }

    @Test func buildsTrueConfAppURLWhenSafe() throws {
        let cluster = try #require(URL(string: "https://tc3.vc.company.com/c/4159093693"))
        #expect(ScheduleMeetingPlatform.trueConf.appURL(for: cluster)?.absoluteString ==
            "trueconf:%5Cc%5C4159093693@tc3.vc.company.com%23vcs&h=tc3.vc.company.com%23vcs%5Ctc3.vc.company.com&templogin=1&autoclose=1")
        #expect(ScheduleMeetingLink(url: cluster, platform: .trueConf).nativeAppURL?.absoluteString ==
            "trueconf:%5Cc%5C4159093693@tc3.vc.company.com%23vcs&h=tc3.vc.company.com%23vcs%5Ctc3.vc.company.com&templogin=1&autoclose=1")

        let named = try #require(URL(string: "https://VC.Company.com:443/c/WeeklySync_1/"))
        #expect(ScheduleMeetingPlatform.trueConf.appURL(for: named)?.absoluteString ==
            "trueconf:%5Cc%5CWeeklySync_1@vc.company.com%23vcs&h=vc.company.com%23vcs%5Cvc.company.com&templogin=1&autoclose=1")

        let proxied = try #require(URL(string: "https://vc.company.com/trueconf/c/4159093693"))
        #expect(ScheduleMeetingPlatform.trueConf.appURL(for: proxied)?.absoluteString ==
            "trueconf:%5Cc%5C4159093693@vc.company.com%23vcs&h=vc.company.com%23vcs%5Cvc.company.com&templogin=1&autoclose=1")

        for excluded in [
            "https://vc.company.com/webrtc/4159093693",
            "trueconf:%5Cc%5C4159093693",
            "https://vc.company.com/c/4159093693?token=abc",
            "https://vc.company.com/c/4159093693#room",
            "https://vc.company.com:8443/c/4159093693",
            "https://vc.company.com/c/4159093693/join",
            "https://vc.company.com/c/123&force=1",
            "https://vc.company.com/c/123%26force=1",
        ] {
            let url = try #require(URL(string: excluded))
            #expect(ScheduleMeetingPlatform.trueConf.appURL(for: url) == nil)
        }

        let nonTrueConf = try #require(URL(string: "https://meet.google.com/c/abc-defg-hij"))
        #expect(ScheduleMeetingLink(url: nonTrueConf, platform: .googleMeet).nativeAppURL == nil)
    }
}
