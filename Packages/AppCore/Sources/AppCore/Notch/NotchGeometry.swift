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
    /// The one big panel window; its frame never changes between collapsed and expanded.
    public let panelFrame: CGRect

    /// Horizontal offset of the notch centre from the panel centre (non-zero only when clamped to a screen edge).
    public var notchOffsetX: CGFloat { notchRect.midX - panelFrame.midX }
}

public enum NotchGeometry {
    public static let virtualPillWidth: CGFloat = 180
    public static let fallbackPillHeight: CGFloat = 24
    public static let defaultExpandedSize = CGSize(width: 400, height: 330)
    public static let defaultHitZoneWidth: CGFloat = 200

    public static func layout(
        for screen: ScreenDescriptor,
        expandedSize: CGSize = defaultExpandedSize,
        hitZoneWidth: CGFloat = defaultHitZoneWidth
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

        let panelWidth = min(max(expandedSize.width, notch.width + 40), frame.width)
        let panelHeight = min(expandedSize.height + notch.height, frame.height)
        let panel = CGRect(
            x: clamp(notch.midX - panelWidth / 2, lower: frame.minX, upper: frame.maxX - panelWidth),
            y: frame.maxY - panelHeight, width: panelWidth, height: panelHeight
        )

        let hitWidth = min(max(hitZoneWidth, notch.width), frame.width)
        let hit = CGRect(
            x: clamp(notch.midX - hitWidth / 2, lower: frame.minX, upper: frame.maxX - hitWidth),
            y: frame.maxY - notch.height, width: hitWidth, height: notch.height
        )
        return NotchLayout(kind: kind, notchRect: notch, hitZone: hit, panelFrame: panel)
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
