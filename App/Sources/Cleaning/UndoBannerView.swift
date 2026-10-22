import SwiftUI
import AppCore

/// The undo banner, shared by the notch panel and the menu bar: a drawn check mark and "Освобождено N МБ" on
/// the left, a clear "Отменить" pill with a circular countdown on the right, and a thin strip underneath.
/// The strip and the ring are read from the view model's real undo deadline on every frame, never from a
/// separate animation, so they cannot drift from the window that actually closes.
struct UndoBannerView: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    var tuning: GestureTuning = .standard
    /// Swipe right on the banner undoes; `nil` leaves the banner without the gesture.
    var swipe: SwipeCleaner?
    /// Debug snapshots: freeze the countdown at this many seconds remaining / show this amount / force the
    /// Reduce Motion look.
    var remainingOverride: TimeInterval?
    var freedBytesOverride: Int64?
    var reduceMotionOverride: Bool?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }

    private var isRewinding: Bool { model.cleaningStage.stage == .restoring }
    private var freedText: String {
        "Освобождено \(SizeFormatter.string(fromBytes: freedBytesOverride ?? model.undoBanner?.freedBytes ?? 0))"
    }

    var body: some View {
        let banner = content
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 9)
        Group {
            if let swipe {
                SwipeToClean(cleaner: swipe, kind: .undo, identifier: "swipe.undo") { banner }
            } else {
                banner.background(Color.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var content: some View {
        if reduceMotion {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in rows }
        } else {
            TimelineView(.animation) { _ in rows }
        }
    }

    private var rows: some View {
        let countdown = model.undoCountdown ?? UndoCountdown(total: 5)
        let remaining = remainingOverride ?? model.undoRemaining ?? 0
        let fraction = isRewinding ? 1 : countdown.fraction(remaining: remaining)
        let warmth = isRewinding ? 0 : countdown.warmth(remaining: remaining)
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                AnimatedCheckmark(forceInstant: reduceMotion)
                Text(freedText)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 6)
                UndoPill(
                    fraction: fraction, warmth: warmth, seconds: countdown.seconds(remaining: remaining),
                    isEnabled: model.canUndo || remainingOverride != nil, smooth: !reduceMotion, rewind: tuning.undoRewindDuration
                ) {
                    haptics.perform(.generic)
                    Task { await model.undo() }
                }
                .animation(.easeOut(duration: tuning.undoRewindDuration), value: isRewinding)
            }
            CountdownStrip(fraction: fraction, warmth: warmth)
                .animation(.easeOut(duration: tuning.undoRewindDuration), value: isRewinding)
            if swipe != nil { UndoSwipeCaption() }
        }
    }
}

/// Green check drawn as a stroke in about 0.3 s (instantly with Reduce Motion).
struct AnimatedCheckmark: View {
    var forceInstant = false
    @State private var drawn: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool { forceInstant || systemReduceMotion }

    var body: some View {
        ZStack {
            Circle().fill(Color.green.opacity(0.2))
            CheckShape()
                .trim(from: 0, to: drawn)
                .stroke(Color.green, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .padding(7)
        }
        .frame(width: 26, height: 26)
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

/// "Отменить" with a ring that drains over the undo window and the whole seconds left inside it.
struct UndoPill: View {
    let fraction: Double
    let warmth: Double
    let seconds: Int
    let isEnabled: Bool
    let smooth: Bool
    let rewind: TimeInterval
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text("Отменить").font(.callout.weight(.semibold))
                ZStack {
                    Circle().stroke(.white.opacity(0.25), lineWidth: 2.2)
                    Circle()
                        .trim(from: 0, to: smooth ? fraction : steppedFraction)
                        .stroke(.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(seconds)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                }
                .frame(width: 22, height: 22)
            }
            .foregroundStyle(.white)
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .background(Capsule().fill(CountdownColor.pill(warmth: warmth)))
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel("Отменить очистку")
        .accessibilityValue("\(seconds) с")
    }

    /// Reduce Motion: no smooth drain, the ring only moves with the whole seconds.
    private var steppedFraction: Double { min(1, Double(seconds) / 5) }
}

/// Thin strip that is full at the start of the window and drains from right to left; it warms up over
/// the last stretch of the window.
struct CountdownStrip: View {
    let fraction: Double
    let warmth: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(CountdownColor.strip(warmth: warmth))
                    .frame(width: max(0, proxy.size.width * fraction))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Calm green-blue → warm orange for the last seconds.
enum CountdownColor {
    private static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> Color {
        Color(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t)
    }

    static func strip(warmth: Double) -> Color { mix((0.22, 0.78, 0.40), (1.0, 0.58, 0.12), warmth) }
    static func pill(warmth: Double) -> Color { mix((0.18, 0.46, 0.96), (0.95, 0.45, 0.14), warmth) }
}
