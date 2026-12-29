import AppKit
import SwiftKeyCore
import SwiftUI
import XCTest
import Yams
@testable import SwiftKey
@testable import SwiftKeyLauncher

@MainActor
final class MenuSequenceTests: XCTestCase {
    private let original = MenuItem(key: "x", title: "Build", action: "shell://make", sticky: true,
                                    hidden: true, hotkey: "cmd+shift+b")

    func testDraftValidatesLayoutAndQuicklinkWithoutRewritingMenu() throws {
        let manager = ConfigManager()
        let editor = ConfigEditorViewModel(configManager: manager)
        let key = try XCTUnwrap(Hotkey(string: "ctrl+option+t"))
        let leaf = MenuItem(key: "w", title: "Desk", action: "layout://Work", hotkey: key.string)
        editor.menuItems = [MenuItem(key: "g", title: "Group", submenu: [leaf])]
        editor.hasUnsavedChanges = true
        manager.launcherConfig.quicklinks = [Quicklink(name: "Docs", link: "https://example.org", hotkey: key)]
        editor.validateAll()
        XCTAssertEqual(Set(editor.validationErrors[leaf.id]?.map(\.field) ?? []), ["action", "hotkey"])
        manager.launcherConfig.quicklinks = []
        manager.launcherConfig.windowManagement.layouts = [WindowLayout(name: "Work", windows: [])]
        try WindowLayoutRules.rename("Work", to: "Office", in: &manager.launcherConfig)
        editor.validateAll()
        XCTAssertTrue(editor.validationErrors.isEmpty)
        XCTAssertTrue(editor.hasUnsavedChanges)
        XCTAssertEqual(editor.menuItems.first?.submenu?.first?.action, "layout://Work")
    }

    func testMovingLastChildOutOfBatchLeavesAnEditableGroup() throws {
        let action = MenuItem(key: "x", title: "Action", action: "shell://date")
        let group = MenuItem(key: "g", title: "Group", batch: true, submenu: [action])
        let moved = try MenuSequence.placing(action, at: ["x"], in: [group], moving: true)
        XCTAssertEqual(moved.first?.submenu, [])
        XCTAssertNil(moved.first?.batch)
        XCTAssertEqual(moved.last?.id, action.id)
    }

    func testRecordFullPathPreservesItemAndGroupMetadata() throws {
        let group = MenuItem(key: "d", title: "Developer", sticky: true, submenu: [])
        let tree = try MenuSequence.placing(original, at: ["d", "Space", "X"], in: [group, original], moving: true)
        XCTAssertEqual(tree.count, 1)
        XCTAssertEqual(tree[0].id, group.id)
        XCTAssertEqual(tree[0].sticky, true)
        let rows = MenuSequence.rows(tree)
        XCTAssertEqual(rows.last?.keys, ["d", "space", "X"])
        var moved = original
        moved.key = "X"
        XCTAssertEqual(rows.last?.item, moved)
        XCTAssertTrue(try XCTUnwrap(rows.last).matches("developer make"))
        XCTAssertTrue(try XCTUnwrap(rows.last).matches("d space X"))
        XCTAssertFalse(try XCTUnwrap(rows.last).matches("calendar"))
        let renamed = try MenuSequence.placing(group, at: ["f5"], in: tree, moving: true)
        XCTAssertEqual(MenuSequence.rows(renamed).last?.keys, ["f5", "space", "X"])
    }

    func testConflictsNeverOverwriteAnActionOrMoveAGroupInsideItself() throws {
        let group = MenuItem(key: "Space", title: "Work", submenu: [original])
        let batch = MenuItem(key: "b", title: "Batch", batch: true, submenu: [MenuItem(key: "s", title: "Child")])
        let menu = [group, batch, MenuItem(key: "x", title: "Root", action: "panel://schedule")]
        for path in [["space"], ["space", "x"], ["b", "p"], ["x", "a"], ["?"], [], ["escape"]] {
            XCTAssertThrowsError(try MenuSequence.placing(MenuItem(key: "", title: "Other"), at: path, in: menu))
        }
        XCTAssertThrowsError(try MenuSequence.placing(group, at: ["space", "f"], in: menu, moving: true))
        XCTAssertEqual(try MenuSequence.placing(group, at: ["space"], in: menu, moving: true), menu)
    }

    func testMigrationReviewReassignsConflictsAndRoundTripsThroughYAML() throws {
        let legacy: [PanelItem] = [
            .group("w", "Work", [.open("s", "Schedule", .schedule), .layout("d", "Desk", "Desk")]),
            .app("x", "Safari", "com.apple.Safari"), .micro("m", "Tool", "tool"),
            .url("shift+g", "Docs", "https://example.com"), .window("l", "Left", .leftHalf),
            PanelItem(key: "z", label: "Future", action: .unsupported(field: "shell", value: "echo surprise"))
        ]
        var entries = LegacyMenuEntry.read(legacy)
        let preview = LegacyMenuEntry.review(entries, in: [original])
        XCTAssertEqual(preview.issues.count, 2)
        XCTAssertEqual(preview.menu.first, original)
        XCTAssertEqual(preview.menu[1].title, "Work")
        entries[2].keys = ["w", "a"]
        let result = LegacyMenuEntry.review(entries, in: [original])
        XCTAssertEqual(result.added.count, 6)
        XCTAssertEqual(result.issues.count, 1)
        let yaml = try YAMLEncoder().encode(result.menu)
        let restored = try YAMLDecoder().decode([MenuItem].self, from: yaml)
        let rows = MenuSequence.rows(restored)
        XCTAssertEqual(rows.first(where: { $0.keys == ["w", "a"] })?.item.action, "launch://com.apple.Safari")
        XCTAssertEqual(rows.first(where: { $0.keys == ["G"] })?.item.action, "open://https://example.com")
        XCTAssertEqual(rows.compactMap(\.item.action), ["shell://make", "panel://schedule", "layout://Desk",
                                                      "launch://com.apple.Safari", "micro://tool", "open://https://example.com", "window://left-half"])
        XCTAssertTrue(MenuItemTree.build(restored).problems.isEmpty)
        XCTAssertTrue(LegacyMenuEntry.review(LegacyMenuEntry.read(legacy), in: restored).added.isEmpty)
    }

