import SwiftUI
import AppCore

/// Dry-run preview, the clean button (hold or two-step) and, while a clean runs, the shared status area
/// (progress, undo banner) that replaces the buttons. Same views and stages as the notch panel.
struct CleanControlsView: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    let undoSwipe: SwipeCleaner
    var confirmMode: ConfirmMode = .twoStep

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stage: CleaningStageModel.Stage { model.cleaningStage.stage }

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            if stage.showsCard {
                if let plan = model.preview { PreviewList(plan: plan, title: model.previewTitle ?? "") }
                controls
                    .transition(.cleaningStage(reduceMotion: reduceMotion))
            } else {
                CleaningStatusArea(
                    model: model, haptics: haptics, undoSwipe: undoSwipe,
                    cardHeight: NotchTheme.Size.cardCompact, isCompact: true
                )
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

            if stage.showsCard {
                if let restored = model.restoredNotice {
                    Label(restored.text, systemImage: "arrow.uturn.backward")
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.success)
                        .transition(.opacity)
                }
                if let message = model.message {
                    Text(message)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                }
            }
        }
        .animation(NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion), value: stage)
        .animation(NotchMotion.choose(NotchMotion.restoredCaption, reduceMotion: reduceMotion), value: model.restoredNotice)
    }

    @ViewBuilder
    private var controls: some View {
        if model.isConfirming {
            VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
                Text(model.confirmText)
                    .font(NotchTheme.Typography.body)
                    .foregroundStyle(NotchTheme.Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Отмена") { model.cancelClean() }
                        .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Очистить") { Task { await model.confirmClean() } }
                        .buttonStyle(CapsuleButtonStyle(kind: .danger))
                        .keyboardShortcut(.defaultAction)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
                HStack {
                    if model.preview == nil {
                        Button("Показать, что удалится") { Task { await model.showPreview() } }
                            .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                            .disabled(!model.canPreview)
                    } else {
                        Button("Скрыть список") { model.hidePreview() }
                            .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                    }
                    Spacer()
                    if confirmMode == .hold {
                        HoldToCleanButton(model: model, haptics: haptics, isLarge: false)
                    } else {
                        Button("Очистить") { model.requestClean() }
                            .buttonStyle(CapsuleButtonStyle(kind: .primary))
                            .disabled(!model.canClean)
                    }
                }
                if let reason = model.cleanDisabledReason {
                    Text(reason)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(model.isAppRunning ? NotchTheme.Palette.warning : NotchTheme.Palette.textSecondary)
                }
            }
        }
    }
}

private struct PreviewList: View {
    let plan: DeletionPlan
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.xs) {
            Text(title)
                .font(NotchTheme.Typography.bodyStrong)
                .foregroundStyle(NotchTheme.Palette.textPrimary)
            ForEach(plan.items, id: \.url) { item in
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(item.url.lastPathComponent)
                            .font(NotchTheme.Typography.body)
                            .foregroundStyle(NotchTheme.Palette.textPrimary)
                        Spacer()
                        Text(SizeFormatter.string(fromBytes: item.allocatedBytes))
                            .font(NotchTheme.Typography.bodyDigits)
                            .foregroundStyle(NotchTheme.Palette.textSecondary)
                    }
                    Text(item.url.path)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            ForEach(plan.rejected, id: \.url) { item in
                Text("Пропущено: \(item.url.lastPathComponent) — \(item.reason.explanation)")
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
            Text("Это только предпросмотр, ничего не изменено.")
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(NotchTheme.Palette.textTertiary)
        }
        .padding(NotchTheme.Spacing.s)
        .background(
            NotchTheme.Palette.fill,
            in: RoundedRectangle(cornerRadius: NotchTheme.Radius.row, style: .continuous)
        )
    }
}
