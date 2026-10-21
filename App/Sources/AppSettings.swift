import Foundation
import Observation
import AppCore

/// User preferences, persisted in `UserDefaults`.
@MainActor
@Observable
final class AppSettings {
    private static let showNotchPanelKey = "showNotchPanel"
    private static let openOnHoverInFullScreenKey = "openNotchOnHoverInFullScreen"
    private static let hapticsEnabledKey = "hapticsEnabled"
    private static let confirmWithTwoClicksKey = "confirmWithTwoClicks"

    /// Called after a notch setting changes, so the notch controller can react.
    @ObservationIgnored var onNotchSettingsChange: () -> Void = {}

    var showNotchPanel: Bool {
        didSet {
            UserDefaults.standard.set(showNotchPanel, forKey: Self.showNotchPanelKey)
            onNotchSettingsChange()
        }
    }

    /// Off by default: with a hidden menu bar macOS shows its own menu bar and window buttons at the top edge.
    var openOnHoverInFullScreen: Bool {
        didSet {
            UserDefaults.standard.set(openOnHoverInFullScreen, forKey: Self.openOnHoverInFullScreenKey)
            onNotchSettingsChange()
        }
    }

    /// Trackpad feedback for the clean gestures; on by default.
    var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Self.hapticsEnabledKey) }
    }

    /// Classic "Очистить → Удалить X?" instead of press-and-hold.
    var confirmWithTwoClicks: Bool {
        didSet {
            UserDefaults.standard.set(confirmWithTwoClicks, forKey: Self.confirmWithTwoClicksKey)
            onNotchSettingsChange()
        }
    }

    /// Preferences for the bug report. Values are on/off only; there are no paths in the settings.
    var diagnosticEntries: [String: String] {
        [
            Self.showNotchPanelKey: String(showNotchPanel),
            Self.openOnHoverInFullScreenKey: String(openOnHoverInFullScreen),
            Self.hapticsEnabledKey: String(hapticsEnabled),
            Self.confirmWithTwoClicksKey: String(confirmWithTwoClicks),
        ]
    }

    init() {
        let defaults = UserDefaults.standard
        showNotchPanel = defaults.object(forKey: Self.showNotchPanelKey) as? Bool ?? true
        openOnHoverInFullScreen = defaults.object(forKey: Self.openOnHoverInFullScreenKey) as? Bool ?? false
        confirmWithTwoClicks = defaults.object(forKey: Self.confirmWithTwoClicksKey) as? Bool ?? false
        hapticsEnabled = defaults.object(forKey: Self.hapticsEnabledKey) as? Bool ?? true
    }
}
