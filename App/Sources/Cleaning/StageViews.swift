import SwiftUI
import AppCore

extension AnyTransition {
    /// One stage leaves quickly, the next scales in (0.98 → 1) just after: never two at once.
    static func cleaningStage(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: NotchMotion.stageScale))
                .animation(NotchMotion.stageIn.delay(NotchMotion.stageInDelay)),
            removal: .opacity.animation(NotchMotion.stageOut)
        )
    }
}

/// Everything that replaces the card while a clean runs: the committing zone and progress bar, then the
/// undo banner. Exactly one of them is on screen; the notch panel and the menu bar both use this view.
struct CleaningStatusArea: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    var tuning: GestureTuning = .standard
    let undoSwipe: SwipeCleaner
    /// Height of the card the red zone grew from, so the zone and the card line up.
    var cardHeight: CGFloat = 66
    /// Debug snapshots: draw this stage / progress / countdown instead of the live ones.
    var stageOverride: CleaningStageModel.Stage?
    var progressOverride: CleaningProgress?
    var remainingOverride: TimeInterval?
    var freedBytesOverride: Int64?
    var reduceMotionOverride: Bool?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stage: CleaningStageModel.Stage { stageOverride ?? model.cleaningStage.stage }

    var body: some View {
        let transition = AnyTransition.cleaningStage(reduceMotion: reduceMotion)
        ZStack(alignment: .top) {
            if stage == .committing || stage == .progress {
                StageProgressView(
                    isCommitting: stage == .committing, progress: progressOverride ?? model.cleaningProgress,
                    cardHeight: cardHeight
                )
                .transition(transition)
            }
            if stage == .success || stage == .restoring {
                UndoBannerView(
                    model: model, haptics: haptics, tuning: tuning, swipe: undoSwipe, remainingOverride: remainingOverride,
                    freedBytesOverride: freedBytesOverride, reduceMotionOverride: reduceMotionOverride
                )
                .transition(transition)
            }
        }
        .animation(NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion), value: stage)
    }
}

/// The red zone (committing) that turns into the accent progress bar. The shape, height, corners and colour
/// all animate with one value, and the two labels never share the screen: the zone's label leaves first,
/// then the "Освобождено X из Y" text appears under the bar.
struct StageProgressView: View {
    let isCommitting: Bool
    let progress: CleaningProgress?
    let cardHeight: CGFloat

    static let barHeight: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fraction = isCommitting ? 1 : (progress?.fraction ?? 0)
        let morph = NotchMotion.choose(NotchMotion.zoneToBar, reduceMotion: reduceMotion)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let height = isCommitting ? cardHeight : Self.barHeight
                let radius = isCommitting ? 12 : Self.barHeight / 2
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.white.opacity(isCommitting ? 0 : 0.12))
                    // Red zone below, accent bar fading in on top of the same shape: the colour flows from
                    // red to accent without passing through a dark in-between.
                    ZStack {
                        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Self.zoneGradient)
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(Color.accentColor)
                            .opacity(isCommitting ? 0 : 1)
                    }
                    .frame(width: max(height, proxy.size.width * fraction))
                    Label("Очищаю…", systemImage: "trash.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .opacity(isCommitting ? 1 : 0)
                        .animation(NotchMotion.zoneLabelOut, value: isCommitting)
                }
                .frame(height: height)
                .animation(morph, value: isCommitting)
            }
            .frame(height: isCommitting ? cardHeight : Self.barHeight)
            .animation(morph, value: isCommitting)

            // A different view once the progress exists, so the first text fades in instead of rolling in.
            // The wrapper is stable, so its opacity (and delay) animates even when the text inside is replaced.
            ZStack(alignment: .topLeading) {
                if let progress {
                    // No insertion transition: the opacity below (with its delay) is the only fade.
                    Text(progress.text).contentTransition(.numericText()).transition(.identity)
                } else {
                    Text(" ").transition(.identity)
                }
            }
            .font(.callout)
            .monospacedDigit()
            .lineLimit(2)
            .opacity(isCommitting ? 0 : 1)
            .animation(isCommitting ? NotchMotion.zoneLabelOut : NotchMotion.progressLabelIn, value: isCommitting)
            .frame(height: isCommitting ? 0 : nil, alignment: .top)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int((fraction * 100).rounded())) %")
    }

    private static let zoneGradient = LinearGradient(
        colors: [Color(red: 0.95, green: 0.42, blue: 0.16), Color(red: 0.88, green: 0.16, blue: 0.2)],
        startPoint: .leading, endPoint: .trailing
    )
}
