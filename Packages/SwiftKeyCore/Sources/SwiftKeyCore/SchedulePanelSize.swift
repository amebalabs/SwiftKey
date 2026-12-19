import BobukCore
import Foundation

/// The schedule panel's size in points: the size the person dragged, as Chatta's window. ⌘+ and ⌘− change
/// the text; the panel widens only when it is narrower than the minimum width for the text scale.
/// The card fills the window, so its edges are the resize edges.
public enum SchedulePanelSize {
    public static let standard = CGSize(width: 600, height: 680)
    public static let minimum = CGSize(width: 600, height: 520)
    /// Below this height the card cannot show its header, a few rows and the footer.
    public static let floorHeight: CGFloat = 400

    /// `available` is the room on the screen: its width less margins, and the height below the panel's top.
    /// `textScale` is the panel text scale: event titles need `minimum.width` at 100 %, more when larger.
    public static func size(stored: CGSize?, available: CGSize, textScale: CGFloat = 1) -> CGSize {
        let wanted = stored ?? standard
        let width = min(max(wanted.width, minimumWidth(textScale: textScale)), available.width)
        let height = max(floorHeight, min(max(wanted.height, minimum.height), available.height))
        return CGSize(width: width, height: height)
    }

    /// The smallest size dragging may reach, never more than the screen allows.
    public static func minimumSize(available: CGSize, textScale: CGFloat = 1) -> CGSize {
        CGSize(width: min(minimumWidth(textScale: textScale), available.width),
               height: min(minimum.height, max(floorHeight, available.height)))
    }

    /// The size to remember after a drag.
    public static func stored(from size: CGSize) -> CGSize {
        CGSize(width: size.width.rounded(), height: size.height.rounded())
    }

    /// The size to remember after a drag from `before` to `after`. A side that changed takes its new rounded
    /// value; a side that did not keeps what was stored (or the standard size), so dragging only the bottom
    /// edge while ⌘+ widened the panel does not turn that widened width into a stored one.
    /// When neither side changed, the previous value stays as it was.
    public static func stored(after: CGSize, before: CGSize, previous: CGSize?) -> CGSize? {
        let (newSize, oldSize) = (stored(from: after), stored(from: before))
        let widthChanged = newSize.width != oldSize.width
        let heightChanged = newSize.height != oldSize.height
        guard widthChanged || heightChanged else { return previous }
        let base = previous ?? standard
        return CGSize(width: widthChanged ? newSize.width : base.width,
                      height: heightChanged ? newSize.height : base.height)
    }

    /// The narrowest panel for the text scale: wide enough for event titles beside the times and badges.
    public static func minimumWidth(textScale: CGFloat) -> CGFloat {
        (minimum.width * max(1, textScale)).rounded()
    }
}
