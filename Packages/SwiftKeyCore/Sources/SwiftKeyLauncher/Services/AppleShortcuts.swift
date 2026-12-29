import BobukCore
// The shortcuts of the macOS Shortcuts app, through its command-line tool. Listing reads only
// names and identifiers; running hands the identifier to `shortcuts run`.
import Foundation
import SwiftKeyCore

enum AppleShortcuts {
    static let tool = "/usr/bin/shortcuts"

    /// Every shortcut, or none when the tool is missing or fails.
    static func list() async -> [AppleShortcut] {
        guard FileManager.default.isExecutableFile(atPath: tool) else { return [] }
        let outcome = await ChildProcess.run(ChildProcessRequest(
            executable: tool, arguments: ["list", "--show-identifiers"], timeLimit: 10))
        guard outcome.end == .exited(0) else { return [] }
        return AppleShortcut.parse(outcome.stdoutText)
    }
}
