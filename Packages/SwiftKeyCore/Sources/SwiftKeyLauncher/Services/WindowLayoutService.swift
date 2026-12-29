import BobukCore
// Saved window layouts (#112): capture the open windows into a `WindowLayout` and put them back.
// The pure rules (fractions, matching, display choice, the report) live in SwiftKeyCore
// (`WindowLayout.swift`); this file reads and moves windows through public macOS APIs only:
// Accessibility for windows, CGWindowListCopyWindowInfo for what is on screen (bounds only, never
// names) and NSWorkspace to start apps without activating them.
import AppKit
import ApplicationServices
import SwiftKeyCore

/// A running app whose windows a layout reads or moves.
struct LayoutApp: Equatable, Sendable {
    var pid: Int32
    var bundleID: String?
    var name: String
    var isHidden: Bool
}

/// A window of a running app at restore time. `id` stays the same for one window across reads.
struct LiveLayoutWindow: Sendable {
    var id: Int
    var info: LiveWindowInfo
    var element: AXElementBox?
}

/// The Mac as layouts see it. Tests use a fake.
@MainActor
protocol WindowLayoutSystem: AnyObject {
    /// SwiftKey may use Accessibility.
    var isTrusted: Bool { get }
    func screens() -> [LayoutScreen]
    /// Regular apps other than SwiftKey.
    func runningApps() -> [LayoutApp]
    /// The name of the installed app with this bundle ID; nil when it is not installed.
    func installedName(bundleID: String) -> String?
    /// Starts the app without activating it. False when it could not start.
    func launch(bundleID: String) async -> Bool
    func unhide(pid: Int32)
    /// The standard windows of each app that answered in time, not in full screen, by pid.
    /// An app that did not answer is missing from the result.
    func liveWindows(of apps: [LayoutApp]) async -> [Int32: [LiveLayoutWindow]]
    /// The windows capture saves: standard, not minimized, not in full screen, on this Space.
    /// An app that did not answer in time is missing from the result.
    func capturedWindows(of apps: [LayoutApp]) async -> [Int32: [CapturedWindow]]
    /// Un-minimizes the window and sets `frame`; true when it moved.
    func place(_ window: LiveLayoutWindow, pid: Int32, frame: WindowRect, visibleFrame: WindowRect) async -> Bool
}

/// Captures and restores window layouts. Restore starts the apps that are not running, places
/// the windows of running apps at once and those of started apps as they appear, for up to
/// `launchWait` from the start, then reports what failed in one toast.
@MainActor
final class WindowLayoutService {
    /// How long a restore waits for the windows of apps it started.
    nonisolated static let launchWait: Duration = .seconds(10)
    /// How often a restore looks again for the windows of started apps.
    nonisolated static let pollInterval: Duration = .milliseconds(250)

    /// One toast for a restore that did not fully succeed.
    var onToast: ((String) -> Void)?
    /// No Accessibility permission: the same hint as the window commands.
    var onAccessibilityNeeded: (() -> Void)?

    private let system: WindowLayoutSystem
    private let now: () -> ContinuousClock.Instant
    private let sleep: (Duration) async -> Void
    private let launchWait: Duration
    private let ownBundleID: String?

