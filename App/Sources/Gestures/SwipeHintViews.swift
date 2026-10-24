import SwiftUI

/// Arrow that nudges in the swipe direction while `isActive` (first run, hover, the post-clean toast) and
/// rests otherwise. With Reduce Motion it never moves.
struct SwipeArrow: View {
    enum Direction { case left, right }

    let direction: Direction
    var isActive = false

    @State private var nudged = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var travel: CGFloat { direction == .left ? -5 : 5 }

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
            withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) { nudged = true }
        } else {
            withAnimation(.smooth(duration: 0.2)) { nudged = false }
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
        HStack(spacing: 5) {
            Image(systemName: "hand.draw")
            Text("Смахни влево, чтобы очистить")
        }
            .font(.caption)
            .foregroundStyle(.secondary)
            // Moves strictly to the left (0 → -8 pt) and back, the direction of the gesture.
            .offset(x: swayed ? -8 : 0)
            .opacity(swayed || isEmphasized ? 1 : 0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { swayed = true }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Смахни влево двумя пальцами, чтобы очистить")
    }
}

/// Under the undo banner's countdown: one quiet line, "Свайпни вправо, чтобы вернуть" with an arrow. For the
/// first seconds it is a little brighter and the arrow nudges; then it settles to the secondary tone. No
/// background, so the banner keeps its height and the dark panel stays calm.
struct UndoSwipeCaption: View {
    var emphasisDuration: TimeInterval = 3.5

    @State private var isEmphasized = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            Text("Свайпни вправо, чтобы вернуть")
            SwipeArrow(direction: .right, isActive: isEmphasized)
        }
        .font(.caption2)
        .foregroundStyle(isEmphasized ? Color.primary.opacity(0.7) : Color.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .frame(height: 16)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isEmphasized)
        .task {
            try? await Task.sleep(for: .seconds(emphasisDuration))
            isEmphasized = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Свайпни вправо, чтобы вернуть")
    }
}
