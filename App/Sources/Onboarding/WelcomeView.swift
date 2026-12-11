import SwiftUI
import AppCore

/// First-run welcome: what the app does, whether it can read the video editors' cache folders, and the launch-at-login switch.
struct WelcomeView: View {
    let access: CapCutAccessModel
    let adobeAccess: [AdobeAccessEntry]
    let launchAtLogin: LaunchAtLoginModel
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text("welcome.title \(AppEnvironment.displayName)").font(.title2.weight(.semibold))
                    Text("welcome.subtitle").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                point("internaldrive", "welcome.point.size")
                point("lock.shield", "welcome.point.safety")
                point("arrow.uturn.backward", "welcome.point.undo")
                point("menubar.rectangle", "welcome.point.menuBar")
            }
            Divider()
            AccessCheckView(title: String(localized: "access.title \("~/Movies/CapCut")"), appName: "CapCut", access: access)
            ForEach(adobeAccess) { entry in
                AccessCheckView(title: String(localized: "access.title \(entry.path)"), appName: "Adobe", access: entry.model)
            }
            Toggle("settings.launchAtLogin", isOn: Binding(
                get: { launchAtLogin.isOn }, set: { launchAtLogin.setOn($0) }
            ))
            LoginItemNotes(model: launchAtLogin)
            HStack {
                Spacer()
                Button("welcome.start", action: onFinish).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
        .task {
            await access.recheck()
            for entry in adobeAccess { await entry.model.recheck() }
        }
    }

    private func point(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Color.accentColor)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One folder the app needs to read, shown as a row in the access check.
struct AdobeAccessEntry: Identifiable {
    let path: String
    let model: CapCutAccessModel
    var id: String { path }

    /// The two Adobe folders the cleaner reads: the shared Media Cache and the After Effects disk cache parent.
    @MainActor
    static func defaults(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [AdobeAccessEntry] {
        ["Library/Caches/Adobe", "Library/Application Support/Adobe/Common"].map { relative in
            AdobeAccessEntry(
                path: "~/" + relative,
                model: CapCutAccessModel(
                    checker: CapCutAccessChecker(rootURL: home.appendingPathComponent(relative, isDirectory: true))
                )
            )
        }
    }
}

/// "Доступ к <папка>": status, the shortcut to Full Disk Access, and a re-check.
struct AccessCheckView: View {
    let title: String
    let appName: String
    let access: CapCutAccessModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(tint).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if access.access == .denied, let url = PrivacySettings.fullDiskAccessURL {
                    Button("access.openPrivacySettings") { NSWorkspace.shared.open(url) }
                }
                Button("access.recheck") { Task { await access.recheck() } }
                    .disabled(access.isChecking)
                if access.isChecking { ProgressView().controlSize(.small) }
            }
        }
    }

    private var symbol: String {
        switch access.access {
        case nil: return "hourglass"
        case .granted?: return "checkmark.circle.fill"
        case .notInstalled?: return "questionmark.folder"
        case .denied?: return "lock.fill"
        case .unreadable?: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch access.access {
        case .granted?: return .green
        case .denied?, .unreadable?: return .orange
        default: return .secondary
        }
    }

    private var detail: String {
        switch access.access {
        case nil:
            return String(localized: "access.checking")
        case .granted?:
            return String(localized: "access.granted")
        case .notInstalled?:
            return String(localized: "access.notInstalled \(appName)")
        case .denied?:
            return String(localized: "access.denied")
        case .unreadable(let reason)?:
            return String(localized: "access.unreadable \(reason)")
        }
    }
}

/// Hints under the launch-at-login switch: approval pending or a failed registration.
struct LoginItemNotes: View {
    let model: LaunchAtLoginModel

    var body: some View {
        if model.needsApproval {
            Text("loginItem.needsApproval")
                .font(.caption).foregroundStyle(.secondary)
        }
        if let message = model.errorMessage {
            Text("loginItem.error \(message)").font(.caption).foregroundStyle(.orange)
        }
    }
}
