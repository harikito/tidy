import Foundation
import Observation

/// Boolean flags that survive relaunches. `UserDefaults` in the app, a dictionary in tests.
public protocol FlagStoring: AnyObject {
    func flag(forKey key: String) -> Bool
    func setFlag(_ value: Bool, forKey key: String)
}

extension UserDefaults: FlagStoring {
    public func flag(forKey key: String) -> Bool { bool(forKey: key) }
    public func setFlag(_ value: Bool, forKey key: String) { set(value, forKey: key) }
}

/// First-run welcome: shown once automatically, and again on demand from the menu.
@MainActor
@Observable
public final class WelcomeModel {
    public static let seenFlagKey = "hasSeenWelcome"

    public private(set) var isPresented = false

    @ObservationIgnored private let store: any FlagStoring

    public init(store: any FlagStoring) {
        self.store = store
    }

    /// True until the welcome has been dismissed once.
    public var isFirstLaunch: Bool { !store.flag(forKey: Self.seenFlagKey) }

    /// Called once at launch: shows the welcome only if it was never dismissed.
    public func presentIfFirstLaunch() {
        if isFirstLaunch { isPresented = true }
    }

    /// The "Показать приветствие" menu item: always shows it, whatever the flag says.
    public func present() {
        isPresented = true
    }

    /// Closing the welcome in any way counts as seen.
    public func dismiss() {
        isPresented = false
        store.setFlag(true, forKey: Self.seenFlagKey)
    }
}
