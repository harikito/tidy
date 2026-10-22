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

/// Permanent "Свайпни для очистки" under the card. The arrow keeps moving on first run and while the pointer
/// is over the card, so the gesture is discoverable without reading the text.
struct SwipeHintPill: View {
    /// First-run emphasis or hover over the card.
    var isEmphasized: Bool

    var body: some View {
        HStack(spacing: 6) {
            SwipeArrow(direction: .left, isActive: isEmphasized)
            Text("Свайпни для очистки")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(isEmphasized ? Color.accentColor : Color.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.accentColor.opacity(isEmphasized ? 0.2 : 0.1)))
        .animation(.smooth(duration: 0.25), value: isEmphasized)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Свайпни влево двумя пальцами, чтобы очистить")
    }
}

/// Under the undo banner's countdown: for the first seconds the full toast "Свайпни вправо, чтобы отменить
/// очистку" with a moving arrow, then the short permanent caption "Свайпни вправо, чтобы вернуть". Both
/// occupy the same slot, so the banner never changes height.
struct UndoSwipeCaption: View {
    var toastDuration: TimeInterval = 3.5

    @State private var showsToast = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if showsToast {
                HStack(spacing: 6) {
                    Text("Свайпни вправо, чтобы отменить очистку")
                    SwipeArrow(direction: .right, isActive: true)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.accentColor.opacity(0.85)))
                .transition(.opacity)
            } else {
                HStack(spacing: 5) {
                    Text("Свайпни вправо, чтобы вернуть")
                    Image(systemName: "arrow.right")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .transition(.opacity)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .frame(height: 20)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: showsToast)
        .task {
            try? await Task.sleep(for: .seconds(toastDuration))
            showsToast = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Свайпни вправо, чтобы отменить очистку")
    }
}
