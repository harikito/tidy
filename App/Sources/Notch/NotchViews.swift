import SwiftUI
import AppCore

/// Root view of the notch window. The window never animates; this view morphs one black shape from the
/// cutout size into the panel size and fades the content in slightly after it.
struct NotchRootView: View {
    let state: NotchState
    let model: CleaningViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let expandedBottomRadius: CGFloat = 24
    static let collapsedEar: CGFloat = 6
    static let expandedEar: CGFloat = 10

    /// Bottom radius of the cutout / pill itself.
    private var collapsedBottomRadius: CGFloat {
        state.kind == .virtual ? state.notchSize.height / 2 : min(10, state.notchSize.height / 2)
    }

    private var progress: CGFloat { CGFloat(state.renderProgress ?? (state.isExpanded ? 1 : 0)) }

    var body: some View {
        let p = progress
        let ear = state.isAttached ? lerp(Self.collapsedEar, Self.expandedEar, p) : 0
        let collapsedWidth = state.notchSize.width + 2 * Self.collapsedEar
        let collapsedHeight = state.isAttached ? state.notchSize.height : 0
        let width = lerp(collapsedWidth, state.panelWidth, p)
        let height = lerp(collapsedHeight, state.expandedHeight, p)
        let bottomRadius = lerp(collapsedBottomRadius, Self.expandedBottomRadius, p)
        let shapeOpacity: Double = state.isAttached && state.showsCollapsedNotch ? 1 : (p > 0.001 ? 1 : 0)

        ZStack(alignment: .top) {
            // Content lives inside the shape and is clipped by it, so it never spills out mid-animation.
            Color.black
                .frame(width: width, height: height)
                .overlay(alignment: .top) {
                    if let rendered = state.renderProgress {
                        content.opacity(contentOpacity(at: rendered))
                            .scaleEffect(0.96 + 0.04 * contentOpacity(at: rendered), anchor: .top)
                    } else if state.isExpanded {
                        content.transition(contentTransition)
                    }
                }
                .clipShape(PanelShape(attached: state.isAttached, ear: ear, bottomRadius: bottomRadius))
                .offset(x: lerp(state.notchOffsetX, 0, p))
                .scaleEffect(state.nudgeScale, anchor: .top)
                .opacity(shapeOpacity)
                .animation(NotchMotion.choose(NotchMotion.details, reduceMotion: reduceMotion), value: state.contentHeight)

            if state.isAttached {
                let used = state.ringFractionOverride ?? model.diskSpace?.usedFraction ?? 0
                let ringVisible = DiskRingVisibility.isVisible(
                    mode: state.diskRingMode, pointerNearNotch: state.isPointerNearNotch,
                    panelExpanded: state.isExpanded, usedFraction: used
                )
                DiskRingView(
                    usedFraction: used,
                    notchSize: state.notchSize,
                    radius: collapsedBottomRadius,
                    pulses: DiskRingVisibility.shouldPulse(
                        mode: state.diskRingMode, pointerNearNotch: state.isPointerNearNotch,
                        panelExpanded: state.isExpanded, usedFraction: used, reduceMotion: reduceMotion
                    )
                )
                .offset(x: state.notchOffsetX)
                .opacity(state.showsCollapsedNotch && ringVisible ? Double(1 - min(1, p * 3)) : 0)
                .animation(NotchMotion.ringFade, value: ringVisible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        NotchPanelContent(state: state, model: model)
            .compositingGroup()
            .padding(.top, state.contentTopPadding)
            .padding(.horizontal, 18 + (state.isAttached ? Self.expandedEar : 0))
            .frame(width: state.panelWidth, alignment: .top)
    }

    /// Content appears a little after the shape and leaves before it.
    private var contentTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: NotchMotion.contentInScale, anchor: .top))
                .animation(NotchMotion.contentIn.delay(NotchMotion.contentInDelay)),
            removal: .opacity.animation(NotchMotion.contentOut)
        )
    }

    /// Debug frames: same timing as `contentTransition` (0.08 s delay, then fade in).
    private func contentOpacity(at progress: Double) -> Double {
        state.renderContentOpacity ?? (progress >= 1 ? 1 : 0)
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
}

/// Attached: the drop with ears. Detached (menu bar hidden): a plain continuous rounded rectangle.
struct PanelShape: Shape {
    var attached: Bool
    var ear: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, bottomRadius) }
        set { ear = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        attached
            ? NotchBlobShape(ear: ear, bottomRadius: bottomRadius).path(in: rect)
            : RoundedRectangle(cornerRadius: NotchRootView.expandedBottomRadius, style: .continuous).path(in: rect)
    }
}

