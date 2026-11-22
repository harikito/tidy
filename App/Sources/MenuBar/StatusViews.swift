import SwiftUI
import AppCore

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

/// "+432 МБ" after the final deletion; fades in and out with the view model's `freedNotice`.
struct FreedBadge: View {
    let notice: FreedNotice?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice {
                Text(notice.text)
                    .font(NotchTheme.Typography.captionStrong.monospacedDigit())
                    .foregroundStyle(NotchTheme.Palette.success)
                    .fixedSize()
                    .transition(
                        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: NotchMotion.freedBadgeOffset))
                    )
                    .accessibilityLabel("Освобождено \(notice.text)")
            }
        }
        .animation(NotchMotion.choose(NotchMotion.freedBadge, reduceMotion: reduceMotion), value: notice)
    }
}
