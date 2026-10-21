import Foundation
import Observation

/// User preferences, persisted in `UserDefaults`.
@MainActor
@Observable
final class AppSettings {
    private static let showNotchPanelKey = "showNotchPanel"

    /// Called after `showNotchPanel` changes, so the notch controller can show or hide its windows.
    @ObservationIgnored var onShowNotchPanelChange: (Bool) -> Void = { _ in }

    var showNotchPanel: Bool {
        didSet {
            UserDefaults.standard.set(showNotchPanel, forKey: Self.showNotchPanelKey)
            onShowNotchPanelChange(showNotchPanel)
        }
    }

    init() {
        showNotchPanel = UserDefaults.standard.object(forKey: Self.showNotchPanelKey) as? Bool ?? true
    }
}
