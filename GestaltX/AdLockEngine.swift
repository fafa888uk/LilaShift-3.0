// SPDX-License-Identifier: GPL-3.0-only
//
//  AdLockEngine.swift
//  开屏广告缓存精准锁死：锁定 / 恢复引擎（写半边）。
//
//  Ported from Kianuni/Erosion-CN (GPL-3.0), file
//  Erosion/Tweaks/CacheCleaner/AdCacheBlockerView.swift (v1.0.11):
//  the directory sentinel lock (purge + 0-byte 0444 placeholder
//  `.erosion_adlock` + directory 0555), the config-file lock
//  (legal empty JSON/Plist payload + 0444), the restore path and
//  the never-touch safety list are upstream's design, adapted to
//  LilaShift's own container lease (`GXCustomizationAccess`)
//  instead of upstream's `wq` calls. See
//  Licenses/ThirdPartyNotices.txt §5.
//
//  This engine is deliberately separate from the W6 cross-app
//  browser types: the browser is read-only by design and by test
//  (ModuleBoundaryTests). AdLock is a user-confirmed write
//  feature that only shares the lease channel. Every lock and
//  unlock verifies by reading the result back (lstat mode +
//  placeholder presence); a failed verification is reported as a
//  failure with the real reason — never as success.
//
//  Capability: the lease channel is the worse_query mechanism,
//  blocked from iOS 27.3 beta 2 (build 24C5049d). Callers must
//  gate on `VersionSentinel` before offering any action; on a
//  blocked build this engine's lease simply cannot be acquired
//  and every operation reports that honestly.

import Darwin
import Foundation

/// The outcome of one lock / unlock operation, verified by
/// read-back. `detail` is user-facing: on failure it names the
/// step and the system reason.
struct AdLockOutcome: Equatable, Sendable {
    let succeeded: Bool
    let detail: String
}

/// Read-back state of one table target inside a container.
struct AdLockTargetStatus: Equatable, Sendable {
    let exists: Bool
    let isDirectory: Bool
    /// POSIX permission bits (0o777 mask), 0 when absent.
    let mode: Int
    /// Directory: mode 0555 with the placeholder present.
    /// File: no write bits set.
    let isLocked: Bool
    let byteCount: Int64
    /// The container could not be opened at all (no lease).
    let reachable: Bool
}

/// Hard safety gates for any AdLock write, ported from
/// Erosion-CN's `neverTouchOrDescend` list and
/// `canSafelyModifyPermissions` policy: never touch launch
/// snapshots, WebKit, cookies, preferences, downloads or
/// databases; never follow symlinks; only `mobile`-owned
/// targets inside the given container root.
enum AdLockSafety {
    static let neverTouchOrDescend: Set<String> = [
        "splashboard", "webkit", "fscacheddata",
        "com.apple.nsurlsessiond", "cookies", "httpstorages",
        "preferences", "saved application state", "cloudkit",
        "snapshots", "flutter_assets", "downloads", "download",
        "uploads", "upload", "preload", "shaders", "shadercache",
        "metadata", "payload", "avatars", "database", "databases",
    ]

