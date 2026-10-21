import SwiftUI

struct StatusMessage: View {
    let systemImage: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct NoAccessView: View {
    private static let privacySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusMessage(
                systemImage: "lock.fill",
                title: "Нет доступа к папке",
                detail: "Разрешите приложению доступ к файлам в «Конфиденциальность и безопасность» → «Полный доступ к диску»."
            )
            if let url = Self.privacySettingsURL {
                Button("Открыть настройки конфиденциальности") { NSWorkspace.shared.open(url) }
            }
        }
    }
}

/// Placeholder rows while the first scan runs.
struct LoadingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(0..<5, id: \.self) { index in
                HStack {
                    RoundedRectangle(cornerRadius: 3).frame(width: 120 + CGFloat(index % 3) * 30, height: 10)
                    Spacer()
                    RoundedRectangle(cornerRadius: 3).frame(width: 48, height: 10)
                }
            }
        }
        .foregroundStyle(.quaternary)
        .accessibilityLabel("Загрузка")
    }
}
