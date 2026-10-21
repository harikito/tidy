import AppKit
import SwiftUI
import AppCore

/// "Очистить": press and hold for `GestureTuning.holdDuration` while a ring fills around the button; at
/// 100 % the usual clean starts (with progress and the undo window). Releasing or leaving earlier rolls the
/// ring back and nothing happens. With VoiceOver, Reduce Motion or the "two clicks" setting the classic
/// two-step confirmation is used instead (`ConfirmMode.twoStep`).
struct HoldToCleanButton: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    var tuning: GestureTuning = .standard
    var isLarge = true
    /// Tells the owner a hold is in progress (the notch panel must not close).
    var onHoldingChange: (Bool) -> Void = { _ in }
    /// Debug snapshots: draw the ring at this fill.
    var ringOverride: Double?

    @State private var hold = HoldToConfirmModel()
    @State private var ring: Double = 0
    @State private var size: CGSize = .zero
    @State private var watcher: Task<Void, Never>?

    private var isEnabled: Bool { model.canCleanByGesture }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        Text("Очистить")
            .font(isLarge ? .body.weight(.semibold) : .callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, isLarge ? 16 : 12)
            .padding(.vertical, isLarge ? 7 : 4)
            .background(Color.accentColor.opacity(isEnabled ? 1 : 0.35), in: Capsule())
            .scaleEffect(hold.isHolding ? 0.97 : 1)
            .overlay {
                CapsuleOutline()
                    .trim(from: 0, to: ringOverride ?? ring)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .padding(-4)
                    .opacity((ringOverride ?? ring) > 0 ? 1 : 0)
            }
            .padding(4)
            .contentShape(Capsule())
            .background { GeometryReader { proxy in Color.clear.onAppear { size = proxy.size } } }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !hold.isHolding, ring == 0 { begin() }
                        let inside = CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8).contains(value.location)
                        if !inside { finish(hold.pointerExited()) }
                    }
                    .onEnded { _ in finish(hold.release(now: now)) }
            )
            .animation(.smooth(duration: 0.15), value: hold.isHolding)
            .help("Удерживайте, чтобы очистить")
            .accessibilityElement()
            .accessibilityLabel("Очистить")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.requestClean() }
            .onDisappear { cancelSilently() }
    }

    private func begin() {
        guard hold.press(now: now, isEnabled: isEnabled) else { return }
        onHoldingChange(true)
        withAnimation(.linear(duration: tuning.holdDuration)) { ring = 1 }
        watcher = Task { @MainActor in
            while !Task.isCancelled, hold.isHolding {
                try? await Task.sleep(for: .milliseconds(16))
                if let outcome = hold.update(now: now, isEnabled: isEnabled) { finish(outcome) }
            }
        }
    }

    private func finish(_ outcome: HoldToConfirmModel.Outcome?) {
        guard let outcome else { return }
        watcher?.cancel()
        watcher = nil
        onHoldingChange(false)
        switch outcome {
        case .confirmed:
            haptics.perform(.levelChange)
            Task {
                await model.cleanFromGesture()
                ring = 0
            }
        case .cancelled:
            haptics.perform(.generic)
            withAnimation(.smooth(duration: tuning.holdRollbackDuration)) { ring = 0 }
        }
    }

    private func cancelSilently() {
        watcher?.cancel()
        watcher = nil
        if hold.isHolding {
            _ = hold.pointerExited()
            onHoldingChange(false)
        }
        ring = 0
    }
}

/// Capsule outline that starts at the top center and runs clockwise, so the hold ring fills like a clock.
struct CapsuleOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let r = rect.height / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.midY), radius: r,
                    startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.midY), radius: r,
                    startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Which confirmation the clean button uses.
enum ConfirmMode {
    case hold
    case twoStep

    /// Hold is the default; two clicks for VoiceOver, Reduce Motion and when the user asked for it.
    @MainActor
    static func current(twoClicksSetting: Bool, reduceMotion: Bool) -> ConfirmMode {
        twoClicksSetting || reduceMotion || NSWorkspace.shared.isVoiceOverEnabled ? .twoStep : .hold
    }
}
