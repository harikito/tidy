import ServiceManagement
import AppCore

/// `SMAppService.mainApp` behind the AppCore protocol. Nothing is registered until the user flips the switch.
@MainActor
final class SMAppServiceLoginItem: LoginItemControlling {
    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        default: return .disabled
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
