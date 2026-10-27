import SwiftUI
import AppCore

/// The mascot as the notch header shows it. Reads the coordinator here rather than in `NotchPanelContent`, so
/// a size change in any editor re-renders this small view only, not the whole panel.
struct NotchMascot: View {
    let model: CleaningViewModel
    let stage: CleaningStageModel.Stage
    var coordinator: CleaningCoordinator?

    var body: some View {
        MascotView(state: mood, gaze: gaze)
    }

    private var mood: MascotState {
        MascotState(
            totalCleanableBytes: coordinator?.totalCleanableBytes ?? model.cleanableBytes,
            stage: stage,
            isCleaningAll: coordinator?.isCleaningAll ?? false
        )
    }

    private var gaze: Double {
        guard let rows = coordinator?.editorRows else { return 0 }
        return MascotState.gaze(activeIndex: rows.firstIndex(where: \.isActive), count: rows.count)
    }
}

/// Glass capsule with a minimal face. Eyes and mouth are animatable shapes, so a mood change is one
/// interruptible spring and nothing redraws between changes. The only loop is the sleeping breath, run by a
/// keyframe animator that stops (and settles at 1.0) as soon as the mascot wakes or Reduce Motion turns on.
struct MascotView: View {
    let state: MascotState
    /// -1...1, where the eyes look while awake (towards the chosen editor chip).
    var gaze: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Height matches the editor chips' rhythm (caption + 3 pt padding, ~19 pt) plus a little presence;
    /// the header row is always this tall, so moods never shift the layout.
    static let size = CGSize(width: 38, height: 24)
    static let moodSpring = Animation.spring(response: 0.35, dampingFraction: 0.7)
    private static let indigo = Color(red: 0.36, green: 0.31, blue: 0.92)

    private var face: FaceSpec { FaceSpec(state) }
    /// Reduce Motion: mood changes snap; there is no loop at all.
    private var moodAnimation: Animation? { reduceMotion ? nil : Self.moodSpring }

    var body: some View {
        faceLayer
            .frame(width: Self.size.width, height: Self.size.height)
            .background(capsule)
            .compositingGroup()
            .scaleEffect(face.scale)
            .animation(moodAnimation, value: state)
            .animation(moodAnimation, value: gaze)
            .keyframeAnimator(initialValue: CGFloat(1), repeating: state.breathes && !reduceMotion) { content, breath in
                content.scaleEffect(breath)
            } keyframes: { _ in
                CubicKeyframe(1.03, duration: 2.4)
                CubicKeyframe(1.0, duration: 2.4)
            }
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Self.accessibilityText(state))
    }

    private var faceLayer: some View {
        ZStack {
            HStack(spacing: 8) {
                eye
                eye
            }
            .offset(x: CGFloat(gaze) * 2.5 * face.gazeFactor, y: -2.5)
            MouthShape(smile: face.smile)
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 8, height: 4)
                .opacity(face.mouthOpacity)
                .offset(y: 6)
        }
    }

    /// Filled and stroked with the same path: open, it reads as a solid eye; closed, the fill is empty and the
    /// stroke is the `‿` / `^` line. One path the whole way, so it morphs without a pop.
    private var eye: some View {
        let shape = EyeShape(openness: face.openness, bend: face.bend)
        return shape.fill(.white)
            .overlay(shape.stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)))
            .frame(width: 7, height: 7)
    }

    /// The panel behind is opaque black, so a backdrop material would only blur black at the cost of a blur
    /// pass. The "glass" is drawn instead: a charcoal-to-indigo body, a top specular sheen and a hairline rim.
    private var capsule: some View {
        Capsule(style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(white: 0.20), Self.indigo.opacity(0.85)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .overlay(
                Capsule(style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center))
            )
            .overlay(
                // Inner glow: a light rim just inside the edge, brighter on top like light from above.
                Capsule(style: .continuous).strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.4), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75
                )
            )
            .shadow(color: Self.indigo.opacity(0.45), radius: 5, y: 1)
    }

    static func accessibilityText(_ state: MascotState) -> String {
        switch state {
        case .sleeping: "Талисман спит: кеш пуст"
        case .awake: "Талисман следит за кешем"
        case .interacting: "Талисман ждёт очистки"
        case .celebrating: "Талисман радуется: кеш очищен"
        }
    }
}

/// Per-mood face parameters: one place that says what each `MascotState` looks like.
private struct FaceSpec {
    /// 0 = closed line, 1 = round open eye.
    let openness: CGFloat
    /// Arc of the eye's midline: +1 `‿` (asleep), -1 `^` (happy), 0 straight.
    let bend: CGFloat
    /// Mouth curve: 0 flat, 1 wide smile.
    let smile: CGFloat
    let mouthOpacity: Double
    let gazeFactor: Double
    let scale: CGFloat

    init(_ state: MascotState) {
        switch state {
        case .sleeping:
            (openness, bend, smile, mouthOpacity, gazeFactor, scale) = (0, 0.6, 0, 0, 0, 1)
        case .awake:
            (openness, bend, smile, mouthOpacity, gazeFactor, scale) = (1, 0, 0.3, 1, 1, 1)
        case .interacting:
            (openness, bend, smile, mouthOpacity, gazeFactor, scale) = (0.3, 0, 0.1, 1, 0, 0.96)
        case .celebrating:
            (openness, bend, smile, mouthOpacity, gazeFactor, scale) = (0, -1, 1, 1, 0, 1.06)
        }
    }
}

/// A lens between two quadratic curves sharing their end points. `openness` pulls the curves apart into a
/// round eye; at 0 they coincide into one arc whose direction is `bend`. Pure vector: crisp at any scale.
private struct EyeShape: Shape {
    var openness: CGFloat
    var bend: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(openness, bend) }
        set { openness = newValue.first; bend = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let midY = rect.midY
        // A quad curve peaks at half its control offset, so the controls go twice as far as the visible arc.
        let arc = bend * rect.height * 0.4
        let spread = openness * rect.height
        let left = CGPoint(x: rect.minX, y: midY)
        let right = CGPoint(x: rect.maxX, y: midY)
        var path = Path()
        path.move(to: left)
        path.addQuadCurve(to: right, control: CGPoint(x: rect.midX, y: midY + arc - spread))
        path.addQuadCurve(to: left, control: CGPoint(x: rect.midX, y: midY + arc + spread))
        path.closeSubpath()
        return path
    }
}

private struct MouthShape: Shape {
    var smile: CGFloat

    var animatableData: CGFloat {
        get { smile }
        set { smile = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        let control = CGPoint(x: rect.midX, y: rect.minY + rect.height * smile * 2)
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: control)
        return path
    }
}
