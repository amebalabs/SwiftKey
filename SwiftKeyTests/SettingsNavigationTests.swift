import AppKit
import SwiftKeyCore
import SwiftUI
import XCTest
@testable import SwiftKey

@MainActor
final class SettingsNavigationTests: XCTestCase {
    func testRoutesRestorePagesAndClearFiltersWithoutRestoringSearchText() throws {
        let suite = "SwiftKey.settings.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let destination = SettingsDestination(defaults: defaults)
        XCTAssertEqual(destination.current.page, .general)
        destination.query = "icloud"
        let item = try XCTUnwrap(SettingsCatalog.search(destination.query).first)
        destination.select(item.page, section: item.id)
        XCTAssertEqual(destination.current, .init(page: .search, section: "folders"))
        XCTAssertEqual(destination.query, "")
        destination.select(.clipbawd)
        destination.back()
        XCTAssertEqual(destination.current.section, "folders")
        destination.forward()
        XCTAssertEqual(destination.current.page, .clipbawd)
        destination.back()
        destination.select(.editor)
        XCTAssertFalse(destination.canGoForward)
        let restored = SettingsDestination(defaults: defaults)
        XCTAssertEqual(restored.current, .init(page: .editor))
        XCTAssertFalse(restored.canGoBack)
    }

    func testMenuEditorKeepsDraftWhenReopened() async throws {
        let config = try XCTUnwrap(AppPaths.current.configOverride)
        let manager = ConfigManager(configURL: config)
        let editor = ConfigEditorViewModel(configManager: manager)
        editor.addMenuItem()
        let draft = try XCTUnwrap(editor.selectedItem)
        let content = ConfigEditorSettingsView(viewModel: editor)
            .environmentObject(manager)
            .environmentObject(SettingsStore())
            .environmentObject(HotkeyCenter())
            .environmentObject(ApprovalGate())
            .environmentObject(MicroAppDirectory())
        for _ in 0..<2 {
            let window = NSWindow(contentViewController: NSHostingController(rootView: content))
            window.isReleasedWhenClosed = false
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            window.close()
            XCTAssertTrue(editor.hasUnsavedChanges)
            XCTAssertEqual(editor.selectedItem?.id, draft.id)
            XCTAssertEqual(editor.menuItems.last?.id, draft.id)
            XCTAssertTrue(editor.canUndo)
        }
    }

    private func splitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for child in view.subviews {
            if let split = splitView(in: child) { return split }
        }
        return nil
    }

    func testSettingsWindowLayout() async throws {
        let suite = "SwiftKey.settings.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let destination = SettingsDestination(defaults: defaults)
        let config = try XCTUnwrap(AppPaths.current.configOverride)
        let directory = ProcessInfo.processInfo.environment["SWIFTKEY_PREVIEW_DIR"]
        for style in [NSAppearance.Name.aqua, .darkAqua] {
            let root = SettingsView(destination: destination)
                .environmentObject(SettingsStore())
                .environmentObject(ConfigManager(configURL: config))
                .environmentObject(HotkeyCenter())
                .environmentObject(ApprovalGate())
                .environmentObject(MicroAppDirectory())
                .environmentObject(SparkleUpdater.shared)
                .environment(AccessibilityAccess())
                .environment(\.colorScheme, style == .aqua ? .light : .dark)
            let controller = NSHostingController(rootView: root)
            controller.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: controller)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: style)
            controller.view.appearance = window.appearance
            let width = style == .aqua ? 1000.0 : 910.0
            let size = CGSize(width: width, height: style == .aqua ? 700 : 600)
            window.setContentSize(size)
            let pages: [SettingsPage] = SettingsPage.allCases + [.search, .general]
            for (index, page) in pages.enumerated() {
                let previewSearch = index >= SettingsPage.allCases.count
                destination.select(page, section: previewSearch && page == .search ? "folders" : nil)
                if previewSearch && page == .general { destination.query = "shortcut" }
                try await Task.sleep(for: .milliseconds(directory == nil ? 55 : 190))
                let view = controller.view
                view.layoutSubtreeIfNeeded()
                XCTAssertLessThanOrEqual(view.fittingSize.width, width + 1, page.title)
                XCTAssertGreaterThan(view.bounds.height, 400, page.title)
                XCTAssertEqual(window.toolbarStyle, .unified, page.title)
                if let split = splitView(in: view) {
                    XCTAssertGreaterThanOrEqual(split.arrangedSubviews.first?.frame.width ?? 0, 200, page.title)
                }
                if let directory {
                    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.effectiveAppearance.performAsCurrentDrawingAppearance {
                        view.cacheDisplay(in: view.bounds, to: bitmap)
                    }
                    let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    let name = (previewSearch ? "find-" : "") + page.id + (style == .aqua ? "-light.png" : "-dark.png")
                    try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name))
                }
            }
        }
    }
}
