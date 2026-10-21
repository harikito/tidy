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
    /// Measured height of the panel content; drives the height of the expanded shape (never the window).
    var contentHeight: CGFloat = 110

    /// Copied from the settings; decides when the disk ring is drawn.
    var diskRingMode: DiskRingMode = .hoverOrLowSpace
    /// Pointer is over the notch's activation zone (the ring fades in before the panel opens).
    var isPointerNearNotch = false

    /// Copied from the settings: classic two-click confirmation instead of hold.
    var confirmWithTwoClicks = false
    /// Debug snapshots only: draw the hold ring at this fill.
    var holdRingOverride: Double?

    /// Swipe and hold state; set by the controller (and by debug snapshots).
    var gestures: NotchGestures?

    /// Space-switch nudge; 1 at rest.
    var nudgeScale: CGFloat = 1

    /// Debug snapshots only: render the open animation at a given spring progress (0 = collapsed, 1 = open).
    var renderProgress: Double?
    /// Debug snapshots only: content opacity for that frame.
    var renderContentOpacity: Double?
    /// Debug snapshots only: show this cleaning progress instead of the view model's.
    var progressOverride: CleaningProgress?
    /// Debug snapshots only: show this "+N МБ" instead of the view model's.
    var freedNoticeOverride: FreedNotice?
    /// Debug snapshots only: draw the ring at this fill instead of the real disk usage.
    var ringFractionOverride: Double?

    static let bottomPadding: CGFloat = 16

    var expandedHeight: CGFloat { min(contentTopPadding + contentHeight + Self.bottomPadding, maxPanelHeight) }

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
