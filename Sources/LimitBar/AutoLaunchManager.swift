import Foundation
import ServiceManagement

enum AutoLaunchManager {
    static func enable() {
        let service = SMAppService.mainApp
        let defaults = UserDefaults.standard

        do {
            if service.status != .enabled, service.status != .requiresApproval {
                try service.register()
            }
            defaults.set(statusName(service.status), forKey: "autoLaunchStatus")
            defaults.removeObject(forKey: "autoLaunchError")
        } catch {
            defaults.set(statusName(service.status), forKey: "autoLaunchStatus")
            defaults.set(error.localizedDescription, forKey: "autoLaunchError")
        }
    }

    private static func statusName(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered:
            "notRegistered"
        case .enabled:
            "enabled"
        case .requiresApproval:
            "requiresApproval"
        case .notFound:
            "notFound"
        @unknown default:
            "unknown"
        }
    }
}