    /// Returns `nil` when the target may be modified, or the
    /// refusal reason. Must be called with the target reachable
    /// (inside the caller's lease / direct-access scope).
    static func refusalReason(containerRoot: URL, relativePath: String) -> String? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else {
            return L("Invalid target path.")
        }
        let components = relativePath.split(separator: "/").map(String.init)
        guard !components.isEmpty, !components.contains(".."), !components.contains(".") else {
            return L("Invalid target path.")
        }
        for component in components
        where neverTouchOrDescend.contains(component.lowercased()) {
            return String(format: L("Protected path component: %@"), component)
        }
        let rootPath = containerRoot.standardizedFileURL.path
        let target = containerRoot.appendingPathComponent(relativePath)
        let targetPath = target.standardizedFileURL.path
        guard targetPath.hasPrefix(rootPath + "/") else {
            return L("Target escapes the app container.")
        }
        // Resolved-path gate (60000009, F-07; upstream Erosion's
        // canSafelyModifyPermissions): the prefix check above runs
        // on the UNRESOLVED path, so a middle component that is a
        // symlink into a system area passed it while lock/purge
        // would have followed the link out of the container. The
        // resolved target must stay inside the resolved container
        // root, inside one of the two app-container families, and
        // outside the system zones upstream refuses outright.
        let resolvedRoot = containerRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedTarget = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedTarget.hasPrefix(resolvedRoot + "/") else {
            return L("Target resolves outside the app container; refused.")
        }
        let bareResolved = resolvedTarget.hasPrefix("/private/")
            ? String(resolvedTarget.dropFirst("/private".count)) : resolvedTarget
        for zone in ["/var/containers/Shared/SystemGroup",
                     "/var/containers/Bundle",
                     "/System", "/usr"] {
            if bareResolved == zone || bareResolved.hasPrefix(zone + "/") {
                return L("Target is inside a system area; refused.")
            }
        }
        for component in bareResolved.split(separator: "/").map(String.init)
        where ["InternalDaemon", "PluginKitPlugin"].contains(component) {
            return String(format: L("Protected path component: %@"), component)
        }
        let allowedFamilies = ["/var/mobile/Containers/Data/Application/",
                               "/var/mobile/Containers/Shared/AppGroup/",
                               "/private/var/mobile/Containers/Data/Application/",
                               "/private/var/mobile/Containers/Shared/AppGroup/"]
        guard allowedFamilies.contains(where: { resolvedTarget.hasPrefix($0) }) else {
            return L("Target is not inside an app data or AppGroup container; refused.")
        }
        var info = stat()
        guard lstat(targetPath, &info) == 0 else {
            return L("Target does not exist.")
        }
        if (info.st_mode & S_IFMT) == S_IFLNK {
            return L("Target is a symbolic link; refused.")
        }
        // Owner must be the mobile user (uid 501 on iOS, resolved
        // by name when the password database is readable).
        if let pw = getpwuid(info.st_uid) {
            let owner = String(cString: pw.pointee.pw_name)
            guard owner == "mobile" else {
                return String(format: L("Target is owned by %@, not mobile; refused."), owner)
            }
        } else {
            guard info.st_uid == 501 else {
                return L("Target is not owned by the mobile user; refused.")
            }
        }
        return nil
    }
}

enum AdLockEngine {
    /// Upstream's placeholder name, kept verbatim so lock state
    /// is mutually recognisable between the two apps.
    static let placeholderName = ".erosion_adlock"

    // MARK: - Access scope

    /// Runs `body` with the container reachable: directly when
    /// the path is already writable (own container), otherwise
    /// inside a `GXCustomizationAccess` lease. Returns nil when
    /// no access could be obtained at all.
    private static func withAccess<T>(containerRoot: URL, _ body: () -> T) -> T? {
        if FileManager.default.isWritableFile(atPath: containerRoot.path) {
            return body()
        }
        var result: T?
        let leased = GXCustomizationAccess.withLease(for: containerRoot.path) {
            result = body()
        }
        guard leased else { return nil }
        return result
    }

    // MARK: - Status (read-back)

    static func status(containerRoot: URL, relativePath: String) -> AdLockTargetStatus {
        let found = withAccess(containerRoot: containerRoot) { () -> AdLockTargetStatus in
            let target = containerRoot.appendingPathComponent(relativePath)
            var info = stat()
            guard lstat(target.path, &info) == 0 else {
                return AdLockTargetStatus(exists: false, isDirectory: false, mode: 0,
                                          isLocked: false, byteCount: 0, reachable: true)
            }
            let isDir = (info.st_mode & S_IFMT) == S_IFDIR
            let mode = Int(info.st_mode & 0o777)
            var locked = false
            var bytes: Int64 = 0
            if isDir {
                let placeholder = target.appendingPathComponent(placeholderName)
                var phInfo = stat()
                let hasPlaceholder = lstat(placeholder.path, &phInfo) == 0
                locked = (mode == 0o555) && hasPlaceholder
                bytes = W6FileBrowser.measureDirectory(target).byteCount
            } else {
                locked = (mode & 0o222) == 0
                bytes = Int64(info.st_size)
            }
            return AdLockTargetStatus(exists: true, isDirectory: isDir, mode: mode,
                                      isLocked: locked, byteCount: bytes, reachable: true)
        }
        return found ?? AdLockTargetStatus(exists: false, isDirectory: false, mode: 0,
                                           isLocked: false, byteCount: 0, reachable: false)
    }

    // MARK: - Lock

    static func lock(containerRoot: URL, relativePath: String) -> AdLockOutcome {
        let outcome = withAccess(containerRoot: containerRoot) { () -> AdLockOutcome in
            if let refusal = AdLockSafety.refusalReason(containerRoot: containerRoot,
                                                        relativePath: relativePath) {
                return AdLockOutcome(succeeded: false, detail: refusal)
            }
            let target = containerRoot.appendingPathComponent(relativePath)
            var info = stat()
            guard lstat(target.path, &info) == 0 else {
                return AdLockOutcome(succeeded: false, detail: L("Target does not exist."))
            }
            if (info.st_mode & S_IFMT) == S_IFDIR {
                return lockDirectory(target)
            }
            return lockFile(target)
        }
        return outcome ?? AdLockOutcome(
            succeeded: false,
            detail: L("The app container could not be opened; the access channel is unavailable on this device or iOS version."))
    }

