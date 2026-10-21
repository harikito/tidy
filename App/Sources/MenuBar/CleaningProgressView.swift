import SwiftUI
import AppCore

/// Cleaning indicator shared by the menu bar and the notch panel: a filling bar plus "Освобождено X из Y".
/// The fill is the view model's smoothed value, which never runs ahead of the real deleter progress.
struct CleaningProgressView: View {
    let progress: CleaningProgress
    var barHeight: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressBar(fraction: progress.fraction, tint: tint, height: barHeight)
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol.name).foregroundStyle(symbol.color)
                }
                Text(progress.text)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(progress.isFailure ? Color.red : Color.primary)
                    .lineLimit(2)
            }
            .font(.callout)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(Int((progress.fraction * 100).rounded())) %")
    }

    private var tint: Color {
        switch progress.stage {
        case .freeing, .done: .accentColor
        case .failed: .red
        case .cancelled: .secondary
        }
    }

    private var symbol: (name: String, color: Color)? {
        switch progress.stage {
        case .freeing: nil
        case .done: ("checkmark.circle.fill", .green)
        case .failed: ("exclamationmark.triangle.fill", .red)
        case .cancelled: ("arrow.uturn.backward.circle", .secondary)
        }
    }
}

/// Capsule bar; the fill width is driven by `fraction` (already smoothed upstream).
struct ProgressBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.12))
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, proxy.size.width * min(1, max(0, fraction))))
                    .opacity(fraction > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
    }
}
