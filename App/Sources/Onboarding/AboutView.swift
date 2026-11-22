import SwiftUI

/// "О программе": icon, name, version, one line on what the app does.
struct AboutView: View {
    private var release: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        return "Релиз \(short)"
    }

    private var version: String {
        let info = Bundle.main
        let short = info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = info.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "Версия \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text(AppEnvironment.displayName).font(.title2.weight(.semibold))
            Text(version).font(.caption).foregroundStyle(.secondary)
            Text("Кеш видеоредакторов под контролем: показывает кеш CapCut и Adobe по проектам и безопасно очищает его, не трогая исходники.")
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            Text(release).font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 320)
    }
}
