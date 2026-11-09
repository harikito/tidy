import SwiftUI
import AppCore

/// Read-only list of projects; offers no actions.
struct ProjectsSectionView: View {
    let rows: [ProjectRow]

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            Text("Проекты")
                .font(NotchTheme.Typography.title)
                .foregroundStyle(NotchTheme.Palette.textPrimary)
            if rows.isEmpty {
                Text("Проекты не найдены")
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: NotchTheme.Spacing.xxs) {
                    Text(row.name)
                        .font(NotchTheme.Typography.body)
                        .foregroundStyle(NotchTheme.Palette.textPrimary)
                    HStack {
                        Text(row.ageText)
                        Spacer()
                        if row.isProtected {
                            Label("Защищено", systemImage: "lock.shield.fill")
                                .labelStyle(.titleAndIcon)
                                .padding(.horizontal, NotchTheme.Spacing.s)
                                .padding(.vertical, NotchTheme.Spacing.xxs)
                                .background(NotchTheme.Palette.fill, in: Capsule())
                        } else {
                            Text(row.sizeText).monospacedDigit()
                        }
                    }
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
                }
            }
        }
    }
}
