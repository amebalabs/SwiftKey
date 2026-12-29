import BobukCore
// Reads, writes and watches the config file (`~/Library/Application Support/SwiftKey/launcher.json`, or `$SWIFTKEY_CONFIG`).
import BobukSystem
import Foundation
import SwiftKeyCore

@MainActor
final class ConfigStore {
    enum LoadError: Error {
        case missing
        case unreadable(String)
        case invalid(LauncherConfigError)

        var message: String {
            switch self {
            case .missing: "The config file is missing. SwiftKey keeps the last good settings."
            case .unreadable(let reason): "Cannot read the config file: \(reason)"
            case .invalid(.invalidFormat(let reason)): "Launcher configuration error: \(reason)"
            case .invalid(.unsupportedVersion(let version)): "Launcher configuration version \(version) needs a newer SwiftKey."
            }
        }
    }

    /// `write` refuses while the file on disk does not load: saving would replace every binding
    /// in it with the defaults or the last good settings.
    struct WriteRefused: LocalizedError {
        let reason: String
        var errorDescription: String? {
            (reason.hasSuffix(".") ? reason : reason + ".") + " SwiftKey saves nothing over the file until it is fixed."
        }
    }

    let url: URL
    private var lastRead: Data?
    private var watcher: FileWatcher?
    /// Why the last load failed when the file exists but does not load; `write` refuses until a
    /// load succeeds or the file is gone.
    private(set) var brokenFile: LoadError?

    init(url: URL = ConfigStore.defaultURL()) {
        self.url = url
    }

    /// `$SWIFTKEY_CONFIG` when set (handy for manual checks), else `~/Library/Application Support/SwiftKey/launcher.json`.
    nonisolated static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["SWIFTKEY_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath).standardizedFileURL.appendingPathExtension("launcher.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SwiftKey/launcher.json")
    }

    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }

    var fileExists: Bool { FileManager.default.fileExists(atPath: url.path) }

    func load() -> Result<LauncherConfig, LoadError> {
        let result = read()
        switch result {
        case .success, .failure(.missing): brokenFile = nil
        case .failure(let error): brokenFile = error
        }
        return result
    }

    private func read() -> Result<LauncherConfig, LoadError> {
        guard fileExists else { lastRead = nil; return .failure(.missing) }
        let data: Data
        do {
            data = try Data(contentsOf: url)
            lastRead = data
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
        do {
            return .success(try LauncherConfigCodec.decode(data))
        } catch let error as LauncherConfigError {
            return .failure(.invalid(error))
        } catch {
            return .failure(.unreadable(error.localizedDescription))
        }
    }

    /// Atomic write; creates the directory when needed. Refused while the file does not load.
    /// A symlinked config stays a link: the write replaces the file it points to.
    func write(_ config: LauncherConfig) throws {
        if let brokenFile { throw WriteRefused(reason: brokenFile.message) }
        if fileExists {
            guard try Data(contentsOf: url) == lastRead else {
                throw WriteRefused(reason: "Launcher preferences changed on disk. Reload before saving.")
            }
        } else if lastRead != nil {
            throw WriteRefused(reason: "Launcher preferences were removed. Reload before saving.")
        }
        let target = try Self.writeTarget(for: url)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = LauncherConfigCodec.encode(config)
        try data.write(to: target, options: .atomic)
        lastRead = data
        watchFile()
    }

    /// The file a save replaces: `url` with its chain of symlinks followed. An atomic write to the
    /// link itself would swap the link for a plain file, cutting off a config kept in a dotfiles
    /// repository. A dangling link is followed too, so the save creates the file it names.
    /// Throws `ELOOP` for a loop or a chain longer than `MAXSYMLINKS`.
    nonisolated static func writeTarget(for url: URL) throws -> URL {
        var target = url.standardizedFileURL
        for _ in 0...32 {
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: target.path) else {
                return target
            }
            // `..` counts from the link's real folder, as the kernel resolves it. The folder exists, so
            // resolve it first: standardizedFileURL collapses `..` lexically when the file does not.
            target = (destination.hasPrefix("/")
                ? URL(fileURLWithPath: destination)
                : target.deletingLastPathComponent().resolvingSymlinksInPath()
                    .appendingPathComponent(destination)).standardizedFileURL
        }
        throw POSIXError(.ELOOP)
    }

    /// Watches the directory (editors often replace the file) and the file itself (in-place saves),
    /// coalescing the burst of events of one save.
    func watch(onChange: @escaping () -> Void) {
        watcher = FileWatcher(url: url, onChange: onChange)
    }

    /// The atomic write replaced the watched file: watch the new one.
    private func watchFile() {
        watcher?.fileWasReplaced()
    }
}
