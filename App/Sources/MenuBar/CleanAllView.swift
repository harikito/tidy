import SwiftUI
import AppCore

/// "Очистить всё безопасное": one button, a confirmation listing what will be cleaned, progress while the
/// editors are cleaned one after another, and the result. Each editor still goes through its own undo window.
struct CleanAllView: View {
    let coordinator: CleaningCoordinator

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            switch coordinator.cleanAllState {
            case .idle:
                idle
            case .confirming(let plan):
                confirming(plan)
            case .running(let current, let index, let total):
                running(current: current, index: index, total: total)
            case .finished(let summary):
                finished(summary)
            }
        }
        .animation(NotchMotion.choose(NotchMotion.popoverStep, reduceMotion: reduceMotion), value: coordinator.cleanAllState)
    }

    private func note(_ text: String, _ color: Color = NotchTheme.Palette.textSecondary) -> some View {
        Text(text)
            .font(NotchTheme.Typography.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.xs) {
            // Quiet on purpose: the one prominent action is "Очистить" of the shown editor below.
            Button("Очистить всё безопасное") { coordinator.requestCleanAll() }
                .buttonStyle(CapsuleButtonStyle(kind: .quiet, fillsWidth: true))
                .disabled(!coordinator.canRequestCleanAll)
            if coordinator.totalCleanableBytes > 0, coordinator.isAnyBusy {
                note("Дождитесь окончания текущей очистки")
            }
        }
    }

    private func confirming(_ plan: CleanAllPlan) -> some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            Text("Очистить \(SizeFormatter.string(fromBytes: plan.totalBytes)) (редакторов: \(plan.entries.count))?")
                .font(NotchTheme.Typography.bodyStrong)
                .foregroundStyle(NotchTheme.Palette.textPrimary)
            ForEach(plan.entries) { entry in
                HStack {
                    Text(entry.title)
                        .font(NotchTheme.Typography.body)
                        .foregroundStyle(NotchTheme.Palette.textPrimary)
                    Spacer()
                    Text(SizeFormatter.string(fromBytes: entry.bytes))
                        .font(NotchTheme.Typography.bodyDigits)
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                }
            }
            ForEach(plan.skipped) { item in
                note("Пропустим: \(item.title) — \(item.reason)", NotchTheme.Palette.warning)
            }
            note("Только безопасный кеш. Для каждого редактора будет окно отмены; шаблоны, плагины и проекты не трогаем.")
            HStack {
                Button("Отмена") { coordinator.cancelCleanAll() }
                    .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Очистить всё") { Task { await coordinator.confirmCleanAll() } }
                    .buttonStyle(CapsuleButtonStyle(kind: .danger))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(NotchTheme.Spacing.s)
        .background(
            NotchTheme.Palette.fill,
            in: RoundedRectangle(cornerRadius: NotchTheme.Radius.row, style: .continuous)
        )
    }

    private func running(current: String, index: Int, total: Int) -> some View {
        let title = coordinator.model(forProviderID: current)?.provider.displayName ?? current
        return HStack(spacing: NotchTheme.Spacing.s) {
            ProgressView().controlSize(.small)
            Text("Очищаем: \(title) (\(index) из \(total))")
                .font(NotchTheme.Typography.body)
                .foregroundStyle(NotchTheme.Palette.textPrimary)
            Spacer()
            Button("Остановить") { coordinator.cancelCleanAll() }
                .buttonStyle(CapsuleButtonStyle(kind: .quiet))
        }
    }

    private func finished(_ summary: CleanAllSummary) -> some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.xs) {
            Label(
                summary.items.isEmpty ? "Ничего не очищено" : "Освобождено \(SizeFormatter.string(fromBytes: summary.freedBytes))",
                systemImage: summary.freedBytes > 0 ? "checkmark" : "info.circle"
            )
            .font(NotchTheme.Typography.bodyStrong)
            .foregroundStyle(summary.freedBytes > 0 ? NotchTheme.Palette.success : NotchTheme.Palette.textPrimary)
            ForEach(summary.items) { item in
                switch item.outcome {
                case .cleaned(let bytes):
                    note("\(item.title): \(SizeFormatter.string(fromBytes: bytes))", NotchTheme.Palette.textPrimary)
                case .undone:
                    note("\(item.title): отменено, всё на месте")
                case .failed(let reason):
                    note("\(item.title): \(reason)", NotchTheme.Palette.danger)
                }
            }
            ForEach(summary.skipped) { item in
                note("Пропущено: \(item.title) — \(item.reason)", NotchTheme.Palette.warning)
            }
            if summary.stoppedEarly {
                note("Остановлено, остальное не тронуто.")
            }
            Button("Готово") { coordinator.dismissCleanAllResult() }
                .buttonStyle(CapsuleButtonStyle(kind: .quiet))
        }
    }
}
