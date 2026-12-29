import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct SystemSoundsTests {
    @Test func listsSoundFilesSortedWithoutExtension() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ting-sounds-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for file in ["Tink.aiff", "Glass.aiff", "Pop.AIFF", "Blow.caf", "notes.txt", "README", ".Hidden.aiff"] {
            try Data().write(to: folder.appendingPathComponent(file))
        }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Sub"), withIntermediateDirectories: false)
        // A directory with a sound extension is not a sound.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Folder.aiff"), withIntermediateDirectories: false)
        #expect(SystemSounds.names(in: folder) == ["Blow", "Glass", "Pop", "Tink"])
    }

    @Test func missingFolderGivesEmptyList() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("ting-no-such-\(UUID().uuidString)")
        #expect(SystemSounds.names(in: missing).isEmpty)
    }

    @Test func findsNamedSoundInFirstFolderThatHasIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ting-sounds-\(UUID().uuidString)")
        let user = root.appendingPathComponent("user"), system = root.appendingPathComponent("system")
        for folder in [user, system] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: system.appendingPathComponent("Tink.aiff"))
        try Data().write(to: system.appendingPathComponent("Glass.aiff"))
        try Data().write(to: user.appendingPathComponent("Glass.wav"))
        // A directory with a sound extension is not a sound.
        try FileManager.default.createDirectory(at: user.appendingPathComponent("Tink.aiff"), withIntermediateDirectories: false)
        #expect(SystemSounds.url(named: "Tink", in: [user, system])?.lastPathComponent == "Tink.aiff")
        #expect(SystemSounds.url(named: "Tink", in: [user, system])?.deletingLastPathComponent().lastPathComponent == "system")
        #expect(SystemSounds.url(named: "Glass", in: [user, system])?.lastPathComponent == "Glass.wav")
        #expect(SystemSounds.url(named: "Nope", in: [user, system]) == nil)
        #expect(SystemSounds.url(named: "", in: [user, system]) == nil)
    }

    @Test func defaults() {
        #expect(SystemSounds.defaultFolder.path == "/System/Library/Sounds")
        #expect(SystemSounds.defaultName == "Purr")
    }
}
