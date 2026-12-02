import Foundation
import ServiceManagement

/// Launch at login.
///
/// 1.2 uses `SMAppService.mainApp`, which macOS 13 introduced: the system owns the
/// record, so moving the app no longer leaves a stale launch agent behind pointing
/// at an old path. Older installs still have `local.icefall.app.login.plist`, which
/// is migrated on first launch — and kept as a fallback if the app lives somewhere
/// the system refuses to register (a download folder, typically).
enum LoginItem {

    static var legacyLabel: String { "local.icefall.app.login" }

    static var legacyPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(legacyLabel).plist")
    }

    static var isEnabled: Bool {
        if SMAppService.mainApp.status == .enabled { return true }
        return FileManager.default.fileExists(atPath: legacyPlistURL.path)
    }

    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
            removeLegacyPlist()
        } else {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            removeLegacyPlist()
        }
    }

    /// Brings a 1.0/1.1 install onto SMAppService, without silently turning the
    /// feature off if the system will not register this location.
    static func migrateIfNeeded() {
        let hasLegacy = FileManager.default.fileExists(atPath: legacyPlistURL.path)
        guard hasLegacy, SMAppService.mainApp.status != .enabled else { return }
        do {
            try SMAppService.mainApp.register()
            removeLegacyPlist()
        } catch {
            NSLog("Icefall: could not migrate the launch agent to SMAppService (%@); keeping the agent", "\(error)")
        }
    }

    private static func removeLegacyPlist() {
        guard FileManager.default.fileExists(atPath: legacyPlistURL.path) else { return }
        try? FileManager.default.removeItem(at: legacyPlistURL)
    }
}
