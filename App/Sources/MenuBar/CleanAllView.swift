import SwiftUI
import AppCore

/// "Очистить всё безопасное": one button, a confirmation listing what will be cleaned, progress while the
/// editors are cleaned one after another, and the result. Each editor still goes through its own undo window.
struct CleanAllView: View {
    let coordinator: CleaningCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
        .animation(.default, value: coordinator.cleanAllState)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                coordinator.requestCleanAll()
            } label: {
                Label("Очистить всё безопасное", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(!coordinator.canRequestCleanAll)
            if coordinator.totalCleanableBytes == 0 {
                Text("Очищать нечего").font(.caption2).foregroundStyle(.tertiary)
            } else if coordinator.isAnyBusy {
                Text("Дождитесь окончания текущей очистки").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func confirming(_ plan: CleanAllPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Очистить \(SizeFormatter.string(fromBytes: plan.totalBytes)) (редакторов: \(plan.entries.count))?")
                .font(.callout.weight(.semibold))
            ForEach(plan.entries) { entry in
                HStack {
                    Text(entry.title)
                    Spacer()
                    Text(SizeFormatter.string(fromBytes: entry.bytes)).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            ForEach(plan.skipped) { item in
                Text("Пропустим: \(item.title) — \(item.reason)").font(.caption2).foregroundStyle(.orange)
            }
            Text("Только безопасный кеш. Для каждого редактора будет окно отмены; шаблоны, плагины и проекты не трогаем.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Отмена") { coordinator.cancelCleanAll() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Очистить всё", role: .destructive) { Task { await coordinator.confirmCleanAll() } }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }

    private func running(current: String, index: Int, total: Int) -> some View {
        let title = coordinator.model(forProviderID: current)?.provider.displayName ?? current
        return HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Очищаем: \(title) (\(index) из \(total))").font(.callout)
            Spacer()
            Button("Остановить") { coordinator.cancelCleanAll() }
                .buttonStyle(.link)
                .font(.caption)
        }
    }

    private func finished(_ summary: CleanAllSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(
                summary.items.isEmpty ? "Ничего не очищено" : "Освобождено \(SizeFormatter.string(fromBytes: summary.freedBytes))",
                systemImage: summary.freedBytes > 0 ? "checkmark.circle.fill" : "info.circle"
            )
            .font(.callout.weight(.semibold))
            .foregroundStyle(summary.freedBytes > 0 ? Color.green : Color.primary)
            ForEach(summary.items) { item in
                switch item.outcome {
                case .cleaned(let bytes):
                    Text("\(item.title): \(SizeFormatter.string(fromBytes: bytes))").font(.caption)
                case .undone:
                    Text("\(item.title): отменено, всё на месте").font(.caption).foregroundStyle(.secondary)
                case .failed(let reason):
                    Text("\(item.title): \(reason)").font(.caption).foregroundStyle(.red)
                }
            }
            ForEach(summary.skipped) { item in
                Text("Пропущено: \(item.title) — \(item.reason)").font(.caption).foregroundStyle(.orange)
            }
            if summary.stoppedEarly {
                Text("Остановлено, остальное не тронуто.").font(.caption2).foregroundStyle(.secondary)
            }
            Button("Готово") { coordinator.dismissCleanAllResult() }
                .buttonStyle(.link)
                .font(.caption)
        }
    }
}