    private static func lockDirectory(_ target: URL) -> AdLockOutcome {
        let path = target.path
        guard chmod(path, 0o755) == 0 else { return failure("chmod 0755", path) }
        if let problem = purgeContents(of: target) {
            return AdLockOutcome(succeeded: false, detail: problem)
        }
        let placeholder = target.appendingPathComponent(placeholderName)
        let fd = open(placeholder.path, O_WRONLY | O_CREAT | O_TRUNC, 0o444)
        guard fd >= 0 else { return failure("create placeholder", placeholder.path) }
        close(fd)
        guard chmod(placeholder.path, 0o444) == 0 else {
            return failure("chmod 0444 placeholder", placeholder.path)
        }
        guard chmod(path, 0o555) == 0 else { return failure("chmod 0555", path) }
        // Read-back verification: mode must really be 0555 and
        // the placeholder must really be there, 0444, empty.
        var dirInfo = stat()
        var phInfo = stat()
        guard lstat(path, &dirInfo) == 0, Int(dirInfo.st_mode & 0o777) == 0o555 else {
            return AdLockOutcome(succeeded: false,
                                 detail: L("Lock verification failed: the directory mode did not read back as 0555."))
        }
        guard lstat(placeholder.path, &phInfo) == 0,
              Int(phInfo.st_mode & 0o777) == 0o444, phInfo.st_size == 0 else {
            return AdLockOutcome(succeeded: false,
                                 detail: L("Lock verification failed: the placeholder did not read back as an empty 0444 file."))
        }
        return AdLockOutcome(succeeded: true,
                             detail: L("Locked: contents cleared, placeholder in place, directory read back as 0555."))
    }

    private static func lockFile(_ target: URL) -> AdLockOutcome {
        let path = target.path
        guard chmod(path, 0o644) == 0 else { return failure("chmod 0644", path) }
        let payload = emptyPayload(for: target)
        // In-place write through an O_NOFOLLOW descriptor with a
        // full fsync (60000009, F-21; upstream Erosion's shape):
        // the old Data.write had a check-to-write window in which
        // the target could be swapped for a symlink, and its
        // "fsync" opened a second descriptor after the fact. The
        // read-back below now also compares the bytes, not just
        // the mode and parseability.
        let fd = open(path, O_WRONLY | O_TRUNC | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return failure("open for payload write", path) }
        var writeFailed = false
        payload.withUnsafeBytes { raw in
            var remaining = raw.count
            var base = raw.baseAddress
            while remaining > 0 {
                let n = Darwin.write(fd, base, remaining)
                if n < 0 {
                    if errno == EINTR { continue }
                    writeFailed = true
                    break
                }
                remaining -= n
                base = base?.advanced(by: n)
            }
        }
        if !writeFailed {
            if fcntl(fd, F_FULLFSYNC) != 0 { fsync(fd) }
        }
        close(fd)
        if writeFailed {
            return AdLockOutcome(succeeded: false,
                                 detail: String(format: L("Writing the empty payload failed: %@"),
                                                String(cString: strerror(errno))))
        }
        guard chmod(path, 0o444) == 0 else { return failure("chmod 0444", path) }
        var info = stat()
        guard lstat(path, &info) == 0, Int(info.st_mode & 0o777) == 0o444 else {
            return AdLockOutcome(succeeded: false,
                                 detail: L("Lock verification failed: the file mode did not read back as 0444."))
        }
        guard let readBack = try? Data(contentsOf: target), readBack == payload else {
            return AdLockOutcome(succeeded: false,
                                 detail: L("Lock verification failed: the file contents did not read back as the empty payload."))
        }
        // The emptied payload must stay parseable for its format.
        let ext = target.pathExtension.lowercased()
        if ext == "json" || ext == "plist" {
            guard let data = try? Data(contentsOf: target),
                  (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) != nil
                    || (try? JSONSerialization.jsonObject(with: data)) != nil else {
                return AdLockOutcome(succeeded: false,
                                     detail: L("Lock verification failed: the emptied file no longer parses."))
            }
        }
        return AdLockOutcome(succeeded: true,
                             detail: L("Locked: file emptied to a legal payload and read back as 0444."))
    }

