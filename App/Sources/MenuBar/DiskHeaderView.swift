import SwiftUI
import AppCore

/// Free space on the disk: one quiet line and a thin bar. Neutral while there is room, never green.
struct DiskHeaderView: View {
    let diskSpace: DiskSpace?
    var freedNotice: FreedNotice?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let fraction = DiskUsageLevel.clampedFraction(diskSpace?.usedFraction ?? 0)
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            HStack(spacing: NotchTheme.Spacing.s) {
                Text(diskSpace?.text ?? "Свободное место неизвестно")
                    .font(NotchTheme.Typography.captionDigits)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : NotchMotion.counter, value: diskSpace?.availableBytes)
                FreedBadge(notice: freedNotice)
                Spacer(minLength: 0)
            }
            ProgressBar(
                fraction: fraction, tint: DiskUsageLevel(usedFraction: fraction).color,
                height: NotchTheme.Size.meterBar
            )
        }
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
