import SwiftUI
import AppCore

/// The editors the app knows (CapCut, Adobe, …) with what each can free; tapping a row shows that editor's
/// panel below. Rows are locked while the shown editor is cleaning, so a switch cannot hide an undo window.
struct EditorListView: View {
    let coordinator: CleaningCoordinator

    private var isLocked: Bool { coordinator.activeModel.isBusy || coordinator.isCleaningAll }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Редакторы").font(.headline)
                Spacer()
                Text("Всего \(SizeFormatter.string(fromBytes: coordinator.totalCleanableBytes))")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            ForEach(coordinator.editorRows) { row in
                Button {
                    coordinator.select(providerID: row.id)
                } label: {
                    EditorRowView(row: row)
                }
                .buttonStyle(.plain)
                .disabled(isLocked && !row.isActive)
                .accessibilityAddTraits(row.isActive ? .isSelected : [])
            }
        }
    }
}

private struct EditorRowView: View {
    let row: CleaningCoordinator.EditorRow

    private var isDimmed: Bool { row.status == .notFound || row.status == .empty }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.isActive ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(row.isActive ? Color.accentColor : .secondary)
            Text(row.title)
            if row.isRunning {
                Text("запущен")
                    .font(.caption2)
                    .padding(.horizontal, 5)
                    .background(.orange.opacity(0.2), in: Capsule())
            }
            Spacer()
            Text(row.detail)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .opacity(isDimmed && !row.isActive ? 0.55 : 1)
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(row.isActive ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
}
