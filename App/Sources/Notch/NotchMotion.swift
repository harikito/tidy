import SwiftUI

/// Every animation parameter of the notch panel in one place. Tune here; durations are in seconds.
///
/// Springs are the system `.smooth` family (macOS 14): critically damped, duration-based and velocity
/// preserving when interrupted, the same family system UI uses. Only the SwiftUI shape, opacity and scale
/// are animated; the window never moves or resizes.
enum NotchMotion {
    /// Shape growing out of the notch. A little extra bounce gives the Dynamic-Island settle.
    static let openSpring = Spring.smooth(duration: 0.42, extraBounce: 0.06)
    /// Shape shrinking back into the notch. Shorter and without bounce, so it never overshoots.
    static let closeSpring = Spring.smooth(duration: 0.3)

    static let open = Animation.spring(openSpring)
    static let close = Animation.spring(closeSpring)

    /// Content fades and scales in after the shape has a head start, and leaves (fading and shrinking the same
    /// 4 %) before the shape closes.
    static let contentIn = Animation.smooth(duration: 0.3)
    static let contentInDelay: Double = 0.07
    static let contentOut = Animation.easeOut(duration: 0.12)
    static let contentInScale: CGFloat = 0.96

    /// Editor chips: size and status symbol cross-fade (numbers roll), width and selection follow on one spring.
    static let chip = Animation.spring(response: 0.3, dampingFraction: 0.8)
    static let chipSymbolScale: CGFloat = 0.8

    /// "Что удалится": the shape height grows continuously; rows cascade in.
    static let details = Animation.smooth(duration: 0.36)
    static let rowIn = Animation.smooth(duration: 0.26)
    /// Delay between consecutive rows (15–25 ms reads as a cascade, not a wait).
    static let rowStagger: Double = 0.02
    /// Rows after this index appear together with the last staggered one.
    static let maxStaggeredRows = 8
    static let rowInOffset: CGFloat = -4

    /// Space switch with the panel open: the panel stays and answers with one soft scale 0.98 → 1.
    /// Switches closer together than `spaceNudgeDebounce` count as one series (one nudge). None with Reduce Motion.
    static let spaceNudgeScale: CGFloat = 0.98
    static let spaceNudgeSpring = Spring.smooth(duration: 0.25, extraBounce: 0.1)
    static let spaceNudge = Animation.spring(spaceNudgeSpring)
    static let spaceNudgeDebounce: TimeInterval = 0.3

    /// Cleaning progress: button-to-bar morph and the minimum time the progress stays visible.
    static let progressMorph = Animation.smooth(duration: 0.3)
    static let progressMinimumDuration: TimeInterval = 0.7
    /// Free-space counter after cleaning, and the "+N МБ" next to it.
    static let counter = Animation.smooth(duration: 0.6)
    static let freedBadge = Animation.smooth(duration: 0.4)

    /// Cleaning stages (card → committing → progress → undo banner → card): exactly one is on screen, so the
    /// leaving one fades quickly and the next one scales in (0.98 → 1) just after.
    static let stageOut = Animation.easeOut(duration: 0.1)
    static let stageIn = Animation.smooth(duration: 0.28)
    static let stageInDelay: Double = 0.1
    static let stageScale: CGFloat = 0.98
    /// Layout follows the stage change (card / banner / bar heights, the list folding away).
    static let stageLayout = Animation.smooth(duration: 0.34)
    /// Red zone turns into the accent progress bar.
    static let zoneToBar = Animation.smooth(duration: 0.3)
    /// The progress label appears after the zone's label has gone.
    static let progressLabelIn = Animation.easeOut(duration: 0.15).delay(0.14)
    static let zoneLabelOut = Animation.easeOut(duration: 0.1)
    /// The undo banner's check mark is drawn as a stroke.
    static let checkDraw = Animation.easeOut(duration: 0.3)
    /// "Вернул N МБ" caption fades in and out.
    static let restoredCaption = Animation.smooth(duration: 0.25)

    /// With Reduce Motion: no springs, scale or pulse, only short fades.
    static let reduced = Animation.easeInOut(duration: 0.15)

    static func choose(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}
