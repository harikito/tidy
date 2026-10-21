import SwiftUI
import AppCore

/// What the notch window shows; owned by `NotchController`, rendered by `NotchRootView`.
@MainActor
@Observable
final class NotchState {
    var isExpanded = false
    var isDetailsExpanded = false
    var kind: NotchKind = .virtual
    /// Grown out of the cutout (menu bar visible) or floating below a hidden menu bar.
    var isAttached = true
    /// The collapsed pill/ring is hidden while the menu bar is hidden (full-screen apps).
    var showsCollapsedNotch = true
    var notchSize = CGSize(width: NotchGeometry.virtualPillWidth, height: NotchGeometry.fallbackPillHeight)
    var panelWidth = NotchGeometry.defaultExpandedSize.width
    var maxPanelHeight = NotchGeometry.defaultExpandedSize.height
    var contentTopPadding: CGFloat = 32
    var notchOffsetX: CGFloat = 0
    /// Measured height of the panel content; drives the expanded shape and the window height.
    var contentHeight: CGFloat = 110 {
        didSet {
            if abs(contentHeight - oldValue) > 0.5 { onExpandedHeightChange(expandedHeight) }
        }
    }

    /// Debug snapshots only: render the open animation at a given spring progress (0 = collapsed, 1 = open).
    var renderProgress: Double?
    /// Debug snapshots only: content opacity for that frame.
    var renderContentOpacity: Double?
    /// Debug snapshots only: draw the ring at this fill instead of the real disk usage.
    var ringFractionOverride: Double?

    @ObservationIgnored var onExpandedHeightChange: (CGFloat) -> Void = { _ in }

    static let bottomPadding: CGFloat = 16

    var expandedHeight: CGFloat { min(contentTopPadding + contentHeight + Self.bottomPadding, maxPanelHeight) }

    /// Window height while collapsed: the notch plus room for the ring below it.
    var collapsedWindowHeight: CGFloat { (isAttached ? notchSize.height : 0) + 8 }

    var panelSize: CGSize { CGSize(width: panelWidth, height: maxPanelHeight) }

    func apply(_ layout: NotchLayout, menuBarVisible: Bool = true) {
        kind = layout.kind
        isAttached = layout.isAttached
        showsCollapsedNotch = menuBarVisible
        notchSize = layout.notchRect.size
        panelWidth = layout.panelFrame.width
        maxPanelHeight = layout.panelFrame.height
        contentTopPadding = layout.contentTopPadding
        notchOffsetX = layout.notchOffsetX
    }
}
