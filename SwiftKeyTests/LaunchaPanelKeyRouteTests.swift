import AppKit
import XCTest
@testable import SwiftKeyLauncher

@MainActor
final class LaunchaPanelKeyRouteTests: XCTestCase {
    private func route(_ keyCode: UInt16, _ latin: String?, _ flags: NSEvent.ModifierFlags) -> EditCommand {
        EditCommand.classify(keyCode: keyCode, latin: latin, flags: flags)
    }

    private func shortcut(_ keyCode: UInt16, _ latin: String?, _ flags: NSEvent.ModifierFlags) -> LaunchaPanel.Command? {
        LaunchaPanel.command(route(keyCode, latin, flags), latin: latin, flags: flags)
    }

    func testCommandArrowsAndDeletesGoToTheEditor() {
        let editing: [UInt16] = [51, 117, 123, 124, 125, 126]
        let combos: [NSEvent.ModifierFlags] = [.command, [.command, .shift], [.command, .option],
                                               [.command, .shift, .option]]
        for keyCode in editing {
            for flags in combos {
                XCTAssertEqual(route(keyCode, nil, flags), .editor, "key \(keyCode) flags \(flags)")
                XCTAssertEqual(LaunchaPanel.isJumpToFiles(keyCode: keyCode, flags: flags, composing: false),
                               keyCode == 125 && flags == .command)
                XCTAssertFalse(LaunchaPanel.isJumpToFiles(keyCode: keyCode, flags: flags, composing: true))
            }
        }
    }

    func testPlainEditingIsNotTouched() {
        XCTAssertEqual(route(0, "a", []), .notCommand)
        XCTAssertEqual(route(51, nil, []), .notCommand)
        XCTAssertEqual(route(123, nil, .shift), .notCommand)
        XCTAssertEqual(route(51, nil, .option), .notCommand)
    }

    func testTextCommandsAndReveal() {
        XCTAssertEqual(route(9, "v", .command), .text(#selector(NSText.paste(_:))))
        XCTAssertEqual(route(6, "z", [.command, .shift]), .text(NSSelectorFromString("redo:")))
        XCTAssertEqual(shortcut(36, nil, .command), .reveal)
        XCTAssertEqual(shortcut(76, nil, .command), .reveal)
        XCTAssertEqual(route(36, nil, [.command, .shift]), .other)
        XCTAssertNil(shortcut(36, nil, [.command, .shift]))
    }

    func testAppCommandsAreSwallowed() {
        let panel = LaunchaPanel()
        XCTAssertTrue(panel.swallowsOtherCommandKeys)
        XCTAssertTrue(panel.dismissesOnCommandW)
        XCTAssertEqual(route(12, "q", .command), .other)
        XCTAssertNil(shortcut(12, "q", .command))
        XCTAssertEqual(route(13, "w", .command), .close)
        XCTAssertEqual(shortcut(43, ",", .command), .settings)
        XCTAssertEqual(route(4, "h", .command), .other)
        XCTAssertNil(shortcut(4, "h", .command))
    }
}