    /// The defaults use the real clock; tests pass a clock whose `sleep` moves `now` at once.
    init(system: WindowLayoutSystem,
         now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now },
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         launchWait: Duration = WindowLayoutService.launchWait,
         ownBundleID: String? = Bundle.main.bundleIdentifier) {
        self.system = system
        self.now = now
        self.sleep = sleep
        self.launchWait = launchWait
        self.ownBundleID = ownBundleID
    }

    // MARK: Capture

    /// Every standard window of every regular app except SwiftKey and hidden apps; minimized and
    /// full-screen windows and windows on other Spaces are left out, and so is an app that does
    /// not answer in time.
    func capture(name: String) async throws -> WindowLayout {
        guard system.isTrusted else {
            onAccessibilityNeeded?()
            throw WindowManagementError.accessibility
        }
        let screens = system.screens()
        var seen: Set<String> = []
        let apps = system.runningApps().filter { app in
            guard !app.isHidden, let bundleID = app.bundleID, bundleID != ownBundleID else { return false }
            return seen.insert(bundleID).inserted
        }
        let read = await system.capturedWindows(of: apps)
        var windows: [LayoutWindow] = []
        for app in apps {
            guard let bundleID = app.bundleID else { continue }
            for window in (read[app.pid] ?? []).sorted(by: { $0.index < $1.index }) {
                if let saved = WindowLayoutCapture.window(app: bundleID, window, screens: screens) { windows.append(saved) }
            }
        }
        guard !windows.isEmpty else { throw WindowLayoutRules.Problem.noWindows }
        return WindowLayout(name: name, windows: windows)
    }

    // MARK: Restore

    private struct AppState {
        var bundleID: String
        var name: String
        var saved: [LayoutWindow]
        /// Started by this restore: its windows are awaited until the deadline.
        var launching = false
        /// Read once: an app that ran already is placed at once.
        var done = false
        var placed: Set<Int> = []
        var usedLive: Set<Int> = []
        var problem: WindowLayoutProblem?

        var isPending: Bool { problem == nil && !done && placed.count < saved.count }
    }

    /// Restores `layout` and shows one toast when something failed. Returns the problems, or nil
    /// without Accessibility. Windows that are not in the layout, focus and the active app stay.
    @discardableResult
    func restore(_ layout: WindowLayout) async -> [WindowLayoutProblem]? {
        guard system.isTrusted else {
            onAccessibilityNeeded?()
            return nil
        }
        let deadline = now().advanced(by: launchWait)
        let screens = system.screens()
        let running = system.runningApps()
        var states: [AppState] = []
        for bundleID in layout.apps where bundleID != ownBundleID {
            var state = AppState(bundleID: bundleID, name: WindowLayoutProblem.fallbackName(bundleID: bundleID),
                                 saved: layout.windows.filter { $0.app == bundleID })
            if let app = running.first(where: { $0.bundleID == bundleID }) {
                state.name = app.name
                if app.isHidden { system.unhide(pid: app.pid) }
            } else if let name = system.installedName(bundleID: bundleID) {
                state.name = name
                state.launching = true
            } else {
                state.problem = .notInstalled(app: state.name)
            }
            states.append(state)
        }

        // Every missing app starts at once; their windows are placed as they appear.
        let failedLaunches = LaunchFailures()
        for state in states where state.launching {
            let bundleID = state.bundleID
            Task { [system] in
                if !(await system.launch(bundleID: bundleID)) { failedLaunches.ids.insert(bundleID) }
            }
        }

        while true {
            let current = system.runningApps()
            var reads: [(state: Int, app: LayoutApp)] = []
            for index in states.indices where states[index].isPending {
                if failedLaunches.ids.contains(states[index].bundleID) {
                    states[index].problem = .didNotLaunch(app: states[index].name)
                    continue
                }
                if let app = current.first(where: { $0.bundleID == states[index].bundleID }) { reads.append((index, app)) }
            }
            if !reads.isEmpty {
                let live = await system.liveWindows(of: reads.map(\.app))
                for (index, app) in reads {
                    guard let windows = live[app.pid] else {
                        // A hung app is left out; a starting app may answer at the next poll.
                        if !states[index].launching { states[index].problem = .didNotAnswer(app: states[index].name) }
                        continue
                    }
                    await place(&states[index], windows: windows, pid: app.pid, screens: screens)
                    if !states[index].launching { states[index].done = true }
                }
            }
            if !states.contains(where: \.isPending) || now() >= deadline { break }
            await sleep(Self.pollInterval)
        }

        let problems = states.compactMap { state -> WindowLayoutProblem? in
            if let problem = state.problem { return problem }
            guard state.placed.count < state.saved.count else { return nil }
            return .missingWindows(app: state.name, placed: state.placed.count, total: state.saved.count)
        }
        if let message = WindowLayoutProblem.message(layout: layout.name, problems: problems) { onToast?(message) }
        return problems
    }

    /// Matches the saved windows not placed yet with the live windows not used yet, and places them.
    private func place(_ state: inout AppState, windows: [LiveLayoutWindow], pid: Int32, screens: [LayoutScreen]) async {
        let remaining = state.saved.indices.filter { !state.placed.contains($0) }
        let free = windows.filter { !state.usedLive.contains($0.id) }
        let matches = WindowLayoutMatcher.match(saved: remaining.map { state.saved[$0] }, live: free.map(\.info))
        for match in matches {
            let saved = state.saved[remaining[match.saved]]
            let window = free[match.live]
            guard let screenIndex = WindowLayoutGeometry.screen(for: saved.display, among: screens) else { continue }
            let screen = screens[screenIndex]
            let frame = WindowLayoutGeometry.frame(for: saved.frame, in: screen.visibleFrame)
            // A window that refused the move stays free: a starting app may accept it at the next poll.
            if await system.place(window, pid: pid, frame: frame, visibleFrame: screen.visibleFrame) {
                state.placed.insert(remaining[match.saved])
                state.usedLive.insert(window.id)
            }
        }
    }
}