    /// Legal empty payload for a config file: `{}` for JSON, an
    /// empty-dictionary XML plist for plist, zero bytes otherwise
    /// (upstream's rule).
    static func emptyPayload(for url: URL) -> Data {
        switch url.pathExtension.lowercased() {
        case "json":
            return Data("{}".utf8)
        case "plist":
            return (try? PropertyListSerialization.data(
                fromPropertyList: [String: Any](), format: .xml, options: 0)) ?? Data()
        default:
            return Data()
        }
    }

    // MARK: - Unlock (restore)

    static func unlock(containerRoot: URL, relativePath: String) -> AdLockOutcome {
        let outcome = withAccess(containerRoot: containerRoot) { () -> AdLockOutcome in
            if let refusal = AdLockSafety.refusalReason(containerRoot: containerRoot,
                                                        relativePath: relativePath) {
                return AdLockOutcome(succeeded: false, detail: refusal)
            }
            let target = containerRoot.appendingPathComponent(relativePath)
            var info = stat()
            guard lstat(target.path, &info) == 0 else {
                return AdLockOutcome(succeeded: false, detail: L("Target does not exist."))
            }
            if (info.st_mode & S_IFMT) == S_IFDIR {
                return unlockDirectory(target)
            }
            guard chmod(target.path, 0o644) == 0 else {
                return failure("chmod 0644", target.path)
            }
            var back = stat()
            guard lstat(target.path, &back) == 0, Int(back.st_mode & 0o777) == 0o644 else {
                return AdLockOutcome(succeeded: false,
                                     detail: L("Restore verification failed: the file mode did not read back as 0644."))
            }
            return AdLockOutcome(succeeded: true,
                                 detail: L("Restored: file read back as 0644. Its previous contents are not restored; the app rebuilds its own ad config."))
        }
        return outcome ?? AdLockOutcome(
            succeeded: false,
            detail: L("The app container could not be opened, so the restore could not run. The target stays locked; restore also needs this access channel."))
    }

    private static func unlockDirectory(_ target: URL) -> AdLockOutcome {
        let path = target.path
        guard chmod(path, 0o755) == 0 else { return failure("chmod 0755", path) }
        let placeholder = target.appendingPathComponent(placeholderName)
        var phInfo = stat()
        if lstat(placeholder.path, &phInfo) == 0 {
            _ = chmod(placeholder.path, 0o644)
            guard unlink(placeholder.path) == 0 else {
                return failure("remove placeholder", placeholder.path)
            }
        }
        var back = stat()
        guard lstat(path, &back) == 0, Int(back.st_mode & 0o777) == 0o755 else {
            return AdLockOutcome(succeeded: false,
                                 detail: L("Restore verification failed: the directory mode did not read back as 0755."))
        }
        guard lstat(placeholder.path, &phInfo) != 0 else {
            return AdLockOutcome(succeeded: false,
                                 detail: L("Restore verification failed: the placeholder is still present."))
        }
        return AdLockOutcome(succeeded: true,
                             detail: L("Restored: directory read back as 0755 and the placeholder is gone."))
    }

    // MARK: - Purge (POSIX, never follows symlinks)

    /// Recursively empties a directory without following
    /// symlinks (upstream's `purgeDirectoryContentsSafely`).
    /// Returns a failure description, or nil on success.
    private static func purgeContents(of directory: URL) -> String? {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            return String(format: L("Listing the directory failed: %@"),
                          error.localizedDescription)
        }
        for name in names {
            let child = directory.appendingPathComponent(name)
            var info = stat()
            guard lstat(child.path, &info) == 0 else { continue }
            if (info.st_mode & S_IFMT) == S_IFLNK {
                // A symlink is unlinked as-is (60000009, F-06):
                // chmod() follows the link and would rewrite the
                // permissions of a file OUTSIDE the container the
                // link points at. Upstream's purge only unlinks
                // non-directory children; the engine header's
                // "never follows symlinks" is now true here too.
                guard unlink(child.path) == 0 else {
                    return failure("unlink", child.path).detail
                }
            } else if (info.st_mode & S_IFMT) == S_IFDIR {
                _ = chmod(child.path, 0o755)
                if let problem = purgeContents(of: child) { return problem }
                guard rmdir(child.path) == 0 else {
                    return failure("rmdir", child.path).detail
                }
            } else {
                _ = chmod(child.path, 0o644)
                guard unlink(child.path) == 0 else {
                    return failure("unlink", child.path).detail
                }
            }
        }
        return nil
    }

    private static func failure(_ step: String, _ path: String) -> AdLockOutcome {
        let reason = String(cString: strerror(errno))
        return AdLockOutcome(
            succeeded: false,
            detail: String(format: L("Step %@ failed on %@: %@"), step, path, reason))
    }
}
