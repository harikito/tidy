import SwiftUI

/// Arrow that nudges in the swipe direction while `isActive` (first run, hover, the post-clean toast) and
/// rests otherwise. With Reduce Motion it never moves.
struct SwipeArrow: View {
    enum Direction { case left, right }

    let direction: Direction
    var isActive = false

    @State private var nudged = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var travel: CGFloat { direction == .left ? -NotchMotion.hintArrowDistance : NotchMotion.hintArrowDistance }

    var body: some View {
        Image(systemName: direction == .left ? "arrow.left" : "arrow.right")
            .fontWeight(.semibold)
            .offset(x: nudged ? travel : 0)
            .onAppear { update(active: isActive) }
            .onChange(of: isActive) { _, active in update(active: active) }
            .accessibilityHidden(true)
    }

    private func update(active: Bool) {
        guard !reduceMotion else { nudged = false; return }
        if active {
            withAnimation(NotchMotion.hintArrow.repeatForever(autoreverses: true)) { nudged = true }
        } else {
            withAnimation(NotchMotion.hintSettle) { nudged = false }
        }
    }
}

/// Quiet one-line hint under the card: hand and text, no arrow or background. It sways to the left, the swipe direction.
struct SwipeHint: View {
    /// First-run emphasis or hover over the card.
    var isEmphasized: Bool

    @State private var swayed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: NotchTheme.Spacing.xs) {
            Image(systemName: "hand.draw")
            Text("Смахни влево, чтобы очистить")
        }
            .font(NotchTheme.Typography.caption)
            .foregroundStyle(NotchTheme.Palette.textSecondary)
            // Moves strictly to the left and back, the direction of the gesture.
            .offset(x: swayed ? NotchMotion.hintSwayDistance : 0)
            .opacity(swayed || isEmphasized ? 1 : NotchTheme.Opacity.hintRest)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(NotchMotion.hintSway.repeatForever(autoreverses: true)) { swayed = true }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Смахни влево двумя пальцами, чтобы очистить")
    }
}

/// Under the undo banner's countdown: one quiet line, "Свайпни вправо, чтобы вернуть" with an arrow. For the
/// first seconds it is a little brighter and the arrow nudges; then it settles to the quietest tone. No
/// background, so the dark panel stays calm.
struct UndoSwipeCaption: View {
    var emphasisDuration: TimeInterval = NotchMotion.undoHintEmphasis

    @State private var isEmphasized = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: NotchTheme.Spacing.xs) {
            Text("Свайпни вправо, чтобы вернуть")
            SwipeArrow(direction: .right, isActive: isEmphasized)
        }
        .font(NotchTheme.Typography.caption)
        .foregroundStyle(isEmphasized ? NotchTheme.Palette.textSecondary : NotchTheme.Palette.textTertiary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(reduceMotion ? nil : NotchMotion.hintSettle, value: isEmphasized)
        .task {
            try? await Task.sleep(for: .seconds(emphasisDuration))
            isEmphasized = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Свайпни вправо, чтобы вернуть")
    }
}
