import XCTest
import SwiftKeyCore

final class LaunchaShortcutTests: XCTestCase {
    private func key(_ name: String) -> Hotkey { Hotkey(string: name)! }
    private func app(_ name: String, _ hotkey: String) -> AppShortcut {
        AppShortcut(id: "app:" + name, name: name, path: "/Applications/\(name).app", hotkey: key(hotkey))
    }

    func testAllListsAppsMicrosAndPanels() {
        var config = LauncherConfig()
        config.clipbawd.enabled = true
        config.chatta.hotkey = key("cmd+f1")
        config.clipbawd.hotkey = key("cmd+f2")
        config.microHotkeys = [MicroShortcut(micro: "sort", hotkey: key("cmd+f3")), MicroShortcut(micro: "sort", hotkey: key("cmd+f4"))]
        config.appHotkeys = [app("Editor", "cmd+f5")]
        XCTAssertEqual(LaunchaShortcuts.all(in: config), [
            .launcher(.chatta): key("cmd+f1"), .launcher(.clipbawd): key("cmd+f2"),
            .micro("sort"): key("cmd+f3"), .app(id: "app:Editor"): key("cmd+f5"),
        ])
    }

    func testProblemsOwnKeyAndAppReplacement() {
        var config = LauncherConfig()
        config.clipbawd.enabled = true
        config.leader = key("home")
        config.chatta.hotkey = key("cmd+f1")
        config.microHotkeys = [MicroShortcut(micro: "sort", hotkey: key("cmd+f3"))]
        config.appHotkeys = [app("Editor", "cmd+f5")]
        XCTAssertNotNil(LaunchaShortcuts.problem(for: key("home"), target: .micro("sort"), in: config))
        XCTAssertNotNil(LaunchaShortcuts.problem(for: key("cmd+f1"), target: .micro("sort"), in: config))
        XCTAssertNotNil(LaunchaShortcuts.problem(for: key("cmd+f3"), target: .launcher(.chatta), in: config))
        XCTAssertNil(LaunchaShortcuts.problem(for: key("cmd+f1"), target: .launcher(.chatta), in: config))
        XCTAssertNil(LaunchaShortcuts.problem(for: key("cmd+f3"), target: .micro("sort"), in: config))
        XCTAssertNil(LaunchaShortcuts.problem(for: key("cmd+f5"), target: .micro("sort"), in: config))
        XCTAssertEqual(LaunchaShortcuts.replaced(by: key("cmd+f5"), target: .micro("sort"), in: config), "Editor")
        XCTAssertNil(LaunchaShortcuts.replaced(by: key("cmd+f5"), target: .app(id: "app:Editor"), in: config))
    }

    func testAssignFreesAppsAndRefusalChangesNothing() throws {
        var config = LauncherConfig()
        config.clipbawd.enabled = true
        config.leader = key("home")
        config.appHotkeys = [app("Editor", "cmd+f5")]
        try LaunchaShortcuts.assign(key("cmd+f5"), to: .launcher(.clipbawd), in: &config)
        XCTAssertEqual(config.clipbawd.hotkey, key("cmd+f5"))
        XCTAssertEqual(config.appHotkeys, [])
        let before = config
        XCTAssertThrowsError(try LaunchaShortcuts.assign(key("cmd+f5"), to: .micro("sort"), in: &config))
        XCTAssertThrowsError(try LaunchaShortcuts.assign(key("cmd+f6"), to: .app(id: "app:Editor"), in: &config))
        XCTAssertEqual(config, before)
        try LaunchaShortcuts.assign(key("cmd+f6"), to: .micro("sort"), in: &config)
        try LaunchaShortcuts.assign(nil, to: .launcher(.clipbawd), in: &config)
        XCTAssertEqual(config.microHotkeys, [MicroShortcut(micro: "sort", hotkey: key("cmd+f6"))])
        XCTAssertNil(config.clipbawd.hotkey)
    }

    func testQuicklinksWithTheSameLinkAreTargetedByIndex() throws {
        var config = LauncherConfig()
        config.clipbawd.enabled = true
        config.quicklinks = [
            Quicklink(name: "Safari", link: "https://a.com", openWith: "com.apple.Safari", hotkey: key("cmd+f6")),
            Quicklink(name: "Chrome", link: "https://a.com", openWith: "com.google.Chrome", hotkey: key("cmd+f7")),
        ]
        let all = LaunchaShortcuts.all(in: config)
        XCTAssertEqual(all[.quicklink(0)], key("cmd+f6"))
        XCTAssertEqual(all[.quicklink(1)], key("cmd+f7"))

        XCTAssertNil(LaunchaShortcuts.problem(for: key("cmd+f7"), target: .quicklink(1), in: config))
        XCTAssertEqual(LaunchaShortcuts.problem(for: key("cmd+f6"), target: .quicklink(1), in: config), "⌘F6 already opens Safari.")
        XCTAssertNil(LaunchaShortcuts.problem(for: key("cmd+f6"), target: .quicklink(0), in: config))
        XCTAssertEqual(LaunchaShortcuts.problem(for: key("cmd+f7"), target: .quicklink(0), in: config), "⌘F7 already opens Chrome.")

        try LaunchaShortcuts.assign(key("cmd+f8"), to: .quicklink(1), in: &config)
        XCTAssertEqual(config.quicklinks[0].hotkey, key("cmd+f6"))
        XCTAssertEqual(config.quicklinks[1].hotkey, key("cmd+f8"))
        let before = config
        try LaunchaShortcuts.assign(key("cmd+f9"), to: .quicklink(2), in: &config)
        XCTAssertEqual(config, before)

        config.quicklinks[0].link = "https://b.com"
        XCTAssertEqual(LaunchaShortcuts.all(in: config)[.quicklink(0)], key("cmd+f6"))
    }

    func testOutOfRangeQuicklinkKeepsTheAppShortcut() throws {
        var config = LauncherConfig()
        config.clipbawd.enabled = true
        config.appHotkeys = [app("Editor", "cmd+f5")]
        config.quicklinks = [Quicklink(name: "Safari", link: "https://a.com", hotkey: key("cmd+f6"))]
        let before = config
        try LaunchaShortcuts.assign(key("cmd+f5"), to: .quicklink(1), in: &config)
        try LaunchaShortcuts.assign(nil, to: .quicklink(-1), in: &config)
        XCTAssertEqual(config, before)
        XCTAssertEqual(config.appHotkeys, [app("Editor", "cmd+f5")])

        try LaunchaShortcuts.assign(key("cmd+f5"), to: .quicklink(0), in: &config)
        XCTAssertEqual(config.quicklinks[0].hotkey, key("cmd+f5"))
        XCTAssertEqual(config.appHotkeys, [])
    }
}
