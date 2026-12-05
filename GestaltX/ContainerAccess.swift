// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The single engine through which the app reaches files outside its
/// own container (ModuleBoundaryTests: only this engine may touch the
/// worse_query primitive). Paths inside the app container or one of
/// its App Group containers are served directly. Anything else goes
/// through a worse_query lease obtained by `GXCustomizationAccess`,
/// the same acquisition upstream GestaltX performs for the
/// MobileGestalt cache: each usable App Group is tried until one
/// grants the lease, and the handle is held until `releaseAccess`
/// balances the grant. Leases are reference-counted per path, so a
/// capability probe can never release a lease another caller holds.
/// When no group grants a lease the request fails closed with the
/// true reason.
enum ContainerAccess {
    struct GrantResult {
        let granted: Bool
        let handle: Int64
        let error: String?
    }

    private static let leaseLock = NSLock()
    private static var leases: [String: (handle: Int64, count: Int)] = [:]

    static func grantAccess(path: String, requireWrite: Bool = false) -> GrantResult {
        guard let canonical = canonicalPath(path) else {
            return GrantResult(granted: false, handle: -1,
                               error: "This path is outside the app's permitted storage.")
        }
        // Fast path: the path is already inside the app's own storage,
        // so no lease is needed and the file state decides.
        if isInSandbox(canonical) {
            let manager = FileManager.default
            let available = requireWrite ? manager.isWritableFile(atPath: canonical) : manager.isReadableFile(atPath: canonical)
            return GrantResult(granted: available, handle: available ? 0 : -1,
                               error: available ? nil : "The app does not have access to this file.")
        }
        // A lease already held for this path is shared, never doubled.
        leaseLock.lock()
        if var lease = leases[canonical] {
            lease.count += 1
            leases[canonical] = lease
            leaseLock.unlock()
            return GrantResult(granted: true, handle: lease.handle, error: nil)
        }
        leaseLock.unlock()
        // Upstream order: the path itself first, then its parent
        // directory (upstream takes the MobileGestalt grant on the
        // Caches directory, not on the plist file itself).
        var handle = GXCustomizationAccess.acquirePath(canonical)
        if handle < 0 {
            let parent = (canonical as NSString).deletingLastPathComponent
            if parent != canonical { handle = GXCustomizationAccess.acquirePath(parent) }
        }
        guard handle >= 0 else {
            return GrantResult(granted: false, handle: -1,
                               error: "The app does not have access to this file.")
        }
        leaseLock.lock()
        leases[canonical] = (handle: handle, count: 1)
        leaseLock.unlock()
        return GrantResult(granted: true, handle: handle, error: nil)
    }

    static func hasActiveAccess(path: String) -> Bool {
        guard let canonical = canonicalPath(path) else { return false }
        if isInSandbox(canonical) { return true }
        leaseLock.lock()
        defer { leaseLock.unlock() }
        return leases[canonical] != nil
    }

    static func releaseAccess(path: String) {
        guard let canonical = canonicalPath(path) else { return }
        leaseLock.lock()
        guard var lease = leases[canonical] else { leaseLock.unlock(); return }
        lease.count -= 1
        if lease.count > 0 {
            leases[canonical] = lease
            leaseLock.unlock()
            return
        }
        leases.removeValue(forKey: canonical)
        leaseLock.unlock()
        GXCustomizationAccess.releaseHandle(lease.handle)
    }

    private static func canonicalPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func isInSandbox(_ canonical: String) -> Bool {
        let manager = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let groups = GXEntitlementsReader.usableAppGroups().compactMap {
            manager.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
        return ([home] + groups).contains { root in
            let allowed = root.resolvingSymlinksInPath().standardizedFileURL.path
            return canonical == allowed || canonical.hasPrefix(allowed + "/")
        }
    }
}
