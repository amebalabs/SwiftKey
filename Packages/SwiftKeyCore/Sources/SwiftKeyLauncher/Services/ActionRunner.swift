import BobukCore
// Runs a binding or a launcha result: opens an app (or brings it to the front), a URL or a file.
// Every open reports a `LaunchOutcome`, so the caller can count successful launches once.
import AppKit
import SwiftKeyCore

/// What launcha needs to open its results. `ActionRunner` is the real one; tests use a fake.
@MainActor
protocol LaunchaOpening: AnyObject {
    /// Opens the app at `url` (the retained bundle URL from the index), or activates it.
    func openApp(at url: URL, name: String) async -> LaunchOutcome
    /// Opens a file or folder with its usual app.
    func openFile(_ url: URL, name: String) async -> LaunchOutcome
    /// Sends a saved-site deep link explicitly to Lowkey, not to an arbitrary URL handler.
    func openLowkeySite(_ url: URL, name: String) async -> LaunchOutcome
    /// Opens a System Settings pane by its `x-apple.systempreferences:` URL.
    func openSettingsPane(_ url: URL, name: String) async -> LaunchOutcome
    /// Starts a shortcut of the Shortcuts app by its identifier, without waiting for it to finish.
    func runShortcut(id: String, name: String) async -> LaunchOutcome
    /// Opens a quicklink with its app, or with the default app of its link.
    func openQuicklink(_ link: Quicklink) async -> LaunchOutcome
    /// Shows the item in Finder. Never counts as a launch.
    func reveal(_ url: URL) -> LaunchOutcome
}

extension LaunchaOpening {
    func openLowkeySite(_ url: URL, name: String) async -> LaunchOutcome { .failed }
    func openSettingsPane(_ url: URL, name: String) async -> LaunchOutcome { .failed }
    func runShortcut(id: String, name: String) async -> LaunchOutcome { .failed }
    func openQuicklink(_ link: Quicklink) async -> LaunchOutcome { .failed }
}

@MainActor
final class ActionRunner: LaunchaOpening {
    typealias SubmitApplication = (URL, @escaping @Sendable (Error?) -> Void) -> Void

    /// Reports a short, user-facing error. Never throws or crashes.
    var onError: ((String) -> Void)?
    var onPlaySound: (() -> Void)?
    private let submitApplication: SubmitApplication
    private let locateLowkey: () -> URL?
    private let launchLowkey: (URL, URL) async throws -> Void

