import AppKit
import SwiftUI

/// Every colour, font, distance, radius and size of the notch panel and the menu bar popover. Timings live
/// next to it in `NotchMotion` (same file). Views read these tokens and hold no numbers of their own.
///
/// The notch panel is always black (`colorScheme` forced to dark); the popover follows the system, so the
/// "ink" colours are white there in dark mode and black in light mode.
enum NotchTheme {
    enum Palette {
        /// White on dark, black on light, at the given strengths.
        private static func ink(dark: CGFloat, light: CGFloat) -> Color {
            tone(dark: NSColor(white: 1, alpha: dark), light: NSColor(white: 0, alpha: light))
        }

        private static func tone(dark: NSColor, light: NSColor) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            })
        }

        private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
            NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        }

        /// The panel itself: the colour of the display cutout.
        static let island = Color.black
        /// Opaque backing of a swipeable card: black in the panel, white in a light popover.
        static let surface = tone(dark: .black, light: .white)

        // Text. Contrast against the surface (WCAG AA needs 4.5:1): primary 21:1, secondary 8.6:1,
        // tertiary 5.3:1 on black; 15:1, 7.6:1 and 5.7:1 on white. Nothing readable is fainter than tertiary.
        static let textPrimary = ink(dark: 1, light: 0.88)
        static let textSecondary = ink(dark: 0.64, light: 0.68)
        static let textTertiary = ink(dark: 0.5, light: 0.6)

        // Shapes behind content: the selected row, quiet buttons, bar tracks, placeholders.
        static let fill = ink(dark: 0.1, light: 0.06)
        static let fillStrong = ink(dark: 0.18, light: 0.1)
        static let track = ink(dark: 0.16, light: 0.12)
        // Notch panel controls (ТЗ №3.1): one fill for what is on, a hairline for what is off. Selection reads
        // as "filled / outlined", not as two shades of grey. The popover keeps `fill` / `fillStrong`.
        /// Selected chip, quiet buttons ("Отмена", "Отменить"), placeholders.
        static let controlOn = ink(dark: 0.16, light: 0.1)
        /// Outline of an unselected chip and of a disabled "Очистить".
        static let controlOff = ink(dark: 0.22, light: 0.16)
        /// Under the "Всё чисто" check mark.
        static let successBadge = success.opacity(0.16)
        /// The quiet SANDBOX label of the notch panel: orange text on a faint orange, not a solid orange capsule.
        static let sandboxTint = sandbox.opacity(0.2)

        /// Free-space bar while the disk is not nearly full: neutral, never green.
        static let meter = ink(dark: 0.5, light: 0.45)
        /// Free-space bar of a nearly full disk (90 % and above): a muted ochre, calmer than `warning`.
        static let meterAlmostFull = tone(dark: rgb(0.84, 0.65, 0.4), light: rgb(0.54, 0.38, 0.12))

        /// The one prominent action: an ink capsule with the surface colour as its label.
        static let action = ink(dark: 1, light: 0.88)
        static let onAction = tone(dark: .black, light: .white)

        // Meaning only: freed space, a running editor, a failure.
        static let success = tone(dark: rgb(0.19, 0.82, 0.35), light: rgb(0.12, 0.48, 0.2))
        static let warning = tone(dark: rgb(1, 0.62, 0.04), light: rgb(0.63, 0.29, 0))
        static let danger = tone(dark: rgb(1, 0.27, 0.23), light: rgb(0.77, 0, 0.1))

        /// What a swipe uncovers under the card: clean (left) and undo (right). Labels on them are white.
        static let cleanZone = Color(red: 0.86, green: 0.2, blue: 0.18)
        static let undoZone = Color(white: 0.26)
        static let onZone = Color.white

        /// Debug runs on a test copy.
        static let sandbox = Color.orange
        static let onSandbox = Color.black
    }

    /// SF only. 11 pt is the smallest size anywhere.
    enum Typography {
        /// The one big thing on screen: the amount, or the percentage while cleaning.
        static let hero = Font.system(size: 34, weight: .semibold).monospacedDigit()
        /// Large digits read too loose at the default spacing.
        static let heroTracking: CGFloat = -0.8
        static let heroUnit = Font.system(size: 17, weight: .medium)
        /// The same amount in the popover, where it shares the space with lists.
        static let heroCompact = Font.system(size: 22, weight: .semibold).monospacedDigit()
        static let heroCompactTracking: CGFloat = -0.4
        static let heroCompactUnit = Font.system(size: 13, weight: .medium)

        static let title = Font.system(size: 15, weight: .semibold)
        static let body = Font.system(size: 13)
        static let bodyStrong = Font.system(size: 13, weight: .semibold)
        static let bodyDigits = Font.system(size: 13).monospacedDigit()
        static let caption = Font.system(size: 11)
        static let captionStrong = Font.system(size: 11, weight: .semibold)
        static let captionDigits = Font.system(size: 11).monospacedDigit()
        /// Editor chips of the notch panel: the name no lighter than medium (Dynamic Island text), the size
        /// and short statuses regular.
        static let chipLabel = Font.system(size: 12, weight: .medium)
        static let chipDetail = Font.system(size: 12)
        static let chipDigits = Font.system(size: 12).monospacedDigit()
        /// Seconds inside the countdown ring.
        static let ringDigits = Font.system(size: 11, weight: .bold).monospacedDigit()
        static let icon = Font.system(size: 13, weight: .medium)
        static let statusIcon = Font.system(size: 14, weight: .semibold)
    }

    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        /// Side margin of the notch panel content.
        static let panelSide: CGFloat = 20
        static let panelBottom: CGFloat = 10
        /// The swipeable card is this much wider than the text column on each side, so its rounded corners
        /// never clip the text.
        static let cardInset: CGFloat = 8
        static let buttonSide: CGFloat = 14
        /// The app icon sits in a chip with the same margin on its top, bottom and leading side, so it is
        /// concentric with the capsule's rounded end.
        static let chipLeading: CGFloat = (Size.editorChip - Size.chipIcon) / 2
        static let chipTrailing: CGFloat = s
    }

    /// Continuous corners everywhere. Notch panel rule (ТЗ №3.1): everything you press or that labels
    /// something is a capsule (buttons, chips, tags, bars); containers are concentric with the panel, so the
    /// swipe card, 12 pt from the panel's edge, is 24 − 12 = 12. `row` (8) is the popover's rows only.
    enum Radius {
        static let panel: CGFloat = 24
        /// Bottom corners of the physical cutout the panel grows from.
        static let cutout: CGFloat = 10
        static let card: CGFloat = 12
        static let row: CGFloat = 8
        static let icon: CGFloat = 5
        static let placeholder: CGFloat = 6
    }

    enum Size {
        /// Smallest height (and width) of anything clickable.
        static let minHit: CGFloat = 28
        /// One editor chip of the notch panel: icon, name, size, check. Never below `minHit`.
        static let editorChip: CGFloat = minHit
        static let chipIcon: CGFloat = 16
        static let appIcon: CGFloat = 20
        static let statusBadge: CGFloat = 32
        static let checkmark: CGFloat = 16
        static let checkmarkLine: CGFloat = 2
        /// Outline of the "off" controls of the notch panel.
        static let hairline: CGFloat = 1
        static let ring: CGFloat = 22
        static let ringLine: CGFloat = 2
        /// The fill ring that runs around "Очистить" while it is held, and its gap from the capsule.
        static let holdRingLine: CGFloat = 2.5
        static let holdRingGap: CGFloat = 4
        static let progressBar: CGFloat = 6
        static let meterBar: CGFloat = 4
        static let commitBar: CGFloat = 3
        /// Hero line plus caption: every stage of the cleaning area is at least this tall, so the panel does
        /// not change height between them.
        static let card: CGFloat = 60
        static let heroSkeleton = CGSize(width: 112, height: 30)
        /// Concave corners that join the panel to the screen edge: closed and open.
        static let earCollapsed: CGFloat = 6
        static let earExpanded: CGFloat = 10
    }

    /// The menu bar icon: the outline of the notch island with a short bar of cache inside it (see
    /// `StatusItemController.menuBarIcon`). A template image, so only shapes and opacity matter.
    enum MenuBarIcon {
        static let canvas = CGSize(width: 18, height: 18)
        /// The island outline: flat top with a small radius, soft bottom like the panel that drops from it.
        static let island = CGSize(width: 16, height: 10)
        static let islandTopRadius: CGFloat = 2
        static let islandBottomRadius: CGFloat = 5
        /// SF Symbols Regular weight next to the menu bar text.
        static let line: CGFloat = 1.5
        /// The cache inside the island; its gap from the line keeps the two apart at 1x.
        static let cache = CGSize(width: 9, height: 3)
        /// The cache bar while a clean is running: fainter, as if it is being cleared.
        static let cleaningOpacity: CGFloat = 0.45
    }

    enum Opacity {
        static let disabled: Double = 0.4
        /// Rows of editors that are locked while another one is cleaning.
        static let locked: Double = 0.5
        static let hintRest: Double = 0.75
        static let skeletonLow: Double = 0.45
    }
}

