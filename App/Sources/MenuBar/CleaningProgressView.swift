import SwiftUI
import AppCore

/// Capsule bar; the fill width is driven by `fraction` (already smoothed upstream).
struct ProgressBar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = NotchTheme.Size.progressBar

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(NotchTheme.Palette.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(height, proxy.size.width * min(1, max(0, fraction))))
                    .opacity(fraction > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
    }
}
