import SwiftUI
import AppCore

/// Done, and still undoable. Shared by the notch panel and the menu bar: the freed amount where the card had
/// "можно освободить", a drawn check mark with "освобождено" under it, and a quiet "Отменить" capsule with a
/// countdown ring on the right. The ring is read from the view model's real undo deadline on every frame,
/// never from a separate animation, so it cannot drift from the window that actually closes.
struct UndoBannerView: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    var tuning: GestureTuning = .standard
    /// Swipe right on the banner undoes; `nil` leaves the banner without the gesture.
    var swipe: SwipeCleaner?
    var minHeight: CGFloat = NotchTheme.Size.card
    var isCompact = false
    /// Debug snapshots: freeze the countdown at this many seconds remaining / show this amount / force the
    /// Reduce Motion look.
    var remainingOverride: TimeInterval?
    var freedBytesOverride: Int64?
    var reduceMotionOverride: Bool?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }

    /// Only for a frozen debug frame without a live window; the real length comes from the view model.
    private static let placeholderWindow: TimeInterval = 5

    private var isRewinding: Bool { model.cleaningStage.stage == .restoring }
    private var freedText: String {
        SizeFormatter.string(fromBytes: freedBytesOverride ?? model.undoBanner?.freedBytes ?? 0)
    }

    var body: some View {
        let banner = content.padding(.horizontal, NotchTheme.Spacing.cardInset)
        Group {
            if let swipe {
                SwipeToClean(cleaner: swipe, kind: .undo, identifier: "swipe.undo") { banner }
            } else {
                banner.background(
                    NotchTheme.Palette.surface,
                    in: RoundedRectangle(cornerRadius: NotchTheme.Radius.card, style: .continuous)
                )
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var content: some View {
        if reduceMotion {
            TimelineView(.periodic(from: .now, by: NotchMotion.reducedCountdownStep)) { _ in rows }
        } else {
            TimelineView(.animation) { _ in rows }
        }
    }

    private var rows: some View {
        let countdown = model.undoCountdown ?? UndoCountdown(total: Self.placeholderWindow)
        let remaining = remainingOverride ?? model.undoRemaining ?? 0
        let seconds = countdown.seconds(remaining: remaining)
        // Reduce Motion: no smooth drain, the ring only moves with the whole seconds.
        let shown = reduceMotion ? countdown.fraction(remaining: Double(seconds)) : countdown.fraction(remaining: remaining)
        let rewind = Animation.easeOut(duration: tuning.undoRewindDuration)
        return VStack(alignment: .leading, spacing: NotchTheme.Spacing.xs) {
            HStack(spacing: NotchTheme.Spacing.m) {
                VStack(alignment: .leading, spacing: 0) {
                    HeroAmount(text: freedText, isCompact: isCompact)
                    status
                }
                Spacer(minLength: NotchTheme.Spacing.s)
                UndoPill(
                    fraction: isRewinding ? 1 : shown,
                    warmth: isRewinding ? 0 : countdown.warmth(remaining: remaining),
                    seconds: seconds, isEnabled: model.canUndo || remainingOverride != nil
                ) {
                    haptics.perform(.generic)
                    Task { await model.undo() }
                }
                .animation(rewind, value: isRewinding)
            }
            .frame(minHeight: minHeight)
            if swipe != nil { UndoSwipeCaption() }
        }
    }

    /// One text slot under the amount: "освобождено" with its check mark, "возвращаем…" during an undo.
    private var status: some View {
        HStack(spacing: NotchTheme.Spacing.xs) {
            if !isRewinding { AnimatedCheckmark(forceInstant: reduceMotion) }
            Text(isRewinding ? String(localized: "undo.status.rewinding") : String(localized: "undo.status.freed"))
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(isRewinding ? NotchTheme.Palette.textSecondary : NotchTheme.Palette.success)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isRewinding ? String(localized: "undo.a11y.rewinding") : String(localized: "undo.a11y.freed \(freedText)"))
    }
}

/// Check mark drawn as a stroke in about 0.3 s (instantly with Reduce Motion).
struct AnimatedCheckmark: View {
    var forceInstant = false
    @State private var drawn: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { forceInstant || systemReduceMotion }

    var body: some View {
        CheckShape()
            .trim(from: 0, to: drawn)
            .stroke(
                NotchTheme.Palette.success,
                style: StrokeStyle(lineWidth: NotchTheme.Size.checkmarkLine, lineCap: .round, lineJoin: .round)
            )
            .padding(NotchTheme.Size.checkmarkLine * 2)
            .frame(width: NotchTheme.Size.checkmark, height: NotchTheme.Size.checkmark)
            .onAppear {
                if reduceMotion { drawn = 1 } else { withAnimation(NotchMotion.checkDraw) { drawn = 1 } }
            }
            .accessibilityHidden(true)
    }

    private struct CheckShape: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.06))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.06))
            return path
        }
    }
}

/// "Отменить": a quiet capsule with the countdown ring and the whole seconds left inside it.
struct UndoPill: View {
    let fraction: Double
    let warmth: Double
    let seconds: Int
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.notchSurface) private var surface

    /// In the notch panel the pill is exactly as tall as "Очистить", with the ring concentric in its end.
    private var ringMargin: CGFloat {
        surface == .notch ? (NotchTheme.Size.minHit - NotchTheme.Size.ring) / 2 : NotchTheme.Spacing.xs
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: NotchTheme.Spacing.s) {
                Text("action.undo")
                    .font(NotchTheme.Typography.bodyStrong)
                    .foregroundStyle(NotchTheme.Palette.textPrimary)
                    .fixedSize()
                CountdownRing(fraction: fraction, warmth: warmth, seconds: seconds)
            }
            .padding(.leading, NotchTheme.Spacing.buttonSide)
            .padding([.trailing, .vertical], ringMargin)
            .background(surface == .notch ? NotchTheme.Palette.controlOn : NotchTheme.Palette.fillStrong, in: Capsule())
            .opacity(isEnabled ? 1 : NotchTheme.Opacity.disabled)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel("undo.a11y.button")
        .accessibilityValue("undo.a11y.seconds \(seconds)")
    }
}