/// Every animation parameter of the notch panel and the popover. Durations are in seconds.
///
/// Springs are the system `.smooth` family (macOS 14): duration-based and velocity preserving when
/// interrupted. Things that grow or move take 0.25–0.45 s; only the panel opening has a little bounce.
/// Leaving content fades faster than that on purpose, so two states never share the screen. Only the
/// SwiftUI shape, opacity and scale are animated; the window never moves or resizes.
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

    /// Editor rows: sizes roll, checkboxes and statuses cross-fade, rows come and go on one spring.
    static let row = Animation.smooth(duration: 0.3)

    /// The open shape follows the content height continuously (rows appearing or leaving).
    static let contentHeight = Animation.smooth(duration: 0.36)

    /// Space switch with the panel open: the panel stays and answers with one soft scale 0.98 → 1.
    /// Switches closer together than `spaceNudgeDebounce` count as one series (one nudge). None with Reduce Motion.
    static let spaceNudgeScale: CGFloat = 0.98
    static let spaceNudgeSpring = Spring.smooth(duration: 0.25, extraBounce: 0.1)
    static let spaceNudge = Animation.spring(spaceNudgeSpring)
    static let spaceNudgeDebounce: TimeInterval = 0.3

    /// The cleaning bar follows the (already smoothed, ~20 updates a second) progress. A short linear glide
    /// joins the steps; a longer curve would make the bar trail behind the number.
    static let progressFill = Animation.linear(duration: 0.06)
    /// The big amount, the free-space counter after cleaning, and the "+N МБ" next to it.
    static let counter = Animation.smooth(duration: 0.45)
    static let freedBadge = Animation.smooth(duration: 0.4)
    static let freedBadgeOffset: CGFloat = 3

    /// Cleaning stages (card → progress → undo → card): exactly one is on screen, so the leaving one fades
    /// quickly and the next one scales in (0.98 → 1) just after.
    static let stageOut = Animation.easeOut(duration: 0.1)
    static let stageIn = Animation.smooth(duration: 0.28)
    static let stageInDelay: Double = 0.1
    static let stageScale: CGFloat = 0.98
    /// Layout follows the stage change.
    static let stageLayout = Animation.smooth(duration: 0.34)
    /// After an undo the card slides back in from the left.
    static let restoredCardIn = Animation.smooth(duration: 0.38, extraBounce: 0.18)
    static let restoredCardOffset: CGFloat = -28
    /// The check mark next to "освобождено" is drawn as a stroke.
    static let checkDraw = Animation.easeOut(duration: 0.3)
    /// "Возвращено N МБ" caption fades in and out.
    static let restoredCaption = Animation.smooth(duration: 0.25)

    /// Press feedback of the capsule buttons.
    static let press = Animation.easeOut(duration: 0.12)
    static let pressScale: CGFloat = 0.97
    /// The label of the zone under a swiped card, and its icon past the threshold.
    static let swipeLabel = Animation.smooth(duration: 0.25)
    static let swipeIconScale: CGFloat = 1.15
    /// How fast the zone shows as the card starts to move (1 = only at the threshold).
    static let swipeZoneRevealRate: Double = 2.5
    /// The swipe hint sways this far in the direction of the gesture; one way takes `hintSway`.
    static let hintSway = Animation.easeInOut(duration: 0.8)
    static let hintSwayDistance: CGFloat = -8
    static let hintArrow = Animation.easeInOut(duration: 0.65)
    static let hintArrowDistance: CGFloat = 5
    static let hintSettle = Animation.smooth(duration: 0.25)
    /// "Смахните вправо, чтобы вернуть" stays a little brighter this long, then settles.
    static let undoHintEmphasis: TimeInterval = 3.5
    /// Placeholder while the cache is being measured.
    static let skeletonPulse = Animation.easeInOut(duration: 0.9)

    /// With Reduce Motion: no springs, scale or loops, only short fades.
    static let reduced = Animation.easeInOut(duration: 0.15)
    /// With Reduce Motion the countdown is redrawn this often instead of every frame.
    static let reducedCountdownStep: TimeInterval = 0.25

    static func choose(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

/// Which surface a component shared by both windows is drawn on. The notch panel follows the shape and fill
/// rules of ТЗ №3.1 (capsules, one fill for "on", a hairline for "off"); the popover keeps its own look.
enum NotchSurface: Sendable {
    case popover
    case notch
}

extension EnvironmentValues {
    @Entry var notchSurface: NotchSurface = .popover
}
