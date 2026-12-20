import Foundation
import ServiceManagement

final class StartAtLogin {
    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    func set(_ enabled: Bool) throws {
        if enabled {
            if !isEnabled {
                try SMAppService.mainApp.register()
            }
            if requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            }
        } else if isEnabled || requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }
}
