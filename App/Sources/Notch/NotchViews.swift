import SwiftUI
import AppCore

/// Root view of the notch window. The window never animates; this view morphs one black shape from the
/// cutout size into the panel size and fades the content in slightly after it.
struct NotchRootView: View {
    let state: NotchState
    let model: CleaningViewModel
    /// Set in the app (the editor rows); `nil` in debug snapshots.
    var coordinator: CleaningCoordinator?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Bottom radius of the cutout / pill itself.
    private var collapsedBottomRadius: CGFloat {
        let half = state.notchSize.height / 2
        return state.kind == .virtual ? half : min(NotchTheme.Radius.cutout, half)
    }

    private var progress: CGFloat { CGFloat(state.renderProgress ?? (state.isExpanded ? 1 : 0)) }

    var body: some View {
        let p = progress
        let size = NotchTheme.Size.self
        let ear = state.isAttached ? lerp(size.earCollapsed, size.earExpanded, p) : 0
        let collapsedWidth = state.notchSize.width + 2 * size.earCollapsed
        let collapsedHeight = state.isAttached ? state.notchSize.height : 0
        let width = lerp(collapsedWidth, state.panelWidth, p)
        let height = lerp(collapsedHeight, state.expandedHeight, p)
        let bottomRadius = lerp(collapsedBottomRadius, NotchTheme.Radius.panel, p)
        // Collapsed: nothing is drawn over the physical cutout; only the virtual pill (no cutout) shows.
        let collapsedVisible = state.kind == .virtual && state.isAttached && state.showsCollapsedNotch
        let shapeOpacity: Double = collapsedVisible || p > 0.001 ? 1 : 0

        ZStack(alignment: .top) {
            // While closed, an invisible copy keeps `contentHeight` measured, so the very first open grows
            // straight to the real height instead of to a guess and then again (the first-hover jerk).
            // Layout only: never drawn, never hit, and no animation (the swipe hint's loop) runs inside it.
            if !state.isExpanded, state.renderProgress == nil {
                content
                    .hidden()
                    .allowsHitTesting(false)
                    .transaction { $0.disablesAnimations = true; $0.animation = nil }
            }
            // Content lives inside the shape and is clipped by it, so it never spills out mid-animation.
            NotchTheme.Palette.island
                .frame(width: width, height: height)
                .overlay(alignment: .top) {
                    if let rendered = state.renderProgress {
                        let opacity = contentOpacity(at: rendered)
                        content.opacity(opacity)
                            .scaleEffect(lerp(NotchMotion.contentInScale, 1, opacity), anchor: .top)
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
            .padding(.horizontal, NotchTheme.Spacing.panelSide + (state.isAttached ? NotchTheme.Size.earExpanded : 0))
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

    /// Debug frames: same timing as `contentTransition` (a short delay, then fade in).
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
            : RoundedRectangle(cornerRadius: NotchTheme.Radius.panel, style: .continuous).path(in: rect)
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

/// The panel, top to bottom: one cleaning area (the card with the big amount and "Очистить", or exactly one
/// of the stages that replace it), the editors, the "Что удалится" list that folds away while a clean runs,
/// and the free-space row pinned at the bottom.
struct NotchPanelContent: View {
    let state: NotchState
    let model: CleaningViewModel
    var coordinator: CleaningCoordinator?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHoveringCard = false

    private var stage: CleaningStageModel.Stage { state.stageOverride ?? model.cleaningStage.stage }
    private var screen: CleaningViewModel.ScreenState { state.screenOverride ?? model.state }
    private var layoutAnimation: Animation { NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion) }
    private var hasDetails: Bool { screen == .ready && !model.cleanableCategories.isEmpty }

    /// The toggle and the list exist only on the card; they fold away for confirmation, progress and undo,
    /// and come back after (the user's open/closed choice is remembered in `state.isDetailsExpanded`).
    private var detailsAllowed: Bool { hasDetails && stage.showsCard && !model.isConfirming }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main
            if let coordinator, coordinator.hasChoice {
                // The selected row's background reaches past the text column, so the icons line up with the amount.
                EditorRows(coordinator: coordinator)
                    .padding(.horizontal, -NotchTheme.Spacing.cardInset)
                    .padding(.top, NotchTheme.Spacing.m)
            }
            if hasDetails {
                detailsGroup.padding(.top, detailsAllowed ? NotchTheme.Spacing.s : 0)
            }
            footer.padding(.top, NotchTheme.Spacing.m)
        }
        .animation(layoutAnimation, value: stage)
        .animation(layoutAnimation, value: detailsAllowed)
        .animation(layoutAnimation, value: screen)
        .background(
            GeometryReader { proxy in Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height) }
        )
        .onPreferenceChange(ContentHeightKey.self) { height in MainActor.assumeIsolated { state.contentHeight = height } }
    }

    // MARK: Main area: one state at a time

    @ViewBuilder
    private var main: some View {
        switch screen {
        case .ready:
            readyArea.transition(.opacity)
        case .loading:
            MeasuringPlaceholder().transition(.opacity)
        case .empty:
            StatusBlock(systemImage: "checkmark", title: "Кеш пуст").transition(.opacity)
        case .notFound:
            StatusBlock(
                systemImage: "questionmark.folder", title: "\(model.provider.displayName) не найден",
                detail: "Откройте его хотя бы раз", tone: .muted
            )
            .transition(.opacity)
        case .noAccess:
            StatusBlock(
                systemImage: "lock.fill", title: "Нет доступа к папке", detail: "Подробности — в строке меню",
                tone: .warning
            )
            .transition(.opacity)
        case .failed(let detail):
            StatusBlock(
                systemImage: "exclamationmark.triangle.fill", title: "Не удалось прочитать кеш", detail: detail,
                tone: .danger
            )
            .transition(.opacity)
        }
    }

    private var readyArea: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.xs) {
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
                    .padding(.horizontal, -NotchTheme.Spacing.cardInset)
                }
            }
            .animation(layoutAnimation, value: stage.showsCard)
            // One line under the card, never two: what blocks the clean, or else how to swipe.
            if stage.showsCard, !model.isConfirming {
                if let line = statusLine {
                    Text(line)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(model.isAppRunning ? NotchTheme.Palette.warning : NotchTheme.Palette.textSecondary)
                        .lineLimit(2)
                        .transition(.opacity)
                } else if let gestures = state.gestures, model.canCleanByGesture {
                    SwipeHint(isEmphasized: gestures.isHintVisible || isHoveringCard)
                        .transition(.opacity)
                }
            }
        }
    }

    /// After an undo the card slides back in from the left with a small spring; otherwise the usual stage fade.
    private var cardTransition: AnyTransition {
        guard model.restoredNotice != nil, !reduceMotion else { return .cleaningStage(reduceMotion: reduceMotion) }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: NotchMotion.restoredCardOffset))
                .animation(NotchMotion.restoredCardIn.delay(NotchMotion.stageInDelay)),
            removal: .opacity.animation(NotchMotion.stageOut)
        )
    }

    /// "432 МБ / можно освободить" on the left, the one action on the right. A swipe left on the card cleans
    /// the checked rows too. With the two-click setting the same card asks "Удалить 432 МБ?".
    private var card: some View {
        HStack(spacing: NotchTheme.Spacing.s) {
            if model.isConfirming {
                Text(model.confirmShortText)
                    .font(NotchTheme.Typography.title)
                    .foregroundStyle(NotchTheme.Palette.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Button("Отмена") { model.cancelClean() }
                    .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                Button("Удалить") { Task { await model.confirmClean() } }
                    .buttonStyle(CapsuleButtonStyle(kind: .danger))
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HeroAmount(text: model.selectedSizeText)
                    // One text slot: "можно освободить" turns into "Вернул N МБ" for a moment after an undo.
                    Text(model.restoredNotice?.text ?? "можно освободить")
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(
                            model.restoredNotice == nil ? NotchTheme.Palette.textSecondary : NotchTheme.Palette.success
                        )
                        .contentTransition(.opacity)
                        .animation(NotchMotion.choose(NotchMotion.restoredCaption, reduceMotion: reduceMotion), value: model.restoredNotice)
                }
                Spacer(minLength: NotchTheme.Spacing.s)
                cleanAction
            }
        }
        .frame(minHeight: NotchTheme.Size.card)
        // Inset inside the card so its rounded corners never clip the text; undone outside in `swipeable`.
        .padding(.horizontal, NotchTheme.Spacing.cardInset)
    }

    /// "Очистить": press and hold; two clicks with the setting, Reduce Motion or VoiceOver.
    @ViewBuilder
    private var cleanAction: some View {
        let mode = ConfirmMode.current(twoClicksSetting: state.confirmWithTwoClicks, reduceMotion: reduceMotion)
        if let gestures = state.gestures, mode == .hold {
            HoldToCleanButton(
                model: model, haptics: gestures.haptics, tuning: gestures.tuning,
                onHoldingChange: { gestures.isHolding = $0 }, ringOverride: state.holdRingOverride
            )
        } else {
            Button("Очистить") {
                state.gestures?.dismissHint()
                model.requestClean()
            }
            .buttonStyle(CapsuleButtonStyle(kind: .primary))
            .disabled(!model.canClean)
        }
    }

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
                .padding(.horizontal, -NotchTheme.Spacing.cardInset)
        } else {
            measured.padding(.horizontal, -NotchTheme.Spacing.cardInset)
        }
    }

    /// Running app, transient messages, nothing checked.
    private var statusLine: String? {
        if model.isAppRunning { return model.appRunningText }
        if let message = model.message { return message }
        return model.selectedCategories.isEmpty ? "Отметьте, что очистить" : nil
    }

    // MARK: Details

    @ViewBuilder
    private var detailsGroup: some View {
        let rows = model.cleanableCategories
        if rows.count <= NotchTheme.Size.detailsAccordionThreshold {
            if detailsAllowed {
                VStack(alignment: .leading, spacing: 0) {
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
            }
        }
    }

    private var selectAllButton: some View {
        Button(model.areAllCleanableSelected ? "Снять всё" : "Выбрать всё") {
            state.gestures?.dismissHint()
            model.toggleSelectAll()
        }
        .buttonStyle(.plain)
        .font(NotchTheme.Typography.captionStrong)
        .foregroundStyle(NotchTheme.Palette.textPrimary)
        .frame(minHeight: NotchTheme.Size.minHit)
        .contentShape(Rectangle())
        .disabled(model.isBusy)
    }

    private var detailsToggle: some View {
        HStack {
            Button {
                state.gestures?.dismissHint()
                withAnimation(NotchMotion.choose(NotchMotion.details, reduceMotion: reduceMotion)) { state.isDetailsExpanded.toggle() }
            } label: {
                HStack(spacing: NotchTheme.Spacing.xs) {
                    Text("Что удалится")
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(state.isDetailsExpanded ? 180 : 0))
                }
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(NotchTheme.Palette.textSecondary)
                .frame(minHeight: NotchTheme.Size.minHit)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(state.isDetailsExpanded ? "развёрнуто" : "свёрнуто")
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
        let visible = min(rows.count, NotchTheme.Size.maxDetailRows)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, category in
                    detailRow(category)
                        .help(category.url.path)
                        .modifier(CascadeIn(index: index, active: shown, reduceMotion: reduceMotion))
                }
            }
        }
        .frame(height: shown ? CGFloat(visible) * NotchTheme.Size.detailRow : 0)
        .clipped()
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .animation(NotchMotion.choose(NotchMotion.details, reduceMotion: reduceMotion), value: shown)
    }

    /// A checkbox row: checked rows are what the next clean takes, and they make up the amount.
    private func detailRow(_ category: CacheCategory) -> some View {
        let isOn = model.isSelected(category)
        let palette = NotchTheme.Palette.self
        return Button {
            state.gestures?.dismissHint()
            model.toggle(category)
        } label: {
            HStack(spacing: NotchTheme.Spacing.s) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(NotchTheme.Typography.icon)
                    .foregroundStyle(isOn ? palette.textPrimary : palette.textTertiary)
                    .frame(width: NotchTheme.Size.appIcon)
                Text(category.name)
                    .font(NotchTheme.Typography.body)
                    .foregroundStyle(isOn ? palette.textPrimary : palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: NotchTheme.Spacing.s)
                Text(SizeFormatter.string(fromBytes: category.allocatedBytes))
                    .font(NotchTheme.Typography.bodyDigits)
                    .foregroundStyle(isOn ? palette.textSecondary : palette.textTertiary)
                    .fixedSize()
            }
            .frame(height: NotchTheme.Size.detailRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Free space (pinned at the bottom)

    private var footer: some View {
        let fraction = DiskUsageLevel.clampedFraction(model.diskSpace?.usedFraction ?? 0)
        return VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            if let commit = model.commitFraction {
                // Final delete after the undo window, only while the panel is open.
                HStack(spacing: NotchTheme.Spacing.s) {
                    ProgressBar(fraction: commit, tint: NotchTheme.Palette.meter, height: NotchTheme.Size.commitBar)
                    Text("Удаляем окончательно")
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                        .fixedSize()
                }
                .transition(.opacity)
            }
            HStack(spacing: NotchTheme.Spacing.s) {
                if AppEnvironment.isSandbox { SandboxTag() }
                ProgressBar(
                    fraction: fraction, tint: DiskUsageLevel(usedFraction: fraction).color,
                    height: NotchTheme.Size.meterBar
                )
                .accessibilityHidden(true)
                FreedBadge(notice: state.freedNoticeOverride ?? model.freedNotice)
                Text(model.diskSpace?.shortText ?? "")
                    .font(NotchTheme.Typography.captionDigits)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : NotchMotion.counter, value: model.diskSpace?.availableBytes)
                    .fixedSize()
            }
        }
        .animation(NotchMotion.contentOut, value: model.commitFraction == nil)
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

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
