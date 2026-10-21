import SwiftUI
import AppCore

@main
struct AppMain: App {
    @State private var model = CleaningViewModel.capCut(userDataURL: AppEnvironment.capCutUserDataOverride)

    init() {
        #if DEBUG
        if let directory = DebugSnapshot.outputDirectory {
            Task { @MainActor in await DebugSnapshot.run(in: directory) }
        }
        #endif
    }

    var body: some Scene {
        MenuBarExtra(AppEnvironment.displayName, systemImage: "internaldrive") {
            MenuBarPanel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

enum AppEnvironment {
    /// Visible name from Info.plist, which takes it from `APP_DISPLAY_NAME` in project.yml.
    static var displayName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? ProcessInfo.processInfo.processName
    }

    /// Debug builds only: `APP_CAPCUT_USER_DATA=/path/to/User Data` points the app at a test copy of the data.
    static var capCutUserDataOverride: URL? {
        #if DEBUG
        guard let path = ProcessInfo.processInfo.environment["APP_CAPCUT_USER_DATA"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
        #else
        return nil
        #endif
    }
}