/// One black drop hanging from the screen edge: concave "ears" at the top, continuous-looking rounded bottom.
struct NotchBlobShape: Shape {
    var ear: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, bottomRadius) }
        set { ear = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let e = max(0, min(ear, w / 4, h / 2))
        let r = max(0, min(bottomRadius, (w - 2 * e) / 2, h - e))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + e, y: rect.minY + e), control: CGPoint(x: rect.minX + e, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + e, y: rect.maxY - r))
        path.addArc(tangent1End: CGPoint(x: rect.minX + e, y: rect.maxY), tangent2End: CGPoint(x: rect.minX + e + r, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX - e - r, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX - e, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - e, y: rect.maxY - r), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX - e, y: rect.minY + e))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - e, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Disk usage drawn along the real outline of the cutout: down the left side, around the bottom, up the right.
struct DiskRingView: View {
    let usedFraction: Double
    let notchSize: CGSize
    let radius: CGFloat
    var pulses = false

    @State private var dimmed = false

    static let gap: CGFloat = 2.5
    static let lineWidth: CGFloat = 2

    var body: some View {
        let fraction = DiskRingLevel.clampedFraction(usedFraction)
        let contour = NotchContour(
            width: notchSize.width + Self.gap * 2, height: notchSize.height + Self.gap, bottomRadius: radius + Self.gap
        )
        let path = Path(contour.path())
        let style = StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
        ZStack {
            path.stroke(Color(white: 0.22), style: style)
            path.trim(from: 0, to: fraction)
                .stroke(Self.color(for: DiskRingLevel(usedFraction: fraction)), style: style)
        }
        .frame(width: contour.width, height: contour.height + Self.lineWidth)
        .opacity(pulses && dimmed ? NotchMotion.ringPulseOpacity : 1)
        .onAppear { if pulses { startPulse() } }
        .onChange(of: pulses) { _, pulsing in
            if pulsing { startPulse() } else { withAnimation(NotchMotion.ringFade) { dimmed = false } }
        }
        .allowsHitTesting(false)
    }

    private func startPulse() {
        withAnimation(NotchMotion.ringPulse) { dimmed = true }
    }

