import SwiftUI
import AppCore

/// The settings window: the switches that used to sit in the popover's footer, and the folder access
/// checks (the same ones as the welcome window).
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let launchAtLogin: LaunchAtLoginModel
    let access: CapCutAccessModel
    let adobeAccess: [AdobeAccessEntry]

    var body: some View {
        Form {
            Section {
                Toggle(PanelText.settingsShowNotchPanel, isOn: $settings.showNotchPanel)
                Toggle(PanelText.settingsOpenOnHover, isOn: $settings.openOnHoverInFullScreen)
                    .disabled(!settings.showNotchPanel)
                Toggle(PanelText.settingsConfirmWithTwoClicks, isOn: $settings.confirmWithTwoClicks)
                Toggle(PanelText.settingsHaptics, isOn: $settings.hapticsEnabled)
                    .disabled(!settings.showNotchPanel)
                Toggle(PanelText.settingsLaunchAtLogin, isOn: Binding(
                    get: { launchAtLogin.isOn }, set: { launchAtLogin.setOn($0) }
                ))
                LoginItemNotes(model: launchAtLogin)
            }
            Section(PanelText.settingsFolderAccess) {
                AccessCheckView(title: String(localized: "access.title \("~/Movies/CapCut")"), appName: "CapCut", access: access)
                ForEach(adobeAccess) { entry in
                    AccessCheckView(title: String(localized: "access.title \(entry.path)"), appName: "Adobe", access: entry.model)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            await access.recheck()
            for entry in adobeAccess { await entry.model.recheck() }
        }
    }
}
