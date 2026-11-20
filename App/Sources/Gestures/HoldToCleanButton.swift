import AppKit
import SwiftUI
import AppCore

/// "Очистить": press and hold for `GestureTuning.holdDuration` while a ring fills around the button; at
/// 100 % the usual clean of the checked editors starts (with progress and the undo window). Releasing or leaving earlier rolls the
/// ring back and nothing happens. With VoiceOver, Reduce Motion or the "two clicks" setting the classic
/// two-step confirmation is used instead (`ConfirmMode.twoStep`).
struct HoldToCleanButton: View {
    let coordinator: CleaningCoordinator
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
    @Environment(\.notchSurface) private var surface

    private var isEnabled: Bool { coordinator.canCleanByGesture }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        // The one prominent action: an ink capsule. While it is held, a ring of the same ink runs around it.
        let gap = NotchTheme.Size.holdRingGap
        Text("Очистить")
            .font(NotchTheme.Typography.bodyStrong)
            .lineLimit(1)
            .foregroundStyle(isEnabled ? NotchTheme.Palette.onAction : NotchTheme.Palette.textTertiary)
            .padding(.horizontal, isLarge ? NotchTheme.Spacing.l : NotchTheme.Spacing.buttonSide)
            .frame(minHeight: NotchTheme.Size.minHit)
            .modifier(ControlCapsule(isOn: isEnabled, onFill: NotchTheme.Palette.action, surface: surface))
            .scaleEffect(hold.isHolding ? NotchMotion.pressScale : 1)
            .overlay {
                CapsuleOutline()
                    .trim(from: 0, to: ringOverride ?? ring)
                    .stroke(
                        NotchTheme.Palette.action,
                        style: StrokeStyle(lineWidth: NotchTheme.Size.holdRingLine, lineCap: .round)
                    )
                    .padding(-gap)
                    .opacity((ringOverride ?? ring) > 0 ? 1 : 0)
            }
            .padding(gap)
            .contentShape(Capsule())
            .background { GeometryReader { proxy in Color.clear.onAppear { size = proxy.size } } }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !hold.isHolding, ring == 0 { begin() }
                        let reach = NotchTheme.Spacing.s
                        let inside = CGRect(origin: .zero, size: size).insetBy(dx: -reach, dy: -reach).contains(value.location)
                        if !inside { finish(hold.pointerExited()) }
                    }
                    .onEnded { _ in finish(hold.release(now: now)) }
            )
            .animation(NotchMotion.press, value: hold.isHolding)
            .help("Удерживайте, чтобы очистить")
            .accessibilityElement()
            .accessibilityLabel("Очистить")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { coordinator.requestCleanAll() }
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
                await coordinator.cleanCheckedFromGesture()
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
