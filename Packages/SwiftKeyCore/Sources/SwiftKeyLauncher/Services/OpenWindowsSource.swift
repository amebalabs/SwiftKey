import BobukCore
// The open windows of other apps, for Switch Window and launcha, through public macOS APIs only:
// Accessibility for the windows and their titles, and CGWindowListCopyWindowInfo for the
// front-to-back order of apps (owners and layers only, never window names, so no Screen
// Recording). Titles stay in memory while a list is open; nothing here writes them anywhere.
import AppKit
import ApplicationServices
import SwiftKeyCore

/// Lists and switches open windows. Tests use a fake.
@MainActor
protocol OpenWindowsSource: AnyObject {
    /// Collects the windows of every app. Yields the whole list again each time another app
    /// answers, so a list can show rows at once; finishes when every app answered or timed out.
    /// Cancelling the consumer stops the collection.
    func windows() -> AsyncStream<[OpenWindow]>
    /// The switch to `window`, resolved now from the last collection: run it after the list closed.
    /// It brings the window to the front (unminimizes it, makes it main, raises it), then activates
    /// its app. For an "on another Space" row, and for a window that has gone, only the app.
    /// A list resolves its switch before `forget()`, which drops what the switch needs.
    func switcher(for window: OpenWindow) -> WindowSwitchAction
    /// The list closed: drop whatever the last collection kept.
    func forget()
}

/// A resolved switch to one window; it keeps what it needs, so `forget()` does not affect it.
typealias WindowSwitchAction = @MainActor () async -> Void

extension OpenWindowsSource {
    /// Resolves and runs the switch at once.
    func switchTo(_ window: OpenWindow) async { await switcher(for: window)() }
}

extension OpenWindow {
    /// The app's bundle, for its icon; nil once the app has quit.
    @MainActor var appURL: URL? {
        NSRunningApplication(processIdentifier: pid)?.bundleURL ?? bundleID.flatMap(ActionRunner.appURL)
    }
}

/// No windows: what tests get unless they pass a fake.
@MainActor
final class NoOpenWindows: OpenWindowsSource {
    func windows() -> AsyncStream<[OpenWindow]> { AsyncStream { $0.finish() } }
    func switcher(for window: OpenWindow) -> WindowSwitchAction { {} }
    func forget() {}
}

/// A running app whose windows are read.
struct WindowSwitchTarget: Sendable, Equatable {
    var pid: Int32
    var bundleID: String?
    var name: String
}

/// Stops a collection's readers: set when the list closes or the deadline passes. Readers check it
/// before every window, so no title is read after that.
final class WindowReadCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}

/// The real source: Accessibility calls run on a GCD queue of their own, never on Swift's
/// cooperative threads, one work item per app, each call with
/// `WindowAccessibilityWorker.messagingTimeout`. A blocked call holds only its own thread, so
/// responsive apps and the deadline never wait behind it. An app that has not answered by
/// `deadline` gives no rows; closing the list or the deadline stops every reader.
@MainActor
final class SystemOpenWindows: OpenWindowsSource {
    /// nil when the collection was cancelled before the app was read.
    typealias Reader = @Sendable (WindowSwitchTarget, WindowReadCancellation) -> (WindowSwitchApp, [AXElementBox])?

    /// The longest a collection waits for the slowest app.
    nonisolated static let deadline: Duration = .seconds(2)
    /// Where the window list and Accessibility are read. GCD adds threads when its work items
    /// block in the kernel, as Accessibility calls to a busy app do.
    nonisolated static let readers = DispatchQueue(label: "com.ameba.SwiftKey.window-switch", qos: .userInitiated,
                                                   attributes: .concurrent)

    private let runningApps: @MainActor () -> [WindowSwitchTarget]
    private let readScreen: @Sendable () -> WindowSwitchScreen
    private let readApp: Reader
    private let deadline: Duration
    private let bringForward: @Sendable (AXElementBox) -> Bool
    private let activate: @MainActor (Int32) -> Void
    /// The Accessibility elements of the last collection, by pid, in the order of `OpenWindow.index`.
    /// Replaced by the next collection; they never leave this process.
    private var elements: [Int32: [AXElementBox]] = [:]

