import Foundation
import Observation
import AppCore

/// User preferences, persisted in `UserDefaults`.
@MainActor
@Observable
final class AppSettings {
    private static let showNotchPanelKey = "showNotchPanel"
    private static let openOnHoverInFullScreenKey = "openNotchOnHoverInFullScreen"
    private static let diskRingModeKey = "diskRingMode"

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

    var diskRingMode: DiskRingMode {
        didSet {
            UserDefaults.standard.set(diskRingMode.rawValue, forKey: Self.diskRingModeKey)
            onNotchSettingsChange()
        }
    }

    init() {
        let defaults = UserDefaults.standard
        showNotchPanel = defaults.object(forKey: Self.showNotchPanelKey) as? Bool ?? true
        openOnHoverInFullScreen = defaults.object(forKey: Self.openOnHoverInFullScreenKey) as? Bool ?? false
        diskRingMode = defaults.string(forKey: Self.diskRingModeKey).flatMap(DiskRingMode.init(rawValue:)) ?? .hoverOrLowSpace
    }
}
