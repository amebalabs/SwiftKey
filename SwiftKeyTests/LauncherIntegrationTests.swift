import SwiftKeyCore
import XCTest
@testable import SwiftKey

@MainActor
final class LauncherIntegrationTests: XCTestCase {
    private func temporaryMenu(_ text: String) throws -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("menu.yaml")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private let valid = "- key: g\n  title: Search\n  action: panel://launcha\n"

    func testFilteredAndExternallyModifiedMenusStayIntact() async throws {
        for text in [valid + "- key: tooLong\n  title: Bad\n  action: panel://chatta\n",
                     valid + "  hotkey: ctrl+unknownkey\n", valid] {
            let url = try temporaryMenu(text)
            let manager = ConfigManager(configURL: url)
            let items = try await manager.loadConfig().get()
            if text == valid { try "broken: [".write(to: url, atomically: true, encoding: .utf8) }
            let before = try Data(contentsOf: url)
            if case .success = await manager.saveMenuItems(items) { XCTFail("Overwrote a changed or filtered menu") }
            XCTAssertEqual(try Data(contentsOf: url), before)
        }
    }

    func testActionsRoundTripAndSearchKeepsTheYAMLPath() async throws {
        let url = try temporaryMenu(valid + """
        - key: tab
          title: Windows
          submenu:
            - key: f24
              title: Tile Left
              action: window://left-half
            - key: s
              title: Workspace
              action: layout://Work Desk
        """)
        let manager = ConfigManager(configURL: url)
        let items = try await manager.loadConfig().get()
        let tree = MenuItemTree.build(items)
        XCTAssertTrue(tree.problems.isEmpty)
        XCTAssertTrue(LaunchaMenuCandidate.from(tree.items).contains { $0.path == ["tab", "f24"] })
        XCTAssertEqual(LauncherAction("window://left-half"), .window(.leftHalf))
        XCTAssertEqual(LauncherAction("layout://Work Desk"), .layout("Work Desk"))
        XCTAssertNil(LauncherAction("panel://unknown"))
        XCTAssertNil(LauncherAction("window://unknown"))
        try await manager.saveMenuItems(items).get()
        try await manager.saveMenuItems(items).get()
        let reloaded = try await manager.loadConfig().get()
        XCTAssertEqual(reloaded.last?.submenu?.last?.action, "layout://Work Desk")
    }

    func testArrowsSkipHiddenRowsAndReturnHonorsExplicitBinding() async {
        let manager = KeyboardManager()
        let child = MenuItem(key: "a", title: "Child", action: "panel://chatta")
        manager.menuState.rootMenu = [
            MenuItem(key: "h", title: "Hidden", hidden: true, submenu: [child]),
            MenuItem(key: "g", title: "Group", submenu: [child]),
            MenuItem(key: "w", title: "Windows", submenu: [child])
        ]
        _ = await manager.handleKey(key: "up")
        XCTAssertEqual(manager.menuState.selectedItem?.key, "w")
        _ = await manager.handleKey(key: "right")
        let selected = await manager.handleKey(key: "return")
        XCTAssertEqual(selected, .submenuPushed(title: "Group"))
        XCTAssertNil(manager.menuState.selectedID)
        manager.menuState.reset()
        manager.menuState.rootMenu.append(MenuItem(key: "return", title: "Explicit", submenu: [child]))
        _ = await manager.handleKey(key: "down")
        let explicit = await manager.handleKey(key: "return")
        XCTAssertEqual(explicit, .submenuPushed(title: "Explicit"))
    }
}

extension LauncherIntegrationTests {
    func testSavePreservesSymlinkAndRejectsStaleEditor() async throws {
        let file = try temporaryMenu(valid)
        let link = file.deletingLastPathComponent().appendingPathComponent("linked.yaml")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let manager = ConfigManager(configURL: link)
        let original = try await manager.loadConfig().get()
        try await manager.saveMenuItems(original, replacing: original).get()
        XCTAssertEqual(link.resolvingSymlinksInPath(), file.resolvingSymlinksInPath())
        let changed = valid.replacingOccurrences(of: "Search", with: "Edited outside SwiftKey")
        try changed.write(to: file, atomically: true, encoding: .utf8)
        _ = try await manager.loadConfig().get()
        if case .success = await manager.saveMenuItems(original, replacing: original) {
            XCTFail("A stale editor replaced a newer revision")
        }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), changed)
    }

    func testExternalLinkCannotInvokePanelOrRearrangeWindows() {
        for action in ["panel://clipbawd", "window://maximize", "layout://Work Desk"] {
            let item = MenuItem(key: "p", title: "Private", action: action)
            guard case .navigate(_, let hint) = DeepLinkHandler.resolve(["p"], in: [item]) else {
                return XCTFail("Link executed " + action)
            }
            XCTAssertNotNil(hint)
        }
    }

    func testRecordedShiftedNamedKeyWinsOverPlainKey() async {
        let manager = KeyboardManager()
        let child = MenuItem(key: "g", title: "Go", action: "panel://launcha")
        manager.menuState.rootMenu = ["return", "shift+return"].map { MenuItem(key: $0, title: $0, submenu: [child]) }
        let result = await manager.handleKey(key: "return", modifierFlags: .shift)
        XCTAssertEqual(result, .submenuPushed(title: "shift+return"))
        XCTAssertEqual(LauncherAction("panel://selecta"), .legacyMenuImport)
    }

    func testExplicitUppercaseWinsThenShiftBindingThenPlainKey() async {
        let manager = KeyboardManager()
        let child = MenuItem(key: "a", title: "Child", action: "panel://schedule")
        manager.menuState.rootMenu = ["A", "shift+a", "a"].map { MenuItem(key: $0, title: $0, submenu: [child]) }
        for expected in ["A", "shift+a", "a"] {
            let result = await manager.handleKey(key: "A", modifierFlags: .shift)
            XCTAssertEqual(result, .submenuPushed(title: expected))
            manager.menuState.reset()
            manager.menuState.rootMenu.removeFirst()
        }
    }
}
