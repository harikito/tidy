import SwiftUI
import AppCore

/// Opens the welcome, settings and About windows. The app is a menu bar agent with no scenes of its own, so plain
/// `NSWindow`s are the reliable way to show something at launch.
@MainActor
final class WindowPresenter: NSObject, NSWindowDelegate {
    private let welcome: WelcomeModel
    private let settings: AppSettings
    private let access: CapCutAccessModel
    private let adobeAccess = AdobeAccessEntry.defaults()
    private let launchAtLogin: LaunchAtLoginModel
    private var welcomeWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var settingsWindow: NSWindow?

    init(welcome: WelcomeModel, settings: AppSettings, access: CapCutAccessModel, launchAtLogin: LaunchAtLoginModel) {
        self.welcome = welcome
        self.settings = settings
        self.access = access
        self.launchAtLogin = launchAtLogin
    }

    /// At launch: the welcome appears only the first time.
    func showWelcomeIfFirstLaunch() {
        if welcome.isFirstLaunch { showWelcome() }
    }

    func showWelcome() {
        welcome.present()
        if welcomeWindow == nil {
            let view = WelcomeView(access: access, adobeAccess: adobeAccess, launchAtLogin: launchAtLogin) { [weak self] in
                self?.welcomeWindow?.close()
            }
            welcomeWindow = makeWindow(title: String(localized: "window.welcome"), content: view)
        }
        bringToFront(welcomeWindow)
    }

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(
                settings: settings, launchAtLogin: launchAtLogin, access: access, adobeAccess: adobeAccess
            )
            settingsWindow = makeWindow(title: PanelText.settingsTitle, content: view)
        }
        bringToFront(settingsWindow)
    }

    func showAbout() {
        if aboutWindow == nil {
            aboutWindow = makeWindow(title: String(localized: "window.about"), content: AboutView())
        }
        bringToFront(aboutWindow)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === welcomeWindow {
            welcomeWindow = nil
            welcome.dismiss()
        } else if window === settingsWindow {
            settingsWindow = nil
        } else if window === aboutWindow {
            aboutWindow = nil
        }
    }

    private func makeWindow<Content: View>(title: String, content: Content) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    private func bringToFront(_ window: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
