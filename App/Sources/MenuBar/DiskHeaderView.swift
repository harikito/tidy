import SwiftUI
import AppCore

struct DiskHeaderView: View {
    let diskSpace: DiskSpace?
    var freedNotice: FreedNotice?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(diskSpace?.text ?? "Свободное место неизвестно")
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(NotchMotion.counter, value: diskSpace?.availableBytes)
                FreedBadge(notice: freedNotice, font: .callout.weight(.semibold))
            }
            ProgressView(value: diskSpace?.usedFraction ?? 0)
                .progressViewStyle(.linear)
                .tint((diskSpace?.usedFraction ?? 0) > 0.9 ? .red : .accentColor)
        }
    }
}

/// "+432 МБ" after the final deletion; fades in and out with the view model's `freedNotice`.
struct FreedBadge: View {
    let notice: FreedNotice?
    var font: Font = .caption2.weight(.semibold)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice {
                Text(notice.text)
                    .font(font)
                    .monospacedDigit()
                    .foregroundStyle(.green)
                    .fixedSize()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 3)))
                    .accessibilityLabel("Освобождено \(notice.text)")
            }
        }
        .animation(NotchMotion.choose(NotchMotion.freedBadge, reduceMotion: reduceMotion), value: notice)
    }
}
