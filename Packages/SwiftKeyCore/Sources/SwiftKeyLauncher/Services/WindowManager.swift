import BobukCore
import AppKit
import ApplicationServices
import SwiftKeyCore

@MainActor
protocol WindowManaging: AnyObject {
    func run(_ command: WindowCommand, gap: Double, respectStageManager: Bool) async throws
}

enum WindowManagementError: LocalizedError, Equatable {
    case accessibility
    case noFocusedApplication
    case noFocusedWindow
    case windowCannotMove
    case windowCannotResize
    case frameUnavailable
    case noOtherDisplay
    case noRestoreFrame
    case operationFailed

    var errorDescription: String? {
        switch self {
        case .accessibility: "Allow Accessibility to move and resize windows."
        case .noFocusedApplication: "No application is active."
        case .noFocusedWindow: "The active application has no movable window."
        case .windowCannotMove: "This window does not allow other apps to move it."
        case .windowCannotResize: "This window does not allow other apps to resize it."
        case .frameUnavailable: "SwiftKey could not read this window's frame."
        case .noOtherDisplay: "There is no other display."
        case .noRestoreFrame: "SwiftKey has no saved frame for this window yet."
        case .operationFailed: "macOS did not move or resize the window."
        }
    }
}

/// Converts between Accessibility's top-left desktop coordinates and AppKit's bottom-left coordinates.
enum WindowCoordinates {
    static func appKitRect(from accessibilityRect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: accessibilityRect.minX, y: primaryTop - accessibilityRect.maxY,
               width: accessibilityRect.width, height: accessibilityRect.height)
    }

    static func accessibilityRect(from appKitRect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: appKitRect.minX, y: primaryTop - appKitRect.maxY,
               width: appKitRect.width, height: appKitRect.height)
    }
}

/// Moves the focused window through the public macOS Accessibility API.
///
/// Only the permission check, the frontmost app and the display layout are read on the main
/// thread. The Accessibility calls for another app's window run off the main thread, so an app
/// that does not answer can never freeze SwiftKey's panels. A window of SwiftKey itself (Settings is in
/// front while you record a window hotkey) is the exception: macOS answers those calls inside
/// SwiftKey by calling AppKit directly, which must happen on the main thread.
@MainActor
final class WindowManager: WindowManaging {
    private let worker = WindowAccessibilityWorker()

    /// SwiftKey's own windows are AppKit windows of this process: move them on the main thread.
    nonisolated static func runsOnMainThread(pid: pid_t) -> Bool {
        pid == ProcessInfo.processInfo.processIdentifier
    }

    func run(_ command: WindowCommand, gap: Double, respectStageManager: Bool) async throws {
        guard AXIsProcessTrusted() else { throw WindowManagementError.accessibility }
        guard let app = NSWorkspace.shared.frontmostApplication else {
            throw WindowManagementError.noFocusedApplication
        }
        let pid = app.processIdentifier
        let stageManager = respectStageManager && command != .restore ? StageManagerLayout.current : nil
        let displays = NSScreen.screens.map { screen in
            WindowDisplay(frame: screen.frame, visibleFrame: screen.visibleFrame)
                .reservingStageManager(stageManager)
        }
        if Self.runsOnMainThread(pid: pid) {
            try worker.run(command, gap: gap, pid: pid, displays: displays)
            return
        }
        try await Task.detached(priority: .userInitiated) { [worker] in
            try worker.run(command, gap: gap, pid: pid, displays: displays)
        }.value
    }
}

/// A display as AppKit reports it, copied on the main thread.
struct WindowDisplay: Sendable {
    var frame: CGRect
    var visibleFrame: CGRect

    func reservingStageManager(_ layout: StageManagerLayout?) -> WindowDisplay {
        guard let layout else { return self }
        return WindowDisplay(frame: frame, visibleFrame: layout.usableFrame(screen: frame, visible: visibleFrame))
    }
}

/// Runs the Accessibility calls of window commands on the thread it is called from, and keeps the
/// frames that `restore` returns to. Safe to call from any thread: only the saved frames are shared,
/// under a lock.
final class WindowAccessibilityWorker: @unchecked Sendable {
    private struct WindowIdentity: Hashable {
        var pid: pid_t
        var elementHash: Int
    }

    /// Seconds an unresponsive app may take to answer one Accessibility call.
    static let messagingTimeout: Float = 1
    /// Saved frames kept for `restore`; beyond this the oldest are forgotten.
    static let restoreLimit = 64

