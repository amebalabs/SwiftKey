import AppKit
import XCTest
import SwiftKeyCore
@testable import SwiftKeyLauncher

/// A config file that exists but does not load is never saved over (#68).
@MainActor
final class ConfigStoreGuardTests: XCTestCase {
    private func directory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ting-config-guard-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testBrokenFileIsNotReplacedByDefaults() throws {
        _ = NSApplication.shared
        let url = try directory().appendingPathComponent("config.json")
        var good = LauncherConfig()
        good.leader = Hotkey(string: "ctrl+p")
        // Older files can contain an item with two conflicting action types.
        let broken = #"{"items":[{"key":"a","label":"A","app":"com.x","url":"https://x"}]}"#
        try Data(broken.utf8).write(to: url)

        let store = ConfigStore(url: url)
        let model = AppModel(presentsWindows: false, store: store, hotkeys: HotkeyService(register: { _, _ in .active }))
        model.reload()
        XCTAssertNotNil(store.brokenFile)
        XCTAssertFalse(model.needsLeader, "A broken file shows its error, not Welcome")
        XCTAssertTrue(model.configError?.contains("saves nothing") == true, model.configError ?? "")

        model.setLeader(Hotkey(string: "f13")!)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), broken, "The broken file stays as written")
        XCTAssertTrue(model.configError?.hasPrefix("Cannot save") == true, model.configError ?? "")

        let before = model.config
        XCTAssertThrowsError(try model.replaceConfig(good))
        XCTAssertEqual(model.config, before)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), broken)

        // Fixed by hand: loads, and saving works again.
        try LauncherConfigCodec.encode(good).write(to: url)
        model.reload()
        XCTAssertNil(store.brokenFile)
        XCTAssertNil(model.configError)
        model.setLeader(Hotkey(string: "f13")!)
        XCTAssertEqual(try LauncherConfigCodec.decode(Data(contentsOf: url)).leader, Hotkey(string: "f13"))
    }

    func testMissingFileCanBeWritten() throws {
        let url = try directory().appendingPathComponent("config.json")
        let store = ConfigStore(url: url)
        guard case .failure(.missing) = store.load() else { return XCTFail("expected a missing file") }
        XCTAssertNil(store.brokenFile)
        try store.write(LauncherConfig())
        guard case .success = store.load() else { return XCTFail("expected the written file to load") }
    }
}
