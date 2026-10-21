import CoreGraphics

/// The few `NSScreen` facts the notch layout needs, so the math can be tested without AppKit.
public struct ScreenDescriptor: Sendable, Equatable {
    public let frame: CGRect
    public let visibleFrame: CGRect
    /// `NSScreen.safeAreaInsets.top`; greater than zero only on screens with a camera housing.
    public let safeAreaTop: CGFloat
    /// Widths of `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`, `nil` when the screen has none.
    public let auxiliaryLeftWidth: CGFloat?
    public let auxiliaryRightWidth: CGFloat?

    public init(
        frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat,
        auxiliaryLeftWidth: CGFloat?, auxiliaryRightWidth: CGFloat?
    ) {
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryLeftWidth = auxiliaryLeftWidth
        self.auxiliaryRightWidth = auxiliaryRightWidth
    }
}

public enum NotchKind: Sendable, Equatable {
    /// The real camera cutout of a MacBook display.
    case hardware
    /// A drawn black pill at the top centre (no cutout, external display, or hidden menu bar).
    case virtual
}

/// Window frames for the notch panel, in global screen coordinates (origin bottom-left, like AppKit).
public struct NotchLayout: Sendable, Equatable {
    public let kind: NotchKind
    /// The cutout, or where the virtual pill is drawn.
    public let notchRect: CGRect
    /// Small always-on window that detects the pointer while the panel is collapsed.
    public let hitZone: CGRect
    /// The largest box the panel may occupy (top-anchored). The window itself is sized to the visible shape.
    public let panelFrame: CGRect
    /// Gap between the screen top and the panel (non-zero only while the menu bar is hidden).
    public let topInset: CGFloat

    /// Attached panels grow out of the notch; detached ones float below a hidden menu bar.
    public var isAttached: Bool { topInset == 0 }

    /// Space above the panel content: below the cutout when attached, a plain margin when detached.
    public var contentTopPadding: CGFloat { isAttached ? notchRect.height + 8 : 14 }

    /// Horizontal offset of the notch centre from the panel centre (non-zero only when clamped to a screen edge).
    public var notchOffsetX: CGFloat { notchRect.midX - panelFrame.midX }

    /// A top-anchored window frame of the given height inside `panelFrame`.
    public func windowFrame(height: CGFloat) -> CGRect {
        let clamped = min(max(height, 1), panelFrame.height)
        return CGRect(x: panelFrame.minX, y: panelFrame.maxY - clamped, width: panelFrame.width, height: clamped)
    }
}

public enum NotchGeometry {
    public static let virtualPillWidth: CGFloat = 180
    public static let fallbackPillHeight: CGFloat = 24
    /// Panel width and the maximum height of the area below the cutout.
    public static let defaultExpandedSize = CGSize(width: 380, height: 440)
    public static let defaultHitZoneWidth: CGFloat = 200

    /// Pointer test for the hover logic: inside the activation zone (top edge included) or, while the panel is
    /// open, inside its frame plus `margin`.
    public static func isPointerInside(
        _ point: CGPoint, activationZone: CGRect, openPanel: CGRect?, margin: CGFloat = 8
    ) -> Bool {
        if activationZone.insetBy(dx: -1, dy: -1).contains(point) { return true }
        guard let openPanel else { return false }
        return openPanel.insetBy(dx: -margin, dy: -margin).contains(point)
    }

    public static func layout(
        for screen: ScreenDescriptor,
        expandedSize: CGSize = defaultExpandedSize,
        hitZoneWidth: CGFloat = defaultHitZoneWidth,
        topInset: CGFloat = 0
    ) -> NotchLayout {
        let frame = screen.frame
        let kind: NotchKind
        let notch: CGRect

        if screen.safeAreaTop > 0,
           let left = screen.auxiliaryLeftWidth, let right = screen.auxiliaryRightWidth,
           frame.width - left - right > 0 {
            kind = .hardware
            notch = CGRect(
                x: frame.minX + left, y: frame.maxY - screen.safeAreaTop,
                width: frame.width - left - right, height: screen.safeAreaTop
            )
        } else {
            kind = .virtual
            let menuBar = frame.maxY - screen.visibleFrame.maxY
            let height = menuBar > 0 ? min(max(menuBar, 22), 32) : fallbackPillHeight
            let width = min(virtualPillWidth, frame.width)
            notch = CGRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
        }

        let inset = max(0, topInset)
        let panelWidth = min(max(expandedSize.width, notch.width + 40), frame.width)
        let panelHeight = min(expandedSize.height + (inset == 0 ? notch.height : 0), frame.height - inset)
        let panel = CGRect(
            x: clamp(notch.midX - panelWidth / 2, lower: frame.minX, upper: frame.maxX - panelWidth),
            y: frame.maxY - inset - panelHeight, width: panelWidth, height: panelHeight
        )

        let hitWidth = min(max(hitZoneWidth, notch.width), frame.width)
        let hit = CGRect(
            x: clamp(notch.midX - hitWidth / 2, lower: frame.minX, upper: frame.maxX - hitWidth),
            y: frame.maxY - notch.height, width: hitWidth, height: notch.height
        )
        return NotchLayout(kind: kind, notchRect: notch, hitZone: hit, panelFrame: panel, topInset: inset)
    }

    private static func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        min(max(value, lower), max(lower, upper))
    }
}

/// Colour band of the disk-usage ring around the notch.
public enum DiskRingLevel: Sendable, Equatable {
    /// Under 80 % used.
    case normal
    /// 80 % to under 90 %.
    case warning
    /// 90 % and above.
    case critical

    public static let warningThreshold = 0.8
    public static let criticalThreshold = 0.9

    public init(usedFraction: Double) {
        let fraction = DiskRingLevel.clampedFraction(usedFraction)
        if fraction >= DiskRingLevel.criticalThreshold {
            self = .critical
        } else if fraction >= DiskRingLevel.warningThreshold {
            self = .warning
        } else {
            self = .normal
        }
    }

    /// 0...1, with NaN treated as 0. Used as the ring's trim amount.
    public static func clampedFraction(_ value: Double) -> Double {
        value.isNaN ? 0 : min(1, max(0, value))
    }
}
