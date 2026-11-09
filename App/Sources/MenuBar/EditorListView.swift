import SwiftUI
import AppCore

/// Top of the popover when there is more than one editor: how much all of them can free, as the one big
/// number, and the editors themselves (the same rows as in the notch panel). Tapping a row shows that
/// editor's panel below.
struct EditorListView: View {
    let coordinator: CleaningCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: NotchTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: 0) {
                HeroAmount(text: SizeFormatter.string(fromBytes: coordinator.totalCleanableBytes))
                Text("можно освободить во всех редакторах")
                    .font(NotchTheme.Typography.caption)
                    .foregroundStyle(NotchTheme.Palette.textSecondary)
            }
            .accessibilityElement(children: .combine)
            // The selected row's background reaches past the text column, so the icons line up with the number.
            EditorRows(coordinator: coordinator)
                .padding(.horizontal, -NotchTheme.Spacing.cardInset)
        }
    }
}
