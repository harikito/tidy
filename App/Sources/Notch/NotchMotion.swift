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
    /// Quick close when the user swipes to another Space.
    static let spaceCloseDuration: TimeInterval = 0.22
    static let spaceCloseSpring = Spring.smooth(duration: spaceCloseDuration)

    static let open = Animation.spring(openSpring)
    static let close = Animation.spring(closeSpring)
    static let spaceClose = Animation.spring(spaceCloseSpring)

    /// Content fades and scales in after the shape has a head start, and leaves before the shape closes.
    static let contentIn = Animation.smooth(duration: 0.3)
    static let contentInDelay: Double = 0.07
    static let contentOut = Animation.easeOut(duration: 0.12)
    static let contentInScale: CGFloat = 0.96

    /// "Что удалится": the shape height grows continuously; rows cascade in.
    static let details = Animation.smooth(duration: 0.36)
    static let rowIn = Animation.smooth(duration: 0.26)
    /// Delay between consecutive rows (15–25 ms reads as a cascade, not a wait).
    static let rowStagger: Double = 0.02
    /// Rows after this index appear together with the last staggered one.
    static let maxStaggeredRows = 8
    static let rowInOffset: CGFloat = -4

    /// After a Space change, wait this long for the desktop to settle before reopening.
    static let spaceSettle: TimeInterval = 0.2

    /// Disk ring fade on hover (appears before the panel's 100 ms open debounce completes).
    static let ringFade = Animation.easeInOut(duration: 0.15)
    /// Low-space pulse: one slow breath every ~4 s, dimming to `ringPulseOpacity`.
    static let ringPulse = Animation.easeInOut(duration: 2).repeatForever(autoreverses: true)
    static let ringPulseOpacity = 0.5

    /// Cleaning progress: button-to-bar morph and the minimum time the progress stays visible.
    static let progressMorph = Animation.smooth(duration: 0.3)
    static let progressMinimumDuration: TimeInterval = 0.7
    /// Free-space counter after cleaning.
    static let counter = Animation.smooth(duration: 0.6)

    /// With Reduce Motion: no springs, scale or pulse, only short fades.
    static let reduced = Animation.easeInOut(duration: 0.15)

    static func choose(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}