    static func color(for level: DiskRingLevel) -> Color {
        switch level {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}

/// Compact panel: big "can free" number with the clean button, an optional list, a thin disk bar.
struct NotchPanelContent: View {
    let state: NotchState
    let model: CleaningViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let banner = model.undoBanner {
                UndoBannerView(banner: banner) { Task { await model.undo() } }
            }
            main
            if model.state == .ready, !model.selectedCategories.isEmpty, progress == nil {
                detailsToggle
                if state.isDetailsExpanded { details }
            }
            diskBar
        }
        .animation(NotchMotion.choose(NotchMotion.progressMorph, reduceMotion: reduceMotion), value: progress == nil)
        .background(
            GeometryReader { proxy in Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height) }
        )
        .onPreferenceChange(ContentHeightKey.self) { height in MainActor.assumeIsolated { state.contentHeight = height } }
    }

    @ViewBuilder
    private var main: some View {
        switch model.state {
        case .ready:
            VStack(alignment: .leading, spacing: 6) {
                if let progress {
                    // The clean button has turned into the indicator.
                    CleaningProgressView(progress: progress, barHeight: 10)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
                } else {
                    swipeable(card)
                        .transition(.opacity)
                    if state.gestures?.isHintVisible == true {
                        SwipeHint()
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(x: 8)))
                    }
                }
                if let line = statusLine {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(model.isAppRunning ? Color.orange : Color.secondary)
                }
            }
        case .loading:
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 4).frame(width: 120, height: 26)
                    RoundedRectangle(cornerRadius: 3).frame(width: 90, height: 10)
                }
                Spacer()
                Capsule().frame(width: 92, height: 30)
            }
            .foregroundStyle(.white.opacity(0.12))
        case .empty:
            CompactStatus(systemImage: "checkmark.circle", title: "Кеш пуст", detail: "Очищать нечего")
        case .notFound:
            CompactStatus(systemImage: "questionmark.folder", title: "\(model.provider.displayName) не найден", detail: "Откройте его хотя бы раз")
        case .noAccess:
            CompactStatus(systemImage: "lock.fill", title: "Нет доступа к папке", detail: "Подробности в меню в строке меню")
        case .failed(let detail):
            CompactStatus(systemImage: "exclamationmark.triangle", title: "Не удалось прочитать кеш", detail: detail)
        }
    }

    private var progress: CleaningProgress? { state.progressOverride ?? model.cleaningProgress }

    /// "432 МБ / можно освободить" with the clean button: the swipe-to-clean card.
    private var card: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.selectedSizeText)
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                Text("можно освободить").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            actions
        }
        // Inset inside the card so its rounded corners never clip the text; undone outside in `swipeable`.
        .padding(.horizontal, Self.cardInset)
        .padding(.vertical, 4)
    }

    private static let cardInset: CGFloat = 8

    @ViewBuilder
    private func swipeable(_ card: some View) -> some View {
        if let gestures = state.gestures {
            SwipeToClean(cleaner: gestures.card, identifier: "swipe.card") { card }
                .padding(.horizontal, -Self.cardInset)
        } else {
            card.padding(.horizontal, -Self.cardInset)
        }
    }

    /// Running app, transient messages; the "nothing selected" hint is left to the disabled button.
    private var statusLine: String? {
        if model.isAppRunning { return model.appRunningText }
        return model.message
    }

    @ViewBuilder
    private var actions: some View {
        if model.isConfirming {
            VStack(alignment: .trailing, spacing: 4) {
                Button(model.confirmShortText, role: .destructive) { Task { await model.confirmClean() } }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                Button("Отмена") { model.cancelClean() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let gestures = state.gestures,
                  ConfirmMode.current(twoClicksSetting: state.confirmWithTwoClicks, reduceMotion: reduceMotion) == .hold {
            HoldToCleanButton(
                model: model, haptics: gestures.haptics, tuning: gestures.tuning,
                onHoldingChange: { gestures.isHolding = $0 }, ringOverride: state.holdRingOverride
            )
        } else {
            Button("Очистить") { model.requestClean() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canClean)
        }
    }

    private var detailsToggle: some View {
        Button {
            state.gestures?.dismissHint()
            withAnimation(NotchMotion.choose(NotchMotion.details, reduceMotion: reduceMotion)) { state.isDetailsExpanded.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text("Что удалится")
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(state.isDetailsExpanded ? 180 : 0))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var details: some View {
        let rows = model.selectedCategories
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, category in
                    detailRow(category)
                        .help(category.url.path)
                        .modifier(CascadeIn(index: index, reduceMotion: reduceMotion))
                }
            }
        }
        .frame(height: min(CGFloat(rows.count) * 23, 180))
        .transition(.opacity)
    }

    /// Each row can be swiped on its own; it cleans only that category.
    @ViewBuilder
    private func detailRow(_ category: CacheCategory) -> some View {
        let row = HStack {
            Text(category.name)
            Spacer()
            Text(SizeFormatter.string(fromBytes: category.allocatedBytes)).monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        if let gestures = state.gestures {
            SwipeToClean(cleaner: gestures.row(for: category), cornerRadius: 6, compact: true, identifier: "swipe.row.\(category.name)") { row }
        } else {
            row
        }
    }

    private var diskBar: some View {
        let fraction = DiskRingLevel.clampedFraction(model.diskSpace?.usedFraction ?? 0)
        return VStack(alignment: .leading, spacing: 6) {
            if let commit = model.commitFraction {
                // Final delete after the undo window, only while the panel is open.
                HStack(spacing: 8) {
                    ProgressBar(fraction: commit, tint: .accentColor, height: 3)
                    Text("Удаляем окончательно").font(.caption2).foregroundStyle(.secondary).fixedSize()
                }
                .transition(.opacity)
            }
            HStack(spacing: 8) {
                if AppEnvironment.isSandbox { SandboxTag() }
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(DiskRingView.color(for: DiskRingLevel(usedFraction: fraction)))
                FreedBadge(notice: state.freedNoticeOverride ?? model.freedNotice)
                Text(model.diskSpace?.shortText ?? "")
                    .font(.caption2)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(NotchMotion.counter, value: model.diskSpace?.availableBytes)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .animation(NotchMotion.contentOut, value: model.commitFraction == nil)
    }
}

/// One-time "swipe left to clean" hint under the card.
private struct SwipeHint: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "hand.draw")
            Text("Смахни влево, чтобы очистить")
            Image(systemName: "arrow.left")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Row appears with a small per-index delay (capped), so a list reads as a cascade.
private struct CascadeIn: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : NotchMotion.rowInOffset)
            .onAppear {
                let delay = Double(min(index, NotchMotion.maxStaggeredRows)) * NotchMotion.rowStagger
                withAnimation(NotchMotion.choose(NotchMotion.rowIn, reduceMotion: reduceMotion).delay(delay)) { shown = true }
            }
    }
}

private struct CompactStatus: View {
    let systemImage: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
