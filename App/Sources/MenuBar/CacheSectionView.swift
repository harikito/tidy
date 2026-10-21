import SwiftUI
import AppCore

struct CacheSectionView: View {
    @Bindable var model: CleaningViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Кеш \(model.provider.displayName)").font(.headline)
                Spacer()
                Text(model.cleanableText).font(.subheadline).foregroundStyle(.secondary)
            }

            ForEach(model.cleanableCategories) { category in
                Toggle(isOn: Binding(get: { model.isSelected(category) }, set: { _ in model.toggle(category) })) {
                    CategoryLabel(category: category)
                }
                .toggleStyle(.checkbox)
            }

            if model.hiddenEmptyCount > 0 {
                Text("Пустых папок скрыто: \(model.hiddenEmptyCount)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if !model.untouchedCategories.isEmpty {
                DisclosureGroup(isExpanded: $model.isUntouchedExpanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.untouchedCategories) { CategoryLabel(category: $0) }
                    }
                    .padding(.top, 4)
                } label: {
                    Text(model.untouchedTitle).font(.subheadline)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CategoryLabel: View {
    let category: CacheCategory

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(category.name)
                if let note = category.note {
                    Text(note)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .background(.orange.opacity(0.2), in: Capsule())
                }
                Spacer()
                Text(SizeFormatter.string(fromBytes: category.allocatedBytes))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text(category.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
