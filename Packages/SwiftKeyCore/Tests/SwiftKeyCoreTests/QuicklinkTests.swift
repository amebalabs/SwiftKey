import Foundation
import Testing
import SwiftKeyCore

@Suite struct QuicklinkTests {
    private func key(_ name: String) -> Hotkey { Hotkey(string: name)! }

    @Test func oldConfigAndRoundTrip() throws {
        #expect(try LauncherConfigCodec.decode(Data("{}".utf8)).quicklinks == [])
        let json = #"{"quicklinks":[{"name":"Ting","link":"https://github.com/bobuk-io/ting","alias":"tr","openWith":"com.google.Chrome","hotkey":"cmd+f12"},{"link":"~/Downloads","openWith":" "}]}"#
        let config = try LauncherConfigCodec.decode(Data(json.utf8))
        #expect(config.quicklinks == [
            Quicklink(name: "Ting", link: "https://github.com/bobuk-io/ting", alias: "tr", openWith: "com.google.Chrome", hotkey: key("cmd+f12")),
            Quicklink(name: "", link: "~/Downloads"),
        ])
        #expect(try LauncherConfigCodec.decode(LauncherConfigCodec.encode(config)) == config)
        // A config without quicklinks is written as before.
        let plain = String(decoding: LauncherConfigCodec.encode(LauncherConfig()), as: UTF8.self)
        #expect(!plain.contains("quicklinks"))
    }

    @Test func linksBecomeURLs() {
        #expect(Quicklink.url(for: "https://example.com/a?b=1")?.absoluteString == "https://example.com/a?b=1")
        #expect(Quicklink.url(for: "slack://open")?.scheme == "slack")
        #expect(Quicklink.url(for: " github.com/bobuk-io ")?.absoluteString == "https://github.com/bobuk-io")
        #expect(Quicklink.url(for: "github.com:443/x")?.absoluteString == "https://github.com:443/x")
        #expect(Quicklink.url(for: "x-apple.systempreferences:com.apple.preference.security")?.scheme == "x-apple.systempreferences")
        #expect(Quicklink.url(for: "localhost:8080")?.scheme == "localhost")
        #expect(Quicklink.url(for: "/Applications")?.isFileURL == true)
        let home = Quicklink.url(for: "~/Downloads")
        #expect(home?.isFileURL == true)
        #expect(home?.path == (NSHomeDirectory() as NSString).appendingPathComponent("Downloads"))
        #expect(Quicklink.url(for: "") == nil)
        #expect(Quicklink.url(for: "not a link") == nil)
    }

    @Test func suggestedNamesAndCandidate() {
        #expect(Quicklink.suggestedName(for: "https://www.github.com/x") == "github.com")
        #expect(Quicklink.suggestedName(for: "/Applications") == "Applications")
        let link = Quicklink(name: "  ", link: "https://a.com", alias: " ar ")
        #expect(link.title == "https://a.com")
        #expect(link.candidate == LaunchaCandidate(id: "quicklink:https://a.com", name: "https://a.com", target: .url("https://a.com"),
                                                   searchNames: ["ar"]))
        #expect(Quicklink(name: "A", link: "https://a.com").candidate.searchNames == [])
    }

    @Test func hotkeysAreRegisteredAfterWindowsAndBeforeApps() {
        var config = LauncherConfig()
        config.leader = key("cmd+f1")
        config.microHotkeys = [MicroShortcut(micro: "sort", hotkey: key("cmd+f2"))]
        config.windowManagement.shortcuts = [WindowShortcut(command: WindowCommand.allCases[0], hotkey: key("cmd+f3"))]
        config.appHotkeys = [AppShortcut(id: "app:e", name: "Editor", path: "/Applications/Editor.app", hotkey: key("cmd+f4"))]
        config.quicklinks = [
            Quicklink(name: "Leader", link: "https://a.com", hotkey: key("cmd+f1")),
            Quicklink(name: "Micro", link: "https://b.com", hotkey: key("cmd+f2")),
            Quicklink(name: "Window", link: "https://c.com", hotkey: key("cmd+f3")),
            Quicklink(name: "Wins", link: "https://d.com", hotkey: key("cmd+f4")),
            Quicklink(name: "Twice", link: "https://e.com", hotkey: key("cmd+f4")),
            Quicklink(name: "None", link: "https://f.com"),
        ]
        let plan = HotkeyAssignments(config)
        #expect(plan.quicklinks.map(\.name) == ["Wins"])
        #expect(plan.applications == [])
        #expect(plan.issues.filter { $0.kind == .quicklinkHotkey }.map { String($0.message.prefix(while: { $0 != ":" })) }
                == ["Leader", "Micro", "Window", "Twice"])
        #expect(plan.issues.contains { $0.kind == .appHotkey && $0.message.contains("already opens Wins") })
    }

    @Test func editorRefusesTakenKeysAndOtherEditorsSeeQuicklinks() throws {
        var config = LauncherConfig()
        config.leader = key("cmd+f1")
        config.quicklinks = [Quicklink(name: "A", link: "https://a.com", hotkey: key("cmd+f5")), Quicklink(name: "B", link: "https://b.com")]
        #expect(QuicklinkRules.problem(for: key("cmd+f1"), at: 1, in: config) != nil)
        #expect(QuicklinkRules.problem(for: key("cmd+f5"), at: 1, in: config) == "⌘F5 already opens A.")
        #expect(QuicklinkRules.problem(for: key("cmd+f5"), at: 0, in: config) == nil)
        #expect(QuicklinkRules.problem(for: key("cmd+f5"), at: nil, in: config) != nil)
        #expect(throws: LaunchaShortcutProblem.self) { try QuicklinkRules.assign(key("cmd+f5"), at: 1, in: &config) }
        #expect(config.quicklinks[1].hotkey == nil)
        try QuicklinkRules.assign(key("cmd+f6"), at: 1, in: &config)
        #expect(config.quicklinks[1].hotkey == key("cmd+f6"))
        try QuicklinkRules.assign(nil, at: 0, in: &config)
        #expect(config.quicklinks[0].hotkey == nil)

        #expect(MicroShortcutRules.problem(for: key("cmd+f6"), micro: "x", in: config) != nil)
        #expect(WindowShortcutRules.problem(for: key("cmd+f6"), command: WindowCommand.allCases[0], in: config) == .quicklink(name: "B"))
        #expect(AppShortcutRules.problem(for: key("cmd+f6"), in: config) == .quicklink(name: "B"))
        #expect(LaunchaShortcuts.problem(for: key("cmd+f6"), target: .micro("x"), in: config) != nil)
    }

    @Test func launchaShowsAndSetsQuicklinkShortcuts() throws {
        var config = LauncherConfig()
        config.leader = key("cmd+f1")
        config.quicklinks = [Quicklink(name: "A", link: "https://a.com", hotkey: key("cmd+f5")), Quicklink(name: "B", link: "slack://open")]
        config.appHotkeys = [AppShortcut(id: "app:e", name: "Editor", path: "/Applications/Editor.app", hotkey: key("cmd+f7"))]
        #expect(LaunchaShortcuts.all(in: config)[.quicklink(0)] == key("cmd+f5"))
        #expect(LaunchaShortcuts.all(in: config)[.quicklink(1)] == nil)

        let b = LaunchaShortcutTarget.quicklink(1)
        #expect(LaunchaShortcuts.problem(for: key("cmd+f5"), target: .quicklink(0), in: config) == nil)
        #expect(LaunchaShortcuts.problem(for: key("cmd+f5"), target: b, in: config) == "⌘F5 already opens A.")
        #expect(LaunchaShortcuts.problem(for: key("cmd+f1"), target: b, in: config) != nil)
        #expect(LaunchaShortcuts.replaced(by: key("cmd+f7"), target: b, in: config) == "Editor")

        // Like a micro-app, a quicklink takes the key of an app.
        try LaunchaShortcuts.assign(key("cmd+f7"), to: b, in: &config)
        #expect(config.quicklinks[1].hotkey == key("cmd+f7"))
        #expect(config.appHotkeys == [])
        try LaunchaShortcuts.assign(nil, to: b, in: &config)
        #expect(config.quicklinks[1].hotkey == nil)
    }

}
