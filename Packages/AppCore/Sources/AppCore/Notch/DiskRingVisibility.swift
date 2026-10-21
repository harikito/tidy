import Foundation

/// When the disk ring around the notch is drawn. Raw values are persisted in `UserDefaults`.
public enum DiskRingMode: String, Sendable, CaseIterable, Identifiable {
    /// Default: only while the pointer is near the notch, and on its own when the disk is ≥ 90 % full.
    case hoverOrLowSpace
    case always
    case never

    public var id: String { rawValue }
}

public enum DiskRingVisibility {
    /// Whether the ring is drawn. It is never drawn while the panel is expanded.
    public static func isVisible(
        mode: DiskRingMode, pointerNearNotch: Bool, panelExpanded: Bool, usedFraction: Double
    ) -> Bool {
        guard !panelExpanded else { return false }
        switch mode {
        case .never: return false
        case .always: return true
        case .hoverOrLowSpace: return pointerNearNotch || DiskRingLevel(usedFraction: usedFraction) == .critical
        }
    }

    /// The gentle low-space pulse: only when the ring is showing because space is low, not on hover,
    /// and never with Reduce Motion.
    public static func shouldPulse(
        mode: DiskRingMode, pointerNearNotch: Bool, panelExpanded: Bool, usedFraction: Double, reduceMotion: Bool
    ) -> Bool {
        !reduceMotion && !pointerNearNotch && mode != .never
            && isVisible(mode: mode, pointerNearNotch: false, panelExpanded: panelExpanded, usedFraction: usedFraction)
            && DiskRingLevel(usedFraction: usedFraction) == .critical
    }
}
