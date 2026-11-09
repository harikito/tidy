import SwiftUI
import AppCore

/// Root view of the notch window. The window never animates; this view morphs one black shape from the
/// cutout size into the panel size and fades the content in slightly after it.
struct NotchRootView: View {
    let state: NotchState
    let model: CleaningViewModel
    /// Set in the app (editor strip and "Очистить всё безопасное"); `nil` in debug snapshots.
    var coordinator: CleaningCoordinator?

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
            // While closed, an invisible copy keeps `contentHeight` measured, so the very first open grows
            // straight to the real height instead of to the 110 pt guess and then again (the first-hover jerk).
            // Layout only: never drawn, never hit, and no animation (the swipe hint's loop) runs inside it.
            if !state.isExpanded, state.renderProgress == nil {
                content
                    .hidden()
                    .allowsHitTesting(false)
                    .transaction { $0.disablesAnimations = true; $0.animation = nil }
            }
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
        NotchPanelContent(state: state, model: model, coordinator: coordinator)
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
            removal: .opacity.combined(with: .scale(scale: NotchMotion.contentInScale, anchor: .top))
                .animation(NotchMotion.contentOut)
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
    var coordinator: CleaningCoordinator?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHoveringCard = false

    private var stage: CleaningStageModel.Stage { state.stageOverride ?? model.cleaningStage.stage }
    private var layoutAnimation: Animation { NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion) }

    /// The toggle and the list exist only on the card; they fold away for confirmation, progress and undo,
    /// and come back after (the user's open/closed choice is remembered in `state.isDetailsExpanded`).
    private var detailsAllowed: Bool {
        model.state == .ready && !model.cleanableCategories.isEmpty && stage.showsCard && !model.isConfirming
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 10)
            main
            if model.state == .ready, !model.cleanableCategories.isEmpty {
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

    /// Editor chips; nothing when there is only one editor to choose from.
    @ViewBuilder
    private var header: some View {
        if let coordinator, coordinator.hasChoice {
            NotchEditorsBlock(coordinator: coordinator)
        }
    }

    @ViewBuilder
    private var main: some View {
        switch model.state {
        case .ready:
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .top) {
                    if stage.showsCard {
                        swipeable(card)
                            .onHover { isHoveringCard = $0 }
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
                    if let gestures = state.gestures, model.canCleanByGesture {
                        SwipeHint(isEmphasized: gestures.isHintVisible || isHoveringCard)
                            .transition(.opacity)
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
            CompactStatus(systemImage: "checkmark.circle", title: "Кеш пуст")
        case .notFound:
            CompactStatus(systemImage: "questionmark.folder", title: "\(model.provider.displayName) не найден", detail: "Откройте его хотя бы раз")
        case .noAccess:
            CompactStatus(systemImage: "lock.fill", title: "Нет доступа к папке", detail: "Подробности — в строке меню")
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

    /// "432 МБ / можно освободить": the swipe-to-clean card. There is no button; a swipe cleans the checked rows.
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
        if let message = model.message { return message }
        return model.selectedCategories.isEmpty ? "Отметьте, что очистить" : nil
    }

    // MARK: Details

    /// Up to two rows are shown as a plain list; the fold-away toggle and the scrolling list start at three.
    private static let accordionThreshold = 2

    @ViewBuilder
    private var detailsGroup: some View {
        let rows = model.cleanableCategories
        if rows.count <= Self.accordionThreshold {
            if detailsAllowed {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { category in
                        detailRow(category).help(category.url.path)
                    }
                }
                .transition(.opacity)
            }
        } else {
            let shown = state.isDetailsExpanded && detailsAllowed
            VStack(alignment: .leading, spacing: 0) {
                if detailsAllowed { detailsToggle.transition(.opacity) }
                details(shown: shown)
                    .padding(.top, shown ? 6 : 0)
            }
        }
    }

    private var selectAllButton: some View {
        Button(model.areAllCleanableSelected ? "Снять всё" : "Выбрать всё") {
            state.gestures?.dismissHint()
            model.toggleSelectAll()
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(Color.accentColor)
        .disabled(model.isBusy)
    }

    private var detailsToggle: some View {
        HStack {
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
            Spacer()
            if state.isDetailsExpanded {
                selectAllButton
                .transition(.opacity)
            }
        }
    }

    /// Always in the layout with an animated height, so folding it never leaves rows floating over the
    /// free-space row below.
    private func details(shown: Bool) -> some View {
        let rows = model.cleanableCategories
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

    /// A checkbox row: checked rows are what the next swipe on the card cleans, and they make up the total.
    private func detailRow(_ category: CacheCategory) -> some View {
        let isOn = model.isSelected(category)
        return Button {
            state.gestures?.dismissHint()
            model.toggle(category)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                Text(category.name)
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                Spacer()
                Text(SizeFormatter.string(fromBytes: category.allocatedBytes))
                    .monospacedDigit()
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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

/// Compact editor switcher: one row of short chips with what each can free. Follows the same coordinator as
/// the menu bar, so the chosen editor is the same in both. Cleaning itself is the swipe on the card.
private struct NotchEditorsBlock: View {
    let coordinator: CleaningCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let chipSpacing: CGFloat = 4

    private var isLocked: Bool { coordinator.activeModel.isBusy || coordinator.isCleaningAll }

    /// "Adobe Media Cache" → "Adobe", "After Effects 26.0" → "AE 26.0"; other names are kept.
    static func shortTitle(_ title: String) -> String {
        if title.hasPrefix("Adobe") { return "Adobe" }
        if title.hasPrefix("After Effects") { return "AE" + title.dropFirst("After Effects".count) }
        return title
    }

    var body: some View {
        HStack(spacing: Self.chipSpacing) {
            ForEach(coordinator.editorRows) { row in
                Button {
                    coordinator.select(providerID: row.id)
                } label: {
                    HStack(spacing: 3) {
                        Text(Self.shortTitle(row.title))
                        ChipIndicator(row: row)
                    }
                    .font(.caption)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(row.isActive ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.08), in: Capsule())
                    .opacity(row.cleanableBytes == 0 ? 0.5 : 1)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isLocked && !row.isActive)
                .help(row.detail)
                .accessibilityLabel("\(row.title), \(row.detail)")
                .accessibilityAddTraits(row.isActive ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        // On the row, not per chip: a chip that widens and the chips it pushes move on the same spring.
        .animation(NotchMotion.choose(NotchMotion.chip, reduceMotion: reduceMotion), value: coordinator.editorRows)
    }
}

/// The trailing part of an editor chip: the size when there is one, otherwise a small symbol instead of a
/// status phrase. The full wording ("Проверяем…", "Нет доступа") stays in the tooltip and VoiceOver label.
/// Symbol ↔ size cross-fades with a slight scale; one size to the next rolls its digits. Animated by the
/// chip's spring (`NotchMotion.chip`), a plain fade with Reduce Motion.
private struct ChipIndicator: View {
    let row: CleaningCoordinator.EditorRow

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
                    .id(symbol)
                    .transition(symbolTransition)
            } else {
                Text(row.detail)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .transition(symbolTransition)
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private var symbolTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: NotchMotion.chipSymbolScale))
    }

    private var symbol: String? {
        switch row.status {
        case .ready: nil
        case .checking: "ellipsis"
        case .empty: "checkmark"
        case .notFound: "minus"
        case .noAccess: "lock.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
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
    /// Only where it tells the user what to do; a plain state ("Кеш пуст") is the title alone.
    var detail: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
