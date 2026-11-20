import SwiftUI
import AppCore

/// Debug run on a test copy: impossible to mistake for the real data.
struct SandboxBanner: View {
    var body: some View {
        HStack(spacing: NotchTheme.Spacing.s) {
            SandboxTag()
            Text("Тестовая копия: \(AppEnvironment.sandboxPathText)")
                .font(NotchTheme.Typography.caption)
                .foregroundStyle(NotchTheme.Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(NotchTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            NotchTheme.Palette.fill,
            in: RoundedRectangle(cornerRadius: NotchTheme.Radius.row, style: .continuous)
        )
    }
}

struct SandboxTag: View {
    @Environment(\.notchSurface) private var surface

    var body: some View {
        // In the notch panel a quiet label (orange on a faint orange), so it does not compete with the
        // free-space bar, which turns orange when the disk is nearly full.
        let isQuiet = surface == .notch
        Text("SANDBOX")
            .font(NotchTheme.Typography.captionStrong)
            .foregroundStyle(isQuiet ? NotchTheme.Palette.sandbox : NotchTheme.Palette.onSandbox)
            .padding(.horizontal, NotchTheme.Spacing.s)
            .padding(.vertical, NotchTheme.Spacing.xxs)
            .background(isQuiet ? NotchTheme.Palette.sandboxTint : NotchTheme.Palette.sandbox, in: Capsule())
            .fixedSize()
            .accessibilityLabel("Песочница, тестовая копия данных")
    }
}

struct NoAccessView: View {
    let isChecking: Bool
    let recheck: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            StatusBlock(
                systemImage: "lock.fill",
                title: "Нет доступа к папке",
                detail: "Разрешите приложению доступ к файлам в «Конфиденциальность и безопасность» → «Полный доступ к диску».",
                tone: .warning
            )
            HStack(spacing: NotchTheme.Spacing.s) {
                if let url = PrivacySettings.fullDiskAccessURL {
                    Button("Открыть настройки") { NSWorkspace.shared.open(url) }
                        .buttonStyle(CapsuleButtonStyle(kind: .primary))
                }
                Button("Проверить снова") { Task { await recheck() } }
                    .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                    .disabled(isChecking)
            }
        }
    }
}

/// Placeholder while the first scan runs: the place of the amount, then a few rows.
struct LoadingSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.m) {
            MeasuringPlaceholder()
            ForEach(0..<NotchTheme.Size.skeletonRows, id: \.self) { index in
                HStack {
                    bar(width: NotchTheme.Size.skeletonNames[index % NotchTheme.Size.skeletonNames.count])
                    Spacer()
                    bar(width: NotchTheme.Size.skeletonValue)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Считаем кеш")
    }

    private func bar(width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: NotchTheme.Radius.icon, style: .continuous)
            .fill(NotchTheme.Palette.fill)
            .frame(width: width, height: NotchTheme.Size.skeletonLine)
    }
}
