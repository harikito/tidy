import SwiftUI
import AppCore

struct CacheSectionView: View {
    @Bindable var model: CleaningViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Кеш \(model.provider.displayName)")
                    .font(NotchTheme.Typography.title)
                    .foregroundStyle(NotchTheme.Palette.textPrimary)
                Spacer()
                Text(model.selectedText)
                    .font(NotchTheme.Typography.captionDigits)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }

            ForEach(model.cleanableCategories) { category in
                Toggle(isOn: Binding(get: { model.isSelected(category) }, set: { _ in model.toggle(category) })) {
                    CategoryLabel(category: category)
                }
                .toggleStyle(.checkbox)
            }

            if model.hiddenEmptyCount > 0 {
                Text("Пустых папок скрыто: \(model.hiddenEmptyCount)")
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.textTertiary)
            }

            if !model.untouchedCategories.isEmpty {
                DisclosureGroup(isExpanded: $model.isUntouchedExpanded) {
                    VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
                        ForEach(model.untouchedCategories) { CategoryLabel(category: $0) }
                    }
                    .padding(.top, NotchTheme.Spacing.xs)
                } label: {
                    Text(model.untouchedTitle).font(NotchTheme.Typography.caption)
                }
                .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
        }
    }
}

private struct CategoryLabel: View {
    let category: CacheCategory

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.xxs) {
            HStack(spacing: NotchTheme.Spacing.s) {
                Text(category.name)
                    .font(NotchTheme.Typography.body)
                    .foregroundStyle(NotchTheme.Palette.textPrimary)
                if let note = category.note {
                    Text(note)
                        .font(NotchTheme.Typography.caption)
                        .foregroundStyle(NotchTheme.Palette.warning)
                        .padding(.horizontal, NotchTheme.Spacing.xs)
                        .background(NotchTheme.Palette.fill, in: Capsule())
                }
                Spacer()
                Text(SizeFormatter.string(fromBytes: category.allocatedBytes))
                    .font(NotchTheme.Typography.bodyDigits)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
            Text(category.summary)
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(NotchTheme.Palette.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
