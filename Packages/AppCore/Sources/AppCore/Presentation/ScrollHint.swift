import CoreGraphics

/// Whether a scroll view should show the "more below" fade.
public enum ScrollHint {
    /// `contentMaxY` is the bottom of the content in the scroll view's own coordinate space.
    public static func hasMoreBelow(contentMaxY: CGFloat, viewportHeight: CGFloat) -> Bool {
        viewportHeight > 0 && contentMaxY > viewportHeight + 1
    }
}