    private let lock = NSLock()
    private var restoreFrames: [WindowIdentity: CGRect] = [:]
    private var restoreOrder: [WindowIdentity] = []

    func run(_ command: WindowCommand, gap: Double, pid: pid_t, displays: [WindowDisplay]) throws {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        guard let window = element(application, kAXFocusedWindowAttribute)
                ?? element(application, kAXMainWindowAttribute) else {
            throw WindowManagementError.noFocusedWindow
        }
        AXUIElementSetMessagingTimeout(window, Self.messagingTimeout)
        let identity = WindowIdentity(pid: pid, elementHash: Int(CFHash(window)))
        let accessibilityFrame = try frame(of: window)
        guard let primary = displays.first(where: { $0.frame.origin == .zero }) ?? displays.first else {
            throw WindowManagementError.operationFailed
        }
        let primaryTop = primary.frame.maxY
        let current = WindowCoordinates.appKitRect(from: accessibilityFrame, primaryTop: primaryTop)
        guard let screenIndex = WindowDisplays.indexOfLargestOverlap(windowRect(current),
                                                                     among: displays.map { windowRect($0.frame) }) else {
            throw WindowManagementError.operationFailed
        }
        let screen = displays[screenIndex]

        if command == .restore {
            guard let original = savedFrame(for: identity) else { throw WindowManagementError.noRestoreFrame }
            try setFrame(original, of: window, in: application, primaryTop: primaryTop)
            forget(identity)
            return
        }

        let hadRestoreFrame = !remember(current, for: identity)
        do {
            let destination: CGRect
            let destinationDisplay: WindowDisplay
            switch command {
            case .previousDisplay, .nextDisplay:
                guard displays.count > 1 else { throw WindowManagementError.noOtherDisplay }
                let ordered = displays.indices.sorted {
                    let lhs = displays[$0].frame, rhs = displays[$1].frame
                    if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
                    return lhs.maxY > rhs.maxY
                }
                guard let index = ordered.firstIndex(of: screenIndex) else {
                    throw WindowManagementError.operationFailed
                }
                let offset = command == .previousDisplay ? -1 : 1
                let next = displays[ordered[(index + offset + ordered.count) % ordered.count]]
                destinationDisplay = next
                destination = cgRect(WindowGeometry.movedFrame(
                    windowRect(current), from: windowRect(screen.visibleFrame),
                    to: windowRect(next.visibleFrame), gap: gap))
            case .restore:
                throw WindowManagementError.noRestoreFrame
            default:
                guard let calculated = WindowGeometry.frame(for: command, current: windowRect(current),
                                                            visibleFrame: windowRect(screen.visibleFrame), gap: gap) else {
                    throw WindowManagementError.operationFailed
                }
                destination = cgRect(calculated)
                destinationDisplay = screen
            }
            try setFrame(destination, of: window, in: application, primaryTop: primaryTop,
                         layout: (destinationDisplay.visibleFrame, gap))
        } catch {
            if !hadRestoreFrame { forget(identity) }
            throw error
        }
    }

    /// Puts a window of a saved layout at `appKitFrame`: un-minimizes it, then sets the frame as
    /// window commands do. When the app keeps a larger size, the window keeps its position and is
    /// clamped inside `visibleFrame` (`WindowGeometry.fittedOrigin`, no gap).
    func place(_ window: AXUIElement, pid: pid_t, appKitFrame: CGRect, visibleFrame: CGRect,
               primaryTop: CGFloat) throws {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        AXUIElementSetMessagingTimeout(window, Self.messagingTimeout)
        if attribute(window, kAXMinimizedAttribute) as? Bool == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        try setFrame(appKitFrame, of: window, in: application, primaryTop: primaryTop, layout: (visibleFrame, 0))
    }

    private func savedFrame(for identity: WindowIdentity) -> CGRect? {
        lock.withLock { restoreFrames[identity] }
    }

    /// Saves the frame before SwiftKey first moves the window. Returns false when one was already saved.
    private func remember(_ frame: CGRect, for identity: WindowIdentity) -> Bool {
        lock.withLock {
            guard restoreFrames[identity] == nil else { return false }
            restoreFrames[identity] = frame
            restoreOrder.append(identity)
            while restoreOrder.count > Self.restoreLimit {
                restoreFrames[restoreOrder.removeFirst()] = nil
            }
            return true
        }
    }

