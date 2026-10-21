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
        VStack(alignment: .leading, spacing: 8) {
            if stage.showsCard {
                if let plan = model.preview { PreviewList(plan: plan, title: model.previewTitle ?? "") }
                controls
                    .transition(.cleaningStage(reduceMotion: reduceMotion))
            } else {
                CleaningStatusArea(model: model, haptics: haptics, undoSwipe: undoSwipe, cardHeight: 36)
            }

            if let commit = model.commitFraction {
                HStack(spacing: 8) {
                    ProgressBar(fraction: commit, tint: .accentColor, height: 3)
                    Text("Удаляем окончательно").font(.caption2).foregroundStyle(.secondary).fixedSize()
                }
            }

            if stage.showsCard {
                if let restored = model.restoredNotice {
                    Label(restored.text, systemImage: "arrow.uturn.backward.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .transition(.opacity)
                }
                if let message = model.message {
                    Text(message).font(.caption)
                }
            }
        }
        .animation(NotchMotion.choose(NotchMotion.stageLayout, reduceMotion: reduceMotion), value: stage)
        .animation(NotchMotion.choose(NotchMotion.restoredCaption, reduceMotion: reduceMotion), value: model.restoredNotice)
    }

    @ViewBuilder
    private var controls: some View {
        if model.isConfirming {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.confirmText).font(.callout)
                HStack {
                    Button("Отмена") { model.cancelClean() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Очистить", role: .destructive) { Task { await model.confirmClean() } }
                        .keyboardShortcut(.defaultAction)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if model.preview == nil {
                        Button("Показать, что удалится") { Task { await model.showPreview() } }
                            .disabled(!model.canPreview)
                    } else {
                        Button("Скрыть список") { model.hidePreview() }
                    }
                    Spacer()
                    if confirmMode == .hold {
                        HoldToCleanButton(model: model, haptics: haptics, isLarge: false)
                    } else {
                        Button("Очистить") { model.requestClean() }
                            .buttonStyle(.borderedProminent)
                            .disabled(!model.canClean)
                    }
                }
                if let reason = model.cleanDisabledReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(model.isAppRunning ? Color.orange : Color.secondary)
                }
            }
        }
    }
}

private struct PreviewList: View {
    let plan: DeletionPlan
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            ForEach(plan.items, id: \.url) { item in
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(item.url.lastPathComponent)
                        Spacer()
                        Text(SizeFormatter.string(fromBytes: item.allocatedBytes)).monospacedDigit()
                    }
                    Text(item.url.path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            ForEach(plan.rejected, id: \.url) { item in
                Text("Пропущено: \(item.url.lastPathComponent) — \(item.reason.explanation)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("Это только предпросмотр, ничего не изменено.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }
}
