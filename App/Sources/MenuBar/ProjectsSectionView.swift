import SwiftUI
import AppCore

/// Read-only list of projects; offers no actions.
struct ProjectsSectionView: View {
    let rows: [ProjectRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Проекты").font(.headline)
            if rows.isEmpty {
                Text("Проекты не найдены").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name)
                    HStack {
                        Text(row.ageText)
                        Spacer()
                        if row.isProtected {
                            Label("Защищено", systemImage: "lock.shield.fill")
                                .labelStyle(.titleAndIcon)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        } else {
                            Text(row.sizeText).monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }
}