    func testSequenceEditIsOneUndoableDraftWithoutApproval() throws {
        let manager = ConfigManager(configURL: try XCTUnwrap(AppPaths.current.configOverride))
        let model = ConfigEditorViewModel(configManager: manager)
        model.menuItems = [original]
        let tree = try MenuSequence.placing(original, at: ["d", "g", "s"], in: [original], moving: true)
        model.applySequenceEdit(tree, selecting: original.id)
        XCTAssertEqual(model.selectedItemPath, IndexPath(indexes: [0, 0, 0]))
        XCTAssertTrue(model.hasUnsavedChanges)
        XCTAssertTrue(model.typedCommands.isEmpty)
        model.undo()
        XCTAssertEqual(model.menuItems, [original])
        model.redo()
        XCTAssertEqual(model.menuItems, tree)
        XCTAssertEqual(model.selectedItem?.id, original.id)
    }

    func testScheduleSelectionStaysAtRootAndWrapsInVisualOrder() {
        let state = MenuState()
        state.rootMenu = [MenuItem(key: "g", title: "Go"), original]
        let events = ["current", "next"]
        state.moveSelection(by: 1, events: events)
        XCTAssertEqual(state.selectedItem?.title, "Go")
        state.moveSelection(by: 1, events: events)
        XCTAssertEqual(state.selectedEventID, "current")
        XCTAssertNil(state.selectedItem)
        state.moveSelection(by: 1, events: events, above: true, jump: true)
        XCTAssertEqual(state.selectedItem?.title, "Go")
        state.moveSelection(by: -1, events: events, above: true)
        XCTAssertEqual(state.selectedEventID, "next")
        state.push(key: "g", title: "Go", items: [])
        XCTAssertNil(state.selectedEventID)
    }

    #if DEBUG
    func testCalendarInMainOverlay() async throws {
        let model = ScheduleModel(service: MockScheduleService())
        let controller = ScheduleController(model: model, presentsWindow: false, openURL: { _ in false })
        var config = LauncherConfig()
        config.schedule.showInSelecta = true
        controller.configure(config)
        await model.refresh()
        let schedule = MenuSchedule(controller: controller)
        schedule.show()
        defer { schedule.hide() }
        XCTAssertEqual(schedule.eventIDs.count, 2)
        let state = MenuState()
        state.rootMenu = [MenuItem(key: "d", title: "Developer", submenu: [original]),
                          MenuItem(key: "s", title: "Search", action: "panel://launcha"),
                          MenuItem(key: "c", title: "Clipboard History", action: "panel://clipbawd")]
        state.moveSelection(by: 1, events: schedule.eventIDs, jump: true)
        let settings = SettingsStore()
        let initial = settings.useHorizontalOverlayLayout
        defer { settings.useHorizontalOverlayLayout = initial }
        for horizontal in [true, false] {
            settings.useHorizontalOverlayLayout = horizontal
            let view = OverlayView(state: state, schedule: schedule)
                .environmentObject(settings).environmentObject(KeyboardManager())
            try await render(view, width: horizontal ? 660 : 410, name: horizontal ? "horizontal" : "vertical")
        }
    }
    #endif

    func testEditorListAndImportLayout() async throws {
        let manager = ConfigManager(configURL: try XCTUnwrap(AppPaths.current.configOverride))
        let model = ConfigEditorViewModel(configManager: manager)
        model.menuItems = [MenuItem(key: "d", title: "Developer", submenu: [original]),
                           MenuItem(key: "s", title: "Search", action: "panel://launcha"),
                           MenuItem(key: "c", title: "Clipboard History", action: "panel://clipbawd")]
        model.showsList = true
        let content = ConfigEditorBaseView(viewModel: model, showingImportDialog: .constant(false),
                                           showingValidationPanel: .constant(false))
        try await render(content, width: 666, name: "list")
        let entries = LegacyMenuEntry.read([.open("c", "Chat", .chatta), .open("m", "My Schedule", .schedule),
                                            .app("b", "Safari", "com.apple.Safari")])
        try await render(LegacyMenuReview(model: model, entries: entries), width: 630, name: "import")
    }

    private func render(_ content: some View, width: CGFloat, name: String) async throws {
        let controller = NSHostingController(rootView: content.background(Color(nsColor: .windowBackgroundColor)))
        controller.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(CGSize(width: width, height: 440))
        let view = controller.view
        try await Task.sleep(for: .milliseconds(200))
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1)
        guard let directory = ProcessInfo.processInfo.environment["SWIFTKEY_PREVIEW_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
