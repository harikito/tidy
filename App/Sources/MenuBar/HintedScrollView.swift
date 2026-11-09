import SwiftUI
import AppCore

/// Scroll view that fades its bottom edge and shows a chevron while more content is below.
struct HintedScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    @State private var contentMaxY: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    private let space = "HintedScrollView"

    var body: some View {
        ScrollView {
            content.background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ContentMaxYKey.self, value: proxy.frame(in: .named(space)).maxY)
                }
            )
        }
        .coordinateSpace(name: space)
        .frame(maxHeight: maxHeight)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ViewportHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(ContentMaxYKey.self) { value in Task { @MainActor in contentMaxY = value } }
        .onPreferenceChange(ViewportHeightKey.self) { value in Task { @MainActor in viewportHeight = value } }
        .overlay(alignment: .bottom) {
            if ScrollHint.hasMoreBelow(contentMaxY: contentMaxY, viewportHeight: viewportHeight) {
                ZStack(alignment: .bottom) {
                    LinearGradient(
                        colors: [Color(nsColor: .windowBackgroundColor).opacity(0), Color(nsColor: .windowBackgroundColor)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: NotchTheme.Size.scrollFade)
                    Image(systemName: "chevron.compact.down")
                        .foregroundStyle(NotchTheme.Palette.textSecondary)
                        .padding(.bottom, NotchTheme.Spacing.xxs)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }
}

private struct ContentMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct ViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
