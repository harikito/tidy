import SwiftUI
import AppCore

/// Top of the popover, the same states as the notch panel's cleaning area: the checked amount with
/// "Очистить" (hold or two-step), the calm "Всё чисто", the measuring placeholder, or, while a clean runs,
/// the shared status area (progress, undo banner) of the editor being cleaned.
struct PopoverCleaningArea: View {
    let coordinator: CleaningCoordinator
    /// The editor whose cleaning stages are shown (`coordinator.activeModel`).
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    let confirmWithTwoClicks: Bool
    /// Swipe right on the undo banner, same gesture as in the notch panel.
    @State private var undoSwipe: SwipeCleaner

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        coordinator: CleaningCoordinator, model: CleaningViewModel, haptics: any HapticsProviding,
        confirmWithTwoClicks: Bool
    ) {
        self.coordinator = coordinator
        self.model = model
        self.haptics = haptics
        self.confirmWithTwoClicks = confirmWithTwoClicks
        _undoSwipe = State(initialValue: SwipeCleaner(
            direction: .right, tuning: .standard, haptics: haptics, isEnabled: { model.canUndo }
        ) { await model.undo() })
    }

    private var stage: CleaningStageModel.Stage { model.cleaningStage.stage }

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            if !stage.showsCard {
                // A running clean is always shown, even when its editor has just left the list.
                CleaningStatusArea(
                    model: model, haptics: haptics, undoSwipe: undoSwipe,
                    cardHeight: NotchTheme.Size.cardCompact, isCompact: true
                )
            } else {
                switch coordinator.panelContent {
                case .measuring:
                    LoadingSkeleton()
                case .allClean:
                    StatusBlock(systemImage: "checkmark", title: PanelText.allCleanTitle, detail: PanelText.allCleanDetail)
                case .editors:
                    card.transition(.cleaningStage(reduceMotion: reduceMotion))
                }
            }

            if let commit = model.commitFraction {
                HStack(spacing: NotchTheme.Spacing.s) {
                    ProgressBar(fraction: commit, tint: NotchTheme.Palette.meter, height: NotchTheme.Size.commitBar)
                    Text("Удаляем окончательно")
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                        .fixedSize()
                }
            }
        }
        .animation(NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion), value: stage)
        .animation(NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion), value: coordinator.panelContent)
        .animation(NotchMotion.choose(NotchMotion.restoredCaption, reduceMotion: reduceMotion), value: model.restoredNotice)
    }

    /// The amount of the checked editors and the one action; the reason underneath when it is unavailable.
    @ViewBuilder
    private var card: some View {
        if let bytes = coordinator.confirmingBytes {
            VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
                Text(PanelText.confirmShort(bytes: bytes))
                    .font(NotchTheme.Typography.title)
                    .foregroundStyle(NotchTheme.Palette.textPrimary)
                HStack {
                    Button("Отмена") { coordinator.cancelCleanAll() }
                        .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Очистить") { Task { await coordinator.confirmCleanAll() } }
                        .buttonStyle(CapsuleButtonStyle(kind: .danger))
                        .keyboardShortcut(.defaultAction)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
                HStack(alignment: .center, spacing: NotchTheme.Spacing.s) {
                    VStack(alignment: .leading, spacing: 0) {
                        HeroAmount(text: SizeFormatter.string(fromBytes: coordinator.checkedBytes))
                        // "можно освободить" turns into "Вернул N МБ" for a moment after an undo.
                        Text(model.restoredNotice?.text ?? "можно освободить")
                            .font(NotchTheme.Typography.caption)
                            .foregroundStyle(
                                model.restoredNotice == nil ? NotchTheme.Palette.textSecondary : NotchTheme.Palette.success
                            )
                            .contentTransition(.opacity)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: NotchTheme.Spacing.s)
                    if ConfirmMode.current(twoClicksSetting: confirmWithTwoClicks, reduceMotion: reduceMotion) == .hold {
                        HoldToCleanButton(coordinator: coordinator, haptics: haptics, isLarge: false)
                    } else {
                        Button("Очистить") { coordinator.requestCleanAll() }
                            .buttonStyle(CapsuleButtonStyle(kind: .primary))
                            .disabled(!coordinator.canClean)
                    }
                }
                if let line = coordinator.cleanDisabledReason ?? model.message {
                    Text(line)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(isBlockedByRunningEditor ? NotchTheme.Palette.warning : NotchTheme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var isBlockedByRunningEditor: Bool {
        coordinator.checkedModels.isEmpty && coordinator.runningCheckedModel != nil
    }
}
