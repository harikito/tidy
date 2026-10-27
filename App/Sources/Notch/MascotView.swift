import SwiftUI
import AppCore

/// Glass capsule with a minimal face. Eyes and mouth are two animatable shapes, so every mood change is one
/// spring and nothing redraws between changes; only the sleeping breath loops, and only while sleeping.
struct MascotView: View {
    let state: MascotState
    /// -1...1, where the eyes look while awake (towards the chosen editor chip).
    var gaze: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    static let moodSpring = Animation.spring(response: 0.35, dampingFraction: 0.7)

    private var spec: FaceSpec { FaceSpec(state) }

    var body: some View {
        face
            .frame(width: 44, height: 30)
            .background(glass)
            .scaleEffect(scale)
            .shadow(color: Color(red: 0.42, green: 0.36, blue: 0.95).opacity(0.35), radius: 6, y: 2)
            .animation(reduceMotion ? nil : Self.moodSpring, value: state)
            .animation(reduceMotion ? nil : Self.moodSpring, value: gaze)
            .onChange(of: state, initial: true) { _, new in updateBreathing(new) }
            .accessibilityElement()
            .accessibilityLabel(Self.accessibilityText(state))
    }

    private var scale: CGFloat {
        switch state {
        case .sleeping: breathing ? 1.03 : 1.0
        case .interacting: 0.96
        case .celebrating: 1.06
        case .awake: 1.0
        }
    }

    private var face: some View {
        ZStack {
            HStack(spacing: 10) {
                eye
                eye
            }
            .offset(x: CGFloat(gaze) * 3 * spec.gazeFactor, y: -3)
            MouthShape(smile: spec.smile)
                .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: 10, height: 5)
                .opacity(spec.mouthOpacity)
                .offset(y: 7)
        }
    }

    private var eye: some View {
        EyeShape(openness: spec.openness, bend: spec.bend)
            .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 9, height: 9)
    }

    private var glass: some View {
        Capsule()
            .fill(.ultraThinMaterial)
            .overlay(
                Capsule().fill(
                    LinearGradient(
                        colors: [Color(white: 0.22).opacity(0.75), Color(red: 0.36, green: 0.30, blue: 0.85).opacity(0.55)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
            )
            .overlay(
                // Inner glow: a soft light rim just inside the edge.
                Capsule().strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1
                )
            )
    }

    private func updateBreathing(_ new: MascotState) {
        guard new == .sleeping, !reduceMotion else {
            withAnimation(Self.moodSpring) { breathing = false }
            return
        }
        withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { breathing = true }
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
    /// Arc of a closed eye: +1 `‿` (asleep), -1 `^` (happy).
    let bend: CGFloat
    /// Mouth curve: 0 flat, 1 wide smile.
    let smile: CGFloat
    let mouthOpacity: Double
    let gazeFactor: Double

    init(_ state: MascotState) {
        switch state {
        case .sleeping:
            (openness, bend, smile, mouthOpacity, gazeFactor) = (0, 0.5, 0, 0, 0)
        case .awake:
            (openness, bend, smile, mouthOpacity, gazeFactor) = (1, 0, 0.25, 1, 1)
        case .interacting:
            (openness, bend, smile, mouthOpacity, gazeFactor) = (0.35, 0, 0.1, 1, 0)
        case .celebrating:
            (openness, bend, smile, mouthOpacity, gazeFactor) = (0, -1, 1, 1, 0)
        }
    }
}

/// An eye that morphs between an open ellipse (`openness` 1) and a closed arc (`openness` 0, shape by `bend`).
private struct EyeShape: Shape {
    var openness: CGFloat
    var bend: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(openness, bend) }
        set { openness = newValue.first; bend = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midY = rect.midY
        if openness > 0.02 {
            let h = max(1.5, rect.height * openness)
            path.addEllipse(in: CGRect(x: rect.minX + rect.width * 0.15, y: midY - h / 2, width: rect.width * 0.7, height: h))
        }
        // The closed arc fades into the ellipse as it opens, by shrinking its curve to the midline.
        let arc = max(0, 1 - openness * 3)
        if arc > 0 {
            let depth = bend * rect.height * 0.45 * arc
            path.move(to: CGPoint(x: rect.minX, y: midY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: midY), control: CGPoint(x: rect.midX, y: midY + depth * 2))
        }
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
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + 1))
        let control = CGPoint(x: rect.midX, y: rect.minY + 1 + rect.height * smile * 1.6)
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + 1), control: control)
        return path
    }
}
