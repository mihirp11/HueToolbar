import Foundation
import ServiceManagement

/// Manages whether the app launches automatically at login (System Settings →
/// General → Login Items). Backed by SMAppService (macOS 13+).
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Only meaningful for the bundled .app — SMAppService can't register a loose binary.
    static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("LoginItem: failed to set enabled=\(enabled): \(error)")
            return false
        }
    }
}
