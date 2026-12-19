import BobukCore
import Foundation

/// A change of the Mac's state that SwiftKey logs, to explain a hotkey that stopped working:
/// sleep, a lock, a change of screens or Spaces.
public enum SystemEvent: String, CaseIterable, Sendable {
    case willSleep, didWake
    case screensDidSleep, screensDidWake
    case sessionDidResignActive, sessionDidBecomeActive
    case screenLocked, screenUnlocked
    case screenParametersChanged
    case activeSpaceChanged
}