/// Bundle IDs whose launch failed, written by the launch tasks of one restore.
@MainActor
private final class LaunchFailures {
    var ids: Set<String> = []
}

/// Nothing to read or move: what tests get unless they pass a fake.
@MainActor
final class NoWindowLayoutSystem: WindowLayoutSystem {
    var isTrusted: Bool { true }
    func screens() -> [LayoutScreen] { [] }
    func runningApps() -> [LayoutApp] { [] }
    func installedName(bundleID: String) -> String? { nil }
    func launch(bundleID: String) async -> Bool { false }
    func unhide(pid: Int32) {}
    func liveWindows(of apps: [LayoutApp]) async -> [Int32: [LiveLayoutWindow]] { [:] }
    func capturedWindows(of apps: [LayoutApp]) async -> [Int32: [CapturedWindow]] { [:] }
    func place(_ window: LiveLayoutWindow, pid: Int32, frame: WindowRect, visibleFrame: WindowRect) async -> Bool { false }
}

// MARK: - The real Mac

/// Reads windows on `SystemOpenWindows.readers`, one work item per app, each Accessibility call
/// with `WindowAccessibilityWorker.messagingTimeout`, and stops waiting at `SystemOpenWindows.deadline`,
/// as Switch Window does: a hung app is left out and never blocks the main thread.
@MainActor
final class MacWindowLayoutSystem: WindowLayoutSystem {
    private let worker = WindowAccessibilityWorker()

    var isTrusted: Bool { AXIsProcessTrusted() }

    func screens() -> [LayoutScreen] {
        NSScreen.screens.map { screen in
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? ""
            return LayoutScreen(uuid: uuid, name: screen.localizedName, frame: LayoutRects.windowRect(screen.frame),
                                visibleFrame: LayoutRects.windowRect(screen.visibleFrame), isMain: CGDisplayIsMain(id) != 0)
        }
    }