    init(locateLowkey: (() -> URL?)? = nil, launchLowkey: ((URL, URL) async throws -> Void)? = nil,
         submitApplication: SubmitApplication? = nil) {
        self.submitApplication = submitApplication ?? { url, completion in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                completion(error)
            }
        }
        self.locateLowkey = locateLowkey ?? { LowkeyIntegration.applicationURL() }
        self.launchLowkey = launchLowkey ?? { url, app in
            let configuration = NSWorkspace.OpenConfiguration()
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
        }
    }

    private func runControl(at helper: URL, arguments: [String]) async throws -> Bool {
        let process = Process()
        process.executableURL = helper
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { done in
            process.terminationHandler = { child in
                done.resume(returning: child.terminationReason == .exit && child.terminationStatus == 0)
            }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
    }

    /// Brings a running app to the front and asks it to reopen its window.
    /// Many apps (WhatsApp, 1Password) keep running after their last window closes.
    /// `activate` alone does not send them the reopen event, so they stay active with no window.
    /// An open request through Launch Services sends that event, as a Dock click does.
    func tryActivation(bundleURL: URL?, activate: () -> Bool) -> Bool {
        guard activate() else { return false }
        // The app is already in front, so a failed reopen request needs no error.
        if let bundleURL { submitApplication(bundleURL) { _ in } }
        onPlaySound?()
        return true
    }

    /// The app of an `app` binding: by its path when the binding holds one, else by bundle ID.
    static func appURL(_ target: String) -> URL? {
        if let path = PanelItem.appPath(target) {
            return FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil
        }
        return target.isEmpty ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: target)
    }

    /// Hides the app at `url` when it is frontmost, so its hotkey toggles it. False when it is not frontmost.
    func hideIfFrontmost(_ url: URL) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleURL == url else { return false }
        // `hide()` can report false although the app hides; opening it then would show it again.
        _ = front.hide()
        return true
    }

    func openApp(at url: URL, name: String) async -> LaunchOutcome {
        let running = NSWorkspace.shared.runningApplications.first { $0.bundleURL == url }
        if let running, tryActivation(bundleURL: url, activate: { running.activate(options: []) }) {
            return .activated
        }
        let error: Error? = await withCheckedContinuation { done in
            submitApplication(url) { error in done.resume(returning: error) }
            // Launch Services has the request. Sound can start while the app is opening.
            onPlaySound?()
        }
        if let error {
            onError?("\(name): \(error.localizedDescription)")
            return .failed
        }
        return running == nil ? .opened : .activated
    }

    func openFile(_ url: URL, name: String) async -> LaunchOutcome {
        onPlaySound?()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
            return .opened
        } catch {
            onError?("\(name): \(error.localizedDescription)")
            return .failed
        }
    }

    func openLowkeySite(_ url: URL, name: String) async -> LaunchOutcome {
        onPlaySound?()
        guard url.scheme?.lowercased() == "lowkey", let app = locateLowkey() else {
            onError?("lowkey is not installed. Install it to open this site.")
            return .failed
        }
        do {
            if let arguments = LowkeySite.controlArguments(for: url) {
                let helper = app.appendingPathComponent("Contents/Helpers/lowkeyctl")
                guard FileManager.default.isExecutableFile(atPath: helper.path) else {
                    onError?("Update lowkey: its lowkeyctl helper is missing.")
                    return .failed
                }
                // Never replay a failed toggle via URL: it may already have taken effect.
                guard try await runControl(at: helper, arguments: arguments) else {
                    onError?("lowkeyctl could not \(arguments[0]) \(arguments[1]).")
                    return .failed
                }
            } else {
                // The prompt, wildcard, reload, etc. are URL-only lowkey commands.
                try await launchLowkey(url, app)
            }
            return .opened
        } catch {
            onError?("lowkey: cannot open \(name.isEmpty ? "the site" : name).")
            return .failed
        }
    }

    func openSettingsPane(_ url: URL, name: String) async -> LaunchOutcome {
        onPlaySound?()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
            return .opened
        } catch {
            onError?("\(name): \(error.localizedDescription)")
            return .failed
        }
    }

    func runShortcut(id: String, name: String) async -> LaunchOutcome {
        onPlaySound?()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: AppleShortcuts.tool)
        process.arguments = ["run", id]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // A shortcut may run for long or wait for its own dialogs, so only a failure is reported.
        process.terminationHandler = { [weak self] child in
            guard child.terminationReason != .exit || child.terminationStatus != 0 else { return }
            Task { @MainActor in self?.onError?("Shortcut “\(name)” did not finish.") }
        }
        do {
            try process.run()
        } catch {
            onError?("Cannot run the shortcut “\(name)”.")
            return .failed
        }
        return .opened
    }

    func reveal(_ url: URL) -> LaunchOutcome {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return .revealed
    }

    func openQuicklink(_ link: Quicklink) async -> LaunchOutcome {
        onPlaySound?()
        guard let url = link.url else {
            onError?("\(link.title): invalid link \(link.link)")
            return .failed
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            if let app = link.openWith {
                guard let appURL = Self.appURL(app) else {
                    onError?("\(link.title): app not found (\(app))")
                    return .failed
                }
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: configuration)
            } else {
                _ = try await NSWorkspace.shared.open(url, configuration: configuration)
            }
            return .opened
        } catch {
            onError?("\(link.title): \(error.localizedDescription)")
            return .failed
        }
    }

}
