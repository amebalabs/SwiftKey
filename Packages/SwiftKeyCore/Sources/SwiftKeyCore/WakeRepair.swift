import BobukCore
import Foundation

/// When SwiftKey repairs its hotkeys and launcher windows: the Mac woke, the screen was unlocked, or
/// the screens changed (a display reconnected on wake, or the resolution changed).
public enum WakeRepairTrigger: String, CaseIterable, Sendable {
    case didWake, screenUnlocked, screenParametersChanged

    /// Seconds to wait after the last trigger, so the screens have time to reconnect.
    /// Triggers within this time are repaired once.
    public static let delay: TimeInterval = 1
}
