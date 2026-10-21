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
        // Collapsed: nothing is drawn over the physical cutout; only the virtual pill (no cutout) shows.
        let collapsedVisible = state.kind == .virtual && state.isAttached && state.showsCollapsedNotch
        let shapeOpacity: Double = collapsedVisible || p > 0.001 ? 1 : 0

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

extension DiskUsageLevel {
    /// Bar colour: green under 80 %, yellow to 90 %, red above.
    var color: Color {
        switch self {
        case .normal: .green
        case .warning: .yellow
        case .critical: .red
        }
    }
}

/// Compact panel: one cleaning area (card, or exactly one of the stages that replace it), the "Что удалится"
/// list that folds away while a clean runs, and the free-space row pinned at the bottom.
struct NotchPanelContent: View {
    let state: NotchState
    let model: CleaningViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stage: CleaningStageModel.Stage { state.stageOverride ?? model.cleaningStage.stage }
    private var layoutAnimation: Animation { NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion) }

    /// The toggle and the list exist only on the card; they fold away for confirmation, progress and undo,
    /// and come back after (the user's open/closed choice is remembered in `state.isDetailsExpanded`).
    private var detailsAllowed: Bool {
        model.state == .ready && !model.selectedCategories.isEmpty && stage.showsCard && !model.isConfirming
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main
            if model.state == .ready, !model.selectedCategories.isEmpty {
                detailsGroup.padding(.top, detailsAllowed ? 10 : 0)
            }
            diskBar.padding(.top, 10)
        }
        .animation(layoutAnimation, value: stage)
        .animation(layoutAnimation, value: detailsAllowed)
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
                ZStack(alignment: .top) {
                    if stage.showsCard {
                        swipeable(card)
                            .transition(cardTransition)
                    } else if let gestures = state.gestures {
                        CleaningStatusArea(
                            model: model, haptics: gestures.haptics, tuning: gestures.tuning, undoSwipe: gestures.undo,
                            cardHeight: state.cardHeight, stageOverride: state.stageOverride,
                            progressOverride: state.progressOverride, remainingOverride: state.remainingOverride,
                            freedBytesOverride: state.freedBytesOverride, reduceMotionOverride: state.reduceMotionOverride
                        )
                    }
                }
                .animation(layoutAnimation, value: stage.showsCard)
                if stage.showsCard {
                    if state.gestures?.isHintVisible == true {
                        SwipeHint()
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(x: 8)))
                    }
                    if let line = statusLine {
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(model.isAppRunning ? Color.orange : Color.secondary)
                            .transition(.opacity)
                    }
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

    /// After an undo the card slides back in from the left with a small spring; otherwise the usual stage fade.
    private var cardTransition: AnyTransition {
        guard model.restoredNotice != nil, !reduceMotion else { return .cleaningStage(reduceMotion: reduceMotion) }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: -28))
                .animation(.smooth(duration: 0.38, extraBounce: 0.18).delay(NotchMotion.stageInDelay)),
            removal: .opacity.animation(NotchMotion.stageOut)
        )
    }

    /// "432 МБ / можно освободить" with the clean button: the swipe-to-clean card.
    private var card: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.selectedSizeText)
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                // One text slot: "можно освободить" turns into "Вернул N МБ" for a moment after an undo.
                Text(model.restoredNotice?.text ?? "можно освободить")
                    .font(.caption)
                    .foregroundStyle(model.restoredNotice == nil ? Color.secondary : Color.green)
                    .contentTransition(.opacity)
                    .animation(NotchMotion.choose(NotchMotion.restoredCaption, reduceMotion: reduceMotion), value: model.restoredNotice)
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
        let measured = card.background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { state.cardHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, height in state.cardHeight = height }
            }
        )
        if let gestures = state.gestures {
            SwipeToClean(cleaner: gestures.card, identifier: "swipe.card") { measured }
                .padding(.horizontal, -Self.cardInset)
        } else {
            measured.padding(.horizontal, -Self.cardInset)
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

    // MARK: Details

    private var detailsGroup: some View {
        let shown = state.isDetailsExpanded && detailsAllowed
        return VStack(alignment: .leading, spacing: 0) {
            if detailsAllowed { detailsToggle.transition(.opacity) }
            details(shown: shown)
                .padding(.top, shown ? 6 : 0)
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

    /// Always in the layout with an animated height, so folding it never leaves rows floating over the
    /// free-space row below.
    private func details(shown: Bool) -> some View {
        let rows = model.selectedCategories
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, category in
                    detailRow(category)
                        .help(category.url.path)
                        .modifier(CascadeIn(index: index, active: shown, reduceMotion: reduceMotion))
                }
            }
        }
        .frame(height: shown ? min(CGFloat(rows.count) * 23, 180) : 0)
        .clipped()
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .animation(NotchMotion.choose(NotchMotion.details, reduceMotion: reduceMotion), value: shown)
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

    // MARK: Free space (pinned at the bottom)

    private var diskBar: some View {
        let fraction = DiskUsageLevel.clampedFraction(model.diskSpace?.usedFraction ?? 0)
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
                    .tint(DiskUsageLevel(usedFraction: fraction).color)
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

/// Row appears with a small per-index delay (capped) when the list opens, so it reads as a cascade, and
/// leaves at once when the list folds away.
private struct CascadeIn: ViewModifier {
    let index: Int
    let active: Bool
    let reduceMotion: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : NotchMotion.rowInOffset)
            .onChange(of: active, initial: true) { _, isActive in
                if isActive {
                    let delay = Double(min(index, NotchMotion.maxStaggeredRows)) * NotchMotion.rowStagger
                    withAnimation(NotchMotion.choose(NotchMotion.rowIn, reduceMotion: reduceMotion).delay(delay)) { shown = true }
                } else {
                    withAnimation(NotchMotion.contentOut) { shown = false }
                }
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
