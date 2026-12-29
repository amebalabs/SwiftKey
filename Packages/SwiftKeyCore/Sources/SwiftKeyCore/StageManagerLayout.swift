import BobukCore
import Foundation

/// Stage Manager leaves its recent-apps area out of NSScreen.visibleFrame. macOS does not
/// expose a public measurement for that area; reserve a stable margin even if a window is
/// currently covering the strip, so successive commands use the same layout.
public enum StageManagerLayout: Equatable, Sendable {
    case left, right

    /// Where the strip is, from the System Settings values; nil when it is off or hidden.
    public static func layout(enabled: Bool, autoHide: Bool, dockOrientation: String?,
                              rightToLeft: Bool) -> StageManagerLayout? {
        guard enabled, !autoHide else { return nil }
        // The strip goes opposite a side Dock, otherwise on the leading edge.
        switch dockOrientation {
        case "left": return .right
        case "right": return .left
        default: return rightToLeft ? .right : .left
        }
    }

    /// The part of `visible` left for windows on a display with this `screen` frame.
    public func usableFrame(screen: CGRect, visible: CGRect) -> CGRect {
        let margin = min(240, screen.width / 4)
        // Measure from the display edge, without double-counting an existing system inset.
        let minX = self == .left ? max(visible.minX, screen.minX + margin) : visible.minX
        let maxX = self == .right ? min(visible.maxX, screen.maxX - margin) : visible.maxX
        guard maxX > minX else { return visible }
        return CGRect(x: minX, y: visible.minY, width: maxX - minX, height: visible.height)
    }
}
