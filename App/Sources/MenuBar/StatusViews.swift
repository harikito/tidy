import SwiftUI
import AppCore

/// Debug run on a test copy: impossible to mistake for the real data.
struct SandboxBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            SandboxTag()
            Text("Тестовая копия: \(AppEnvironment.sandboxPathText)")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct SandboxTag: View {
    var body: some View {
        Text("SANDBOX")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.black)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange, in: Capsule())
            .fixedSize()
            .accessibilityLabel("Песочница, тестовая копия данных")
    }
}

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
    let isChecking: Bool
    let recheck: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusMessage(
                systemImage: "lock.fill",
                title: "Нет доступа к папке",
                detail: "Разрешите приложению доступ к файлам в «Конфиденциальность и безопасность» → «Полный доступ к диску»."
            )
            if let url = PrivacySettings.fullDiskAccessURL {
                Button("Открыть настройки конфиденциальности") { NSWorkspace.shared.open(url) }
            }
            Button("Проверить снова") { Task { await recheck() } }
                .disabled(isChecking)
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
