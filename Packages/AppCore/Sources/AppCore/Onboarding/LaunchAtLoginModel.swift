import Foundation
import Observation

public enum LoginItemStatus: Equatable, Sendable {
    case disabled
    case enabled
    /// Registered, but the user still has to allow it in System Settings → Login Items.
    case requiresApproval
}

/// Registers the app as a login item. The app wraps `SMAppService.mainApp`; tests use a fake.
@MainActor
public protocol LoginItemControlling: AnyObject {
    var status: LoginItemStatus { get }
    func setEnabled(_ enabled: Bool) throws
}

/// Launch-at-login switch. Off until the user turns it on: nothing is registered at first launch.
@MainActor
@Observable
public final class LaunchAtLoginModel {
    public private(set) var status: LoginItemStatus
    public private(set) var errorMessage: String?

    @ObservationIgnored private let controller: any LoginItemControlling

    public init(controller: any LoginItemControlling) {
        self.controller = controller
        status = controller.status
    }

    public var isOn: Bool { status != .disabled }
    public var needsApproval: Bool { status == .requiresApproval }

    /// Applies the switch; on failure the switch snaps back to the real state and the reason is kept.
    public func setOn(_ on: Bool) {
        do {
            try controller.setEnabled(on)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        status = controller.status
    }

    /// Re-reads the system state (the user may have changed it in System Settings).
    public func refresh() {
        status = controller.status
    }
}