    func runningApps() -> [LayoutApp] {
        let own = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app.processIdentifier != own, !app.isTerminated else { return nil }
            return LayoutApp(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                             name: app.localizedName ?? app.bundleIdentifier ?? "App", isHidden: app.isHidden)
        }
    }

    func installedName(bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    func launch(bundleID: String) async -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    func unhide(pid: Int32) {
        NSRunningApplication(processIdentifier: pid)?.unhide()
    }

    func liveWindows(of apps: [LayoutApp]) async -> [Int32: [LiveLayoutWindow]] {
        await LayoutWindowReads.collect(apps) { app, cancel in AXLayoutReader.live(pid: app.pid, cancel: cancel) }
    }

    func capturedWindows(of apps: [LayoutApp]) async -> [Int32: [CapturedWindow]] {
        let primaryTop = Self.primaryTop()
        let onScreen = await withCheckedContinuation { (done: CheckedContinuation<[Int32: [WindowRect]], Never>) in
            SystemOpenWindows.readers.async { done.resume(returning: AXLayoutReader.onScreenBounds()) }
        }
        return await LayoutWindowReads.collect(apps) { app, cancel in
            AXLayoutReader.captured(pid: app.pid, onScreen: onScreen[app.pid] ?? [], primaryTop: primaryTop, cancel: cancel)
        }
    }

    func place(_ window: LiveLayoutWindow, pid: Int32, frame: WindowRect, visibleFrame: WindowRect) async -> Bool {
        guard let box = window.element else { return false }
        let primaryTop = Self.primaryTop()
        let target = LayoutRects.cgRect(frame), visible = LayoutRects.cgRect(visibleFrame)
        let worker = worker
        return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            SystemOpenWindows.readers.async {
                do {
                    try worker.place(box.element, pid: pid, appKitFrame: target, visibleFrame: visible, primaryTop: primaryTop)
                    done.resume(returning: true)
                } catch {
                    done.resume(returning: false)
                }
            }
        }
    }

    /// The top of the display with the menu bar: Accessibility measures y down from it.
    private static func primaryTop() -> CGFloat {
        let screens = NSScreen.screens
        return (screens.first { $0.frame.origin == .zero } ?? screens.first)?.frame.maxY ?? 0
    }
}

enum LayoutRects {
    nonisolated static func windowRect(_ rect: CGRect) -> WindowRect {
        WindowRect(originX: rect.minX, originY: rect.minY, width: rect.width, height: rect.height)
    }

    nonisolated static func cgRect(_ rect: WindowRect) -> CGRect {
        CGRect(x: rect.originX, y: rect.originY, width: rect.width, height: rect.height)
    }
}

/// Reads every app on the readers queue and waits for them up to a deadline.
enum LayoutWindowReads {
    nonisolated static func collect<Value: Sendable>(
        _ apps: [LayoutApp], deadline: Duration = SystemOpenWindows.deadline,
        read: @escaping @Sendable (LayoutApp, WindowReadCancellation) -> Value?
    ) async -> [Int32: Value] {
        guard !apps.isEmpty else { return [:] }
        let cancel = WindowReadCancellation()
        let gather = LayoutReadGather<Value>(count: apps.count)
        let (seconds, attoseconds) = deadline.components
        let nanoseconds = Int(seconds) * 1_000_000_000 + Int(attoseconds / 1_000_000_000)
        return await withCheckedContinuation { continuation in
            gather.start(continuation)
            for app in apps {
                SystemOpenWindows.readers.async {
                    gather.add(app.pid, cancel.isCancelled ? nil : read(app, cancel))
                }
            }
            SystemOpenWindows.readers.asyncAfter(deadline: .now() + .nanoseconds(nanoseconds)) {
                cancel.cancel()
                gather.finish()
            }
        }
    }
}

/// The answers of one read; resumes its waiter once, when every app answered or at the deadline.
private final class LayoutReadGather<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Int32: Value] = [:]
    private var remaining: Int
    private var continuation: CheckedContinuation<[Int32: Value], Never>?

    init(count: Int) { remaining = count }

    func start(_ continuation: CheckedContinuation<[Int32: Value], Never>) {
        lock.withLock { self.continuation = continuation }
    }

    func add(_ pid: Int32, _ value: Value?) {
        let done: CheckedContinuation<[Int32: Value], Never>? = lock.withLock {
            guard continuation != nil else { return nil }
            if let value { results[pid] = value }
            remaining -= 1
            guard remaining == 0 else { return nil }
            defer { continuation = nil }
            return continuation
        }
        done?.resume(returning: lockedResults())
    }

    func finish() {
        let done: CheckedContinuation<[Int32: Value], Never>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        done?.resume(returning: lockedResults())
    }

    private func lockedResults() -> [Int32: Value] { lock.withLock { results } }
}

