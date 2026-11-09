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
    /// Height of the card, so the stages that replace it keep the same size.
    var cardHeight: CGFloat = NotchTheme.Size.card
    /// Debug snapshots only: show this screen (loading, empty, error…) instead of the view model's.
    var screenOverride: CleaningViewModel.ScreenState?
    /// Debug snapshots only: show this stage / undo countdown instead of the view model's.
    var stageOverride: CleaningStageModel.Stage?
    var remainingOverride: TimeInterval?
    var freedBytesOverride: Int64?
    var reduceMotionOverride: Bool?
    /// Debug snapshots only: show this cleaning progress instead of the view model's.
    var progressOverride: CleaningProgress?
    /// Debug snapshots only: show this "+N МБ" instead of the view model's.
    var freedNoticeOverride: FreedNotice?

    var expandedHeight: CGFloat {
        min(contentTopPadding + contentHeight + NotchTheme.Spacing.panelBottom, maxPanelHeight)
    }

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
