// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The product never requests elevated access. Files outside the app
/// container are handled by the existing system document pickers.
enum ContainerAccess {
    struct GrantResult {
        let granted: Bool
        let handle: Int64
        let error: String?
    }

    static func grantAccess(path: String, requireWrite: Bool = false) -> GrantResult {
        guard let canonical = sandboxPath(path) else {
            return GrantResult(granted: false, handle: -1,
                               error: "This path is outside the app's permitted storage.")
        }
        let manager = FileManager.default
        let available = requireWrite ? manager.isWritableFile(atPath: canonical) : manager.isReadableFile(atPath: canonical)
        return GrantResult(granted: available, handle: available ? 0 : -1,
                           error: available ? nil : "The app does not have access to this file.")
    }

    static func hasActiveAccess(path: String) -> Bool { grantAccess(path: path).granted }

    static func releaseAccess(path: String) {
        // No token or elevated access was obtained.
    }

    private static func sandboxPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let manager = FileManager.default
        let target = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let groups = GXEntitlementsReader.usableAppGroups().compactMap {
            manager.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
        return ([home] + groups).contains { root in
            let allowed = root.resolvingSymlinksInPath().standardizedFileURL.path
            return target == allowed || target.hasPrefix(allowed + "/")
        } ? target : nil
    }
}