    /// The defaults read and switch this Mac; tests pass fake apps, screen, readers and switch calls.
    init(runningApps: (@MainActor () -> [WindowSwitchTarget])? = nil,
         readScreen: (@Sendable () -> WindowSwitchScreen)? = nil,
         readApp: Reader? = nil, deadline: Duration = SystemOpenWindows.deadline,
         bringForward: (@Sendable (AXElementBox) -> Bool)? = nil,
         activate: (@MainActor (Int32) -> Void)? = nil) {
        self.runningApps = runningApps ?? { SystemOpenWindows.regularApps() }
        self.readScreen = readScreen ?? { WindowListReader.screen() }
        self.readApp = readApp ?? { AXWindowReader.windows(of: $0, cancel: $1) }
        self.deadline = deadline
        self.bringForward = bringForward ?? { AXWindowReader.bringForward($0) }
        self.activate = activate ?? { SystemOpenWindows.activate(pid: $0) }
    }

    /// Dock apps other than SwiftKey.
    static func regularApps() -> [WindowSwitchTarget] {
        let own = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != own, !app.isTerminated else { return nil }
            return WindowSwitchTarget(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                                      name: app.localizedName ?? app.bundleIdentifier ?? "App")
        }
    }

    func windows() -> AsyncStream<[OpenWindow]> {
        let apps = runningApps()
        let readScreen = readScreen, readApp = readApp
        let queue = Self.readers
        let cancel = WindowReadCancellation()
        elements = [:]
        let (answers, feed) = AsyncStream<(WindowSwitchApp, [AXElementBox])>.makeStream()
        // The deadline runs on GCD too: blocked readers cannot delay it.
        let (seconds, attoseconds) = deadline.components
        let nanoseconds = Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000)
        queue.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) {
            cancel.cancel()
            feed.finish()
        }
        return AsyncStream { continuation in
            let task = Task { [weak self] in
                let screen = await withCheckedContinuation { (done: CheckedContinuation<WindowSwitchScreen, Never>) in
                    queue.async { done.resume(returning: readScreen()) }
                }
                // Closed or out of time while the window list was read: start no reader.
                if !Task.isCancelled, !cancel.isCancelled {
                    for app in apps {
                        queue.async {
                            guard !cancel.isCancelled, let answer = readApp(app, cancel), !cancel.isCancelled else { return }
                            feed.yield(answer)
                        }
                    }
                    var answered: [Int32: WindowSwitchApp] = [:]
                    var iterator = answers.makeAsyncIterator()
                    if apps.isEmpty { continuation.yield([]) }
                    while !apps.isEmpty, answered.count < apps.count, !Task.isCancelled {
                        guard let (app, boxes) = await iterator.next() else { break }
                        answered[app.pid] = app
                        self?.elements[app.pid] = boxes
                        continuation.yield(WindowSwitch.list(apps: apps.compactMap { answered[$0.pid] }, screen: screen))
                    }
                }
                cancel.cancel()
                feed.finish()
                continuation.finish()
            }
            continuation.onTermination = { _ in
                cancel.cancel()
                feed.finish()
                task.cancel()
            }
        }
    }

    /// Takes the window's element now, while the collection still holds it.
    func switcher(for window: OpenWindow) -> WindowSwitchAction {
        let box = window.isOnOtherSpace ? nil : elements[window.pid].flatMap { $0.indices.contains(window.index) ? $0[window.index] : nil }
        let bringForward = bringForward, activate = activate, pid = window.pid
        return {
            if let box {
                _ = await Task.detached(priority: .userInitiated) { bringForward(box) }.value
            }
            activate(pid)
        }
    }

    /// Activates the app; with Desktop & Dock › "When switching to an application, switch to a
    /// Space with open windows" macOS goes to its Space.
    static func activate(pid: Int32) {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return }
        if app.isHidden { app.unhide() }
        app.activate(options: [])
    }

    func forget() { elements = [:] }
}

/// An Accessibility element that crosses from a worker task to the main actor and back. Elements
/// are CF objects that may be used from any thread; SwiftKey only reads and sets them off the main thread.
struct AXElementBox: @unchecked Sendable {
    let element: AXUIElement
}

/// CGWindowListCopyWindowInfo, read without window names.
enum WindowListReader {
    /// Smaller windows are helpers (tooltips, status windows), not windows a person switches to.
    static let minimumSide: CGFloat = 40

    nonisolated static func screen() -> WindowSwitchScreen {
        screen(onScreen: info(.optionOnScreenOnly), all: info(.optionAll))
    }

