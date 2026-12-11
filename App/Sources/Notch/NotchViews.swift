import SwiftUI
import AppCore

/// Root view of the notch window. The window never animates; this view morphs one black shape from the
/// cutout size into the panel size and fades the content in slightly after it.
struct NotchRootView: View {
    let state: NotchState
    /// The editor whose cleaning stages (progress, undo window) are shown: `coordinator.activeModel`.
    let model: CleaningViewModel
    let coordinator: CleaningCoordinator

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
                .animation(NotchMotion.choose(NotchMotion.contentHeight, reduceMotion: reduceMotion), value: state.contentHeight)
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

/// The panel, top to bottom: one cleaning area (the card with the checked amount and "Очистить", exactly
/// one of the stages that replace it while a clean runs, or a calm "Всё чисто"), the shown editors with
/// their checkboxes, and the free-space row pinned at the bottom. The same screen in every mode.
struct NotchPanelContent: View {
    let state: NotchState
    let model: CleaningViewModel
    let coordinator: CleaningCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHoveringCard = false

    private var stage: CleaningStageModel.Stage { state.stageOverride ?? model.cleaningStage.stage }
    private var content: CleaningCoordinator.PanelContent { state.contentOverride ?? coordinator.panelContent }
    private var layoutAnimation: Animation { NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            main
            if content == .editors {
                // One fixed-height row of chips, scrolling sideways: the panel's height does not grow per editor.
                EditorChips(coordinator: coordinator)
                    .padding(.top, NotchTheme.Spacing.s)
                    .transition(.opacity)
            }
            footer.padding(.top, NotchTheme.Spacing.s)
        }
        .animation(layoutAnimation, value: stage)
        .animation(layoutAnimation, value: content)
        .background(
            GeometryReader { proxy in Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height) }
        )
        .onPreferenceChange(ContentHeightKey.self) { height in MainActor.assumeIsolated { state.contentHeight = height } }
        .environment(\.notchSurface, .notch)
    }

    // MARK: Main area: one state at a time

    /// A running clean is always shown, even when its editor has just left the list (its cache is gone).
    @ViewBuilder
    private var main: some View {
        if !stage.showsCard {
            cleaningArea.transition(.opacity)
        } else {
            switch content {
            case .editors:
                cleaningArea.transition(.opacity)
            case .measuring:
                MeasuringPlaceholder().transition(.opacity)
            case .allClean:
                StatusBlock(
                    systemImage: "checkmark", title: PanelText.allCleanTitle, detail: PanelText.allCleanDetail, tone: .success
                )
                .transition(.opacity)
            }
        }
    }

    private var cleaningArea: some View {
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
            if stage.showsCard, !coordinator.isConfirmingClean {
                if let line = statusLine {
                    Text(line)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(isBlockedByRunningEditor ? NotchTheme.Palette.warning : NotchTheme.Palette.textSecondary)
                        .lineLimit(2)
                        .transition(.opacity)
                } else if let gestures = state.gestures, coordinator.canCleanByGesture, gestures.isHintVisible {
                    // Only during the first-use hint (`FirstUseHint`); afterwards the line takes no height.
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

    /// "432 МБ / можно освободить" (the checked editors) on the left, the one action on the right. A swipe
    /// left on the card cleans the same editors. With the two-click setting the card asks "Удалить 432 МБ?".
    private var card: some View {
        HStack(spacing: NotchTheme.Spacing.s) {
            if let bytes = coordinator.confirmingBytes {
                // The question above the buttons: side by side they do not fit the panel's width.
                VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
                    Text(PanelText.confirmShort(bytes: bytes))
                        .font(NotchTheme.Typography.title)
                        .foregroundStyle(NotchTheme.Palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    HStack(spacing: NotchTheme.Spacing.s) {
                        Spacer(minLength: 0)
                        Button("action.cancel") { coordinator.cancelCleanAll() }
                            .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                        Button("action.delete") { Task { await coordinator.confirmCleanAll() } }
                            .buttonStyle(CapsuleButtonStyle(kind: .danger))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HeroAmount(text: SizeFormatter.string(fromBytes: coordinator.checkedBytes))
                    // One text slot: "можно освободить" turns into "Возвращено N МБ" for a moment after an undo.
                    Text(model.restoredNotice?.text ?? String(localized: "panel.cleanable.caption"))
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
                coordinator: coordinator, haptics: gestures.haptics, tuning: gestures.tuning,
                onHoldingChange: { gestures.isHolding = $0 }, ringOverride: state.holdRingOverride
            )
            // The ring's margin reaches past the edge, so the capsule itself lines up with "Отменить" and the
            // free-space text on the right. The hit area keeps the margin.
            .padding(.trailing, -NotchTheme.Size.holdRingGap)
        } else {
            Button("action.clean") {
                state.gestures?.dismissHint()
                coordinator.requestCleanAll()
            }
            .buttonStyle(CapsuleButtonStyle(kind: .primary))
            .disabled(!coordinator.canClean)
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

    /// Nothing can be cleaned because a checked editor is open.
    private var isBlockedByRunningEditor: Bool {
        coordinator.checkedModels.isEmpty && coordinator.runningCheckedModel != nil
    }

    /// A running editor, nothing checked, a transient message of the shown editor.
    private var statusLine: String? {
        if let reason = coordinator.cleanDisabledReason { return reason }
        return model.message
    }

    // MARK: Free space (pinned at the bottom)

    private var footer: some View {
        let fraction = DiskUsageLevel.clampedFraction(model.diskSpace?.usedFraction ?? 0)
        return VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            if let commit = model.commitFraction {
                // Final delete after the undo window, only while the panel is open.
                HStack(spacing: NotchTheme.Spacing.s) {
                    ProgressBar(fraction: commit, tint: NotchTheme.Palette.meter, height: NotchTheme.Size.commitBar)
                    Text("cleaning.purging")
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

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
