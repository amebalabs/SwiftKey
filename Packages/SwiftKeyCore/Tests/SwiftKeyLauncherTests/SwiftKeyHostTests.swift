import SwiftKeyCore
@testable import SwiftKeyLauncher
import XCTest

@MainActor
final class SwiftKeyHostTests: XCTestCase {
    func testMenuKeyRefusedByLauncherEditorsBeforeSaving() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(presentsWindows: false, store: ConfigStore(url: url))
        let key = try XCTUnwrap(Hotkey(string: "ctrl+option+t"))
        let id = UUID()
        var item = Item.app("s", "Safari", "com.apple.Safari")
        item.id = id.uuidString
        model.menuItems = [.group("g", "Group", [item])]
        model.menuKeys = [(id, key)]
        XCTAssertTrue(try XCTUnwrap(model.menuConflict(for: key)).contains("Safari"))
        XCTAssertThrowsError(try model.addQuicklink(Quicklink(name: "Docs", link: "https://example.org", hotkey: key)))
        XCTAssertThrowsError(try model.setWindowHotkey(.center, hotkey: key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        model.menuKeys = []
        XCTAssertNil(model.menuConflict(for: key))
    }

    func testSoundTracksMenuAndSearchHandoff() {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(presentsWindows: false, store: ConfigStore(url: url))
        var config = LauncherConfig()
        config.playSound = false
        model.apply(config)
        model.prepareSound(true, for: .menu)
        model.prepareSound(true, for: .menu)
        model.prepareSound(true, for: .search)
        model.prepareSound(false, for: .menu)
        XCTAssertEqual(model.soundSources, [.search])
        model.prepareSound(false, for: .search)
        XCTAssertTrue(model.soundSources.isEmpty)
    }

    func testMenuShortcutPrioritySurvivesChangesAndWake() throws {
        let service = HotkeyService(register: { _, _ in .active })
        let key = try XCTUnwrap(Hotkey(string: "cmd+shift+n"))
        var config = LauncherConfig()
        let empty = HotkeyAssignments(config)
        service.apply(empty, menu: [key, key])
        XCTAssertEqual(service.status(.menu(0)), .active)
        guard case .failed = service.status(.menu(1)) else { return XCTFail("duplicate registered") }
        config.alternateLeader = key
        service.apply(HotkeyAssignments(config), menu: [key, key])
        service.reregisterAll()
        XCTAssertEqual(service.status(.alternateLeader), .active)
        guard case .failed = service.status(.menu(0)) else { return XCTFail("leader lost priority") }
        service.apply(nil, menu: [key])
        XCTAssertEqual(service.status(.menu(0)), .inactive)
        service.apply(empty, menu: [key])
        XCTAssertEqual(service.status(.menu(0)), .active)
        XCTAssertEqual(HotkeyService.Slot(rawValue: HotkeyService.Slot.menu(17).rawValue), .menu(17))
    }

    func testLauncherSettingsCannotOverwriteAnExternalEdit() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ConfigStore(url: url)
        try store.write(LauncherConfig())
        let external = Data("{".utf8)
        try external.write(to: url)
        XCTAssertThrowsError(try store.write(LauncherConfig()))
        XCTAssertEqual(try Data(contentsOf: url), external)
    }

    func testEveryBundledGalleryFileMatchesItsListing() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/micro-apps/gallery")
        let gallery = try MicroAppGallery.decode(Data(contentsOf: root.appendingPathComponent("catalog.json")))
        XCTAssertEqual(gallery.listings.count, 10)
        for listing in gallery.listings {
            let data = try Data(contentsOf: root.appendingPathComponent(listing.fileName))
            XCTAssertTrue(listing.supports(tingVersion: "0.7.37"))
            _ = try listing.validate(data)
            XCTAssertThrowsError(try listing.validate(data + Data([0x0a])))
        }
    }
}