/// The Accessibility calls of layouts, on the thread they are called from.
enum AXLayoutReader {
    /// Not in the public headers; the window is in its own full-screen Space.
    private static let fullScreenAttribute = "AXFullScreen"

    /// The app's standard windows (role AXWindow, subrole AXStandardWindow) in Accessibility
    /// order with their index among them. Nil when the app did not answer or reading stopped.
    nonisolated static func standardWindows(pid: Int32, cancel: WindowReadCancellation) -> [(index: Int, element: AXUIElement)]? {
        guard !cancel.isCancelled else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, WindowAccessibilityWorker.messagingTimeout)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value)
        if result == .cannotComplete { return nil }
        guard result == .success, let list = value as? [AXUIElement] else { return [] }
        var windows: [(index: Int, element: AXUIElement)] = []
        for window in list {
            guard !cancel.isCancelled else { return nil }
            AXUIElementSetMessagingTimeout(window, WindowAccessibilityWorker.messagingTimeout)
            guard string(window, kAXRoleAttribute) == kAXWindowRole as String,
                  string(window, kAXSubroleAttribute) == kAXStandardWindowSubrole as String else { continue }
            windows.append((windows.count, window))
        }
        return windows
    }

    /// Restore: the standard windows, minimized ones included, full-screen ones left out.
    nonisolated static func live(pid: Int32, cancel: WindowReadCancellation) -> [LiveLayoutWindow]? {
        guard let windows = standardWindows(pid: pid, cancel: cancel) else { return nil }
        var live: [LiveLayoutWindow] = []
        for (index, element) in windows {
            guard !cancel.isCancelled else { return nil }
            if bool(element, fullScreenAttribute) == true { continue }
            live.append(LiveLayoutWindow(id: Int(CFHash(element)),
                                         info: LiveWindowInfo(index: index, title: string(element, kAXTitleAttribute) ?? ""),
                                         element: AXElementBox(element: element)))
        }
        return live
    }

    /// Capture: the standard windows that are not minimized, not in full screen and shown on this
    /// Space (a window server window of the app has the same bounds). Frames in AppKit coordinates.
    nonisolated static func captured(pid: Int32, onScreen: [WindowRect], primaryTop: CGFloat,
                                     cancel: WindowReadCancellation) -> [CapturedWindow]? {
        guard let windows = standardWindows(pid: pid, cancel: cancel) else { return nil }
        var captured: [CapturedWindow] = []
        for (index, element) in windows {
            guard !cancel.isCancelled else { return nil }
            if bool(element, kAXMinimizedAttribute) == true || bool(element, fullScreenAttribute) == true { continue }
            guard let frame = frame(element) else { continue }
            guard WindowLayoutCapture.isOnScreen(LayoutRects.windowRect(frame), among: onScreen) else { continue }
            let appKit = WindowCoordinates.appKitRect(from: frame, primaryTop: primaryTop)
            captured.append(CapturedWindow(index: index, title: string(element, kAXTitleAttribute) ?? "",
                                           frame: LayoutRects.windowRect(appKit)))
        }
        return captured
    }

    /// Bounds of the normal on-screen windows of each app, in Accessibility coordinates.
    nonisolated static func onScreenBounds() -> [Int32: [WindowRect]] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var bounds: [Int32: [WindowRect]] = [:]
        for window in info {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? Int32,
                  let dictionary = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { continue }
            bounds[pid, default: []].append(LayoutRects.windowRect(rect))
        }
        return bounds
    }

    nonisolated private static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: point, size: extent)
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