    /// The screen from the two window lists. On-screen windows (they order the apps) must be at
    /// least `minimumSide` both ways. Any window of `.optionAll` (it decides "on another Space")
    /// counts with a non-zero size and one side of `minimumSide`, so a strip such as a collapsed
    /// note still counts while tiny helper windows do not.
    nonisolated static func screen(onScreen: [[String: Any]], all: [[String: Any]]) -> WindowSwitchScreen {
        WindowSwitchScreen(
            frontToBack: owners(onScreen) { $0.width >= minimumSide && $0.height >= minimumSide },
            withWindows: Set(owners(all) { $0.width > 0 && $0.height > 0 && max($0.width, $0.height) >= minimumSide }))
    }

    nonisolated private static func info(_ option: CGWindowListOption) -> [[String: Any]] {
        CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    /// Owner pids of normal (layer 0) windows whose bounds pass `fits`, in the order macOS lists
    /// them (front to back for on-screen windows). A window without bounds counts.
    nonisolated private static func owners(_ info: [[String: Any]], fits: (CGRect) -> Bool) -> [Int32] {
        info.compactMap { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32 else { return nil }
            if let bounds = window[kCGWindowBounds as String] as? [String: Any],
               let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
               !fits(rect) { return nil }
            return pid
        }
    }
}

/// The Accessibility calls of Switch Window, on the thread they are called from.
enum AXWindowReader {
    /// Standard windows and dialogs, with a size, in the app's Accessibility order.
    /// nil once `cancel` is set: the list closed or the deadline passed, so nothing more is read.
    nonisolated static func windows(of app: WindowSwitchTarget,
                                    cancel: WindowReadCancellation) -> (WindowSwitchApp, [AXElementBox])? {
        guard !cancel.isCancelled else { return nil }
        let pid = app.pid, bundleID = app.bundleID, name = app.name
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, WindowAccessibilityWorker.messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
              let list = value as? [AXUIElement] else {
            return (WindowSwitchApp(pid: pid, bundleID: bundleID, name: name, windows: [], answered: false), [])
        }
        for window in list { AXUIElementSetMessagingTimeout(window, WindowAccessibilityWorker.messagingTimeout) }
        guard let read = readWindows(list, cancel: cancel,
                                     isSwitchable: isSwitchable,
                                     title: { string($0, kAXTitleAttribute) },
                                     isMinimized: { bool($0, kAXMinimizedAttribute) }) else { return nil }
        return (WindowSwitchApp(pid: pid, bundleID: bundleID, name: name, windows: read.map(\.window)),
                read.map { AXElementBox(element: $0.element) })
    }

    /// The switchable windows of one app with their titles, in the given order. The stop flag is
    /// checked before each window and again after the (possibly slow) switchable check, so no
    /// title is asked for once the list has closed or the deadline has passed.
    nonisolated static func readWindows<Element>(
        _ list: [Element],
        cancel: WindowReadCancellation,
        isSwitchable: (Element) -> Bool,
        title: (Element) -> String?,
        isMinimized: (Element) -> Bool?
    ) -> [(window: WindowSwitchApp.Window, element: Element)]? {
        var read: [(window: WindowSwitchApp.Window, element: Element)] = []
        for element in list {
            guard !cancel.isCancelled else { return nil }
            guard isSwitchable(element) else { continue }
            guard !cancel.isCancelled else { return nil }
            read.append((WindowSwitchApp.Window(title: title(element) ?? "",
                                                isMinimized: isMinimized(element) ?? false), element))
        }
        return read
    }

    /// Role AXWindow, subrole AXStandardWindow or AXDialog, and a non-zero size.
    nonisolated static func isSwitchable(_ window: AXUIElement) -> Bool {
        guard string(window, kAXRoleAttribute) == kAXWindowRole as String,
              let subrole = string(window, kAXSubroleAttribute),
              subrole == kAXStandardWindowSubrole as String || subrole == kAXDialogSubrole as String else { return false }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) else { return false }
        return size.width > 0 && size.height > 0
    }

    /// Unminimizes, makes main and raises the window. False when it has gone (closed since the
    /// list was read); the caller activates the app either way.
    @discardableResult
    nonisolated static func bringForward(_ box: AXElementBox) -> Bool {
        let window = box.element
        AXUIElementSetMessagingTimeout(window, WindowAccessibilityWorker.messagingTimeout)
        guard string(window, kAXRoleAttribute) == kAXWindowRole as String else { return false }
        if bool(window, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
    }

    nonisolated private static func string(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    nonisolated private static func bool(_ element: AXUIElement, _ name: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? Bool
    }
}
