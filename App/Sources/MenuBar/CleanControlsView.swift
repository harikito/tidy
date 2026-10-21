import SwiftUI
import AppCore

/// Dry-run preview, two-step confirmation and the clean button.
struct CleanControlsView: View {
    let model: CleaningViewModel
    let haptics: any HapticsProviding
    var confirmMode: ConfirmMode = .twoStep

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let plan = model.preview { PreviewList(plan: plan, title: model.previewTitle ?? "") }

            if model.isConfirming {
                Text(model.confirmText).font(.callout)
                HStack {
                    Button("Отмена") { model.cancelClean() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Очистить", role: .destructive) { Task { await model.confirmClean() } }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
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

            if let progress = model.cleaningProgress {
                CleaningProgressView(progress: progress)
                    .transition(.opacity)
            }
            if let commit = model.commitFraction {
                HStack(spacing: 8) {
                    ProgressBar(fraction: commit, tint: .accentColor, height: 3)
                    Text("Удаляем окончательно").font(.caption2).foregroundStyle(.secondary).fixedSize()
                }
            }

            if let message = model.message {
                Text(message).font(.caption)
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

struct UndoBannerView: View {
    let banner: UndoBanner
    let onUndo: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(banner.text)
            Spacer()
            Button(banner.undoButtonTitle, action: onUndo)
        }
        .padding(8)
        .background(.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
}
