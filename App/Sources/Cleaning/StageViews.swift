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

/// Everything that replaces the card while a clean runs: the progress, then the undo banner. Exactly one of
/// them is on screen; the notch panel and the menu bar both use this view.
///
/// Both keep the card's layout (a big value on the left, the action on the right) and its height, so the
/// panel does not jump between stages.
struct CleaningStatusArea: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    var tuning: GestureTuning = .standard
    let undoSwipe: SwipeCleaner
    /// Height of the card these stages replace.
    var cardHeight: CGFloat = NotchTheme.Size.card
    /// The popover's smaller type.
    var isCompact = false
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
                    minHeight: cardHeight, isCompact: isCompact
                )
                .transition(transition)
            }
            if stage == .success || stage == .restoring {
                UndoBannerView(
                    model: model, haptics: haptics, tuning: tuning, swipe: undoSwipe, minHeight: cardHeight,
                    isCompact: isCompact, remainingOverride: remainingOverride,
                    freedBytesOverride: freedBytesOverride, reduceMotionOverride: reduceMotionOverride
                )
                .transition(transition)
            }
        }
        .animation(NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion), value: stage)
        .onChange(of: reduceMotion, initial: true) { _, reduced in model.prefersReducedMotion = reduced }
    }
}

/// Cleaning in progress: how much is freed so far as the big amount (in the unit of the total, so the width
/// does not jump), "из N" next to it, and one bar that fills in step with the number. Before the first real
/// progress arrives it reads "0 МБ".
struct StageProgressView: View {
    let isCommitting: Bool
    let progress: CleaningProgress?
    var minHeight: CGFloat = NotchTheme.Size.card
    var isCompact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var total: Int64 { progress?.totalBytes ?? 0 }
    private var widestText: String {
        progress == nil ? PanelText.cleaningStartAmount : PanelText.cleaningFreed(bytes: total, total: total)
    }

    private var freedText: String {
        guard !isCommitting, let progress else { return PanelText.cleaningStartAmount }
        return PanelText.cleaningFreed(bytes: progress.freedBytes, total: progress.totalBytes)
    }

    private var detail: String {
        guard !isCommitting, let progress else { return PanelText.cleaningPreparing }
        return PanelText.cleaningOutOf(total: progress.totalBytes)
    }

    var body: some View {
        let fraction = isCommitting ? 0 : (progress?.fraction ?? 0)
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: NotchTheme.Spacing.s) {
                // The full total, invisible, reserves the width of the widest value, so the "из N" does not shift.
                ZStack(alignment: .leading) {
                    HeroAmount(text: widestText, isCompact: isCompact)
                        .hidden()
                    HeroAmount(text: freedText, isCompact: isCompact, animatesChanges: false)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                Text(detail)
                    .font(NotchTheme.Typography.captionDigits)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
                    .lineLimit(1)
            }
            ProgressBar(fraction: fraction, tint: NotchTheme.Palette.action, height: NotchTheme.Size.progressBar)
        }
        .frame(minHeight: minHeight)
        .padding(.horizontal, NotchTheme.Spacing.cardInset)
        .animation(reduceMotion ? nil : NotchMotion.progressFill, value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isCommitting ? PanelText.cleaningPreparing : (progress?.text ?? PanelText.cleaningPreparing))
    }
}
