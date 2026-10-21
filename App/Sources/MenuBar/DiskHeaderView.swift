import SwiftUI
import AppCore

struct DiskHeaderView: View {
    let diskSpace: DiskSpace?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(diskSpace?.text ?? "Свободное место неизвестно")
                .font(.headline)
            ProgressView(value: diskSpace?.usedFraction ?? 0)
                .progressViewStyle(.linear)
                .tint((diskSpace?.usedFraction ?? 0) > 0.9 ? .red : .accentColor)
        }
    }
}