    private func forget(_ identity: WindowIdentity) {
        lock.withLock {
            restoreFrames[identity] = nil
            restoreOrder.removeAll { $0 == identity }
        }
    }

    private func frame(of window: AXUIElement) throws -> CGRect {
        guard let positionValue = attribute(window, kAXPositionAttribute),
              let sizeValue = attribute(window, kAXSizeAttribute),
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
            throw WindowManagementError.frameUnavailable
        }
        let positionAXValue = unsafeDowncast(positionValue, to: AXValue.self)
        let sizeAXValue = unsafeDowncast(sizeValue, to: AXValue.self)
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionAXValue, .cgPoint, &position),
              AXValueGetValue(sizeAXValue, .cgSize, &size) else {
            throw WindowManagementError.frameUnavailable
        }
        return CGRect(origin: position, size: size)
    }

    /// Points the frame read back may differ from the target before SwiftKey sets it once more.
    static let frameTolerance: CGFloat = 2
    /// Not in the public headers. With it on (agterm, Chrome) the app animates Accessibility
    /// changes and drops a size set while the move is still running.
    private static let enhancedUserInterface = "AXEnhancedUserInterface"

    private func setFrame(_ appKitFrame: CGRect, of window: AXUIElement, in application: AXUIElement,
                          primaryTop: CGFloat, layout: (visibleFrame: CGRect, gap: Double)? = nil) throws {
        guard isSettable(kAXPositionAttribute, on: window) else { throw WindowManagementError.windowCannotMove }
        guard isSettable(kAXSizeAttribute, on: window) else { throw WindowManagementError.windowCannotResize }
        let accessibilityFrame = WindowCoordinates.accessibilityRect(from: appKitFrame, primaryTop: primaryTop)
        var position = accessibilityFrame.origin
        var size = accessibilityFrame.size
        guard let positionValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else {
            throw WindowManagementError.operationFailed
        }
        let enhanced = attribute(application, Self.enhancedUserInterface) as? Bool == true
        if enhanced {
            AXUIElementSetAttributeValue(application, Self.enhancedUserInterface as CFString, kCFBooleanFalse)
        }
        defer {
            if enhanced {
                AXUIElementSetAttributeValue(application, Self.enhancedUserInterface as CFString, kCFBooleanTrue)
            }
        }
        // Resize first so the window does not straddle two displays at its old size, move, then resize
        // again: macOS may have limited the size while the window was on the other display.
        var actualAX: CGRect?
        for attempt in 0..<2 {
            guard AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue) == .success,
                  AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue) == .success,
                  AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue) == .success else {
                throw WindowManagementError.operationFailed
            }
            // An app may keep a slightly different size (a terminal rounds to its cells): that is
            // not an error, only a missed frame is worth one more try.
            if attempt == 0 || layout != nil { actualAX = try? frame(of: window) }
            guard let actualAX, !Self.isClose(actualAX, to: accessibilityFrame) else { break }
        }

        // A minimum window size can make the final frame spill past the planned display edge.
        // Move the size the app actually accepted, without asking it to resize again. Restore
        // bypasses this correction so it requests the original saved frame exactly.
        if let layout, let actualAX {
            let actual = windowRect(WindowCoordinates.appKitRect(from: actualAX, primaryTop: primaryTop))
            let fitted = WindowGeometry.fittedOrigin(for: actual, requested: windowRect(appKitFrame),
                                                     visibleFrame: windowRect(layout.visibleFrame), gap: layout.gap)
            if fitted != actual {
                var fittedPosition = WindowCoordinates.accessibilityRect(from: cgRect(fitted), primaryTop: primaryTop).origin
                guard let value = AXValueCreate(.cgPoint, &fittedPosition),
                      AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success else {
                    throw WindowManagementError.operationFailed
                }
            }
        }
    }

    private static func isClose(_ lhs: CGRect, to rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= frameTolerance && abs(lhs.minY - rhs.minY) <= frameTolerance
            && abs(lhs.width - rhs.width) <= frameTolerance && abs(lhs.height - rhs.height) <= frameTolerance
    }

    private func isSettable(_ name: String, on element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func element(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private func windowRect(_ rect: CGRect) -> WindowRect {
        WindowRect(originX: rect.minX, originY: rect.minY, width: rect.width, height: rect.height)
    }

    private func cgRect(_ rect: WindowRect) -> CGRect {
        CGRect(x: rect.originX, y: rect.originY, width: rect.width, height: rect.height)
    }
}
