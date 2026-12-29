// SPDX-License-Identifier: GPL-3.0-only
//
//  CleanerSafetyPolicy.swift
//  清理器安全纵深 (T-18): defense-in-depth for the cache
//  cleaner, ported from the 3106 project's CleanerSafetyPolicy
//  (GPL-3.0, QuinnTangO/3106, itself a port of WQManager's
//  safety design):
//  - a 16-entry protected absolute-path blacklist, matched by
//    path components so "/var/db2" can never satisfy a
//    "/var/db" prefix check;
//  - (st_dev, st_ino) identity snapshots taken at scan time
//    and re-validated right before deletion, so a path swapped
//    between scan and clean is never deleted (TOCTOU);
//  - a three-stage confirmation gate bound to one operation
//    identifier (begin → acknowledge scope → authorize), so a
//    UI cannot skip a stage or reuse one operation's
//    confirmation for another.
//
//  The port is adapted, not copied line for line: the upstream
//  bundle-ID entry naming the upstream app itself is replaced
//  with this app's own bundle ID, and the upstream's external
//  helpers (FileEditSafetyPolicy, LaunchServicesStore) are
//  replaced by the local containment check below. The 16
//  protected paths are taken verbatim from the upstream list
//  and reconciled against CacheCleanPolicy's existing
//  safe / cautious / neverTouch tiers: the tiers classify
//  container-relative paths, this policy guards absolute
//  paths — `CacheCleanPolicy.refusalReason` now consults both.

import Darwin
import Foundation

enum CleanerSafetyPolicy {

    // MARK: - Protected absolute paths (16, upstream-verbatim)

    /// Absolute paths the cleaner must never touch, even if a
    /// container-root check somehow passes. Component-prefix
    /// matched. Reconciled entry by entry against the upstream
    /// list (T-18): /var/db, uuidtext, MobileAsset, the mobile
    /// user's own Library/Caches and Library/Safari, the system
    /// data container, the shared system group, and the
    /// internal-daemon container — each in both /var and
    /// /private/var spellings.
    static let protectedAbsolutePaths: [String] = [
        "/var/db",
        "/private/var/db",
        "/var/MobileAsset",
        "/private/var/MobileAsset",
        "/var/db/uuidtext",
        "/private/var/db/uuidtext",
        "/var/mobile/Library/Caches",
        "/private/var/mobile/Library/Caches",
        "/var/mobile/Library/Safari",
        "/private/var/mobile/Library/Safari",
        "/private/var/containers/Data/System",
        "/private/var/containers/Shared/SystemGroup",
        "/private/var/mobile/Containers/Data/InternalDaemon",
        "/var/containers/Data/System",
        "/var/containers/Shared/SystemGroup",
        "/var/mobile/Containers/Data/InternalDaemon",
    ]

    /// Bundle IDs the cleaner must never select or clean: this
    /// app itself plus the system surfaces whose caches are
    /// load-bearing (SpringBoard, Preferences, Phone,
    /// PosterBoard, Photos, WebKit content).
    static let protectedBundleIDs: Set<String> = [
        "com.fafa.lilashift.aurora",
        "com.apple.springboard",
        "com.apple.Preferences",
        "com.apple.mobilephone",
        "com.apple.PosterBoard",
        "com.apple.mobileslideshow",
        "com.apple.WebKit.WebContent",
    ]

    // MARK: - Path checks

    private static func hasComponentPrefix(path: String, prefix: String) -> Bool {
        if path == prefix { return true }
        return path.hasPrefix(prefix + "/")
    }

    /// Normalize with the filesystem's canonical spelling
    /// where possible so "/var" vs "/private/var" aliases
    /// compare correctly.
    private static func canonicalize(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(standardized, &resolved) != nil {
            return String(cString: resolved)
        }
        return standardized
    }

    /// True when the path itself or any descendant-or-self
    /// relation puts it at or below a protected path — checked
    /// by walking the path's own ancestors so a target INSIDE
    /// a protected directory is protected too. Refuses relative
    /// paths, "/" itself, and any "." / ".." component.
    /// Traversal components are checked on the RAW path first:
    /// canonicalizing before the check would resolve them away.
    static func isProtectedSystemPath(_ rawPath: String) -> Bool {
        guard rawPath.hasPrefix("/"), rawPath != "/" else { return true }
        let rawComponents = rawPath.split(separator: "/").map(String.init)
        if rawComponents.isEmpty { return true }
        if rawComponents.contains(".") || rawComponents.contains("..") { return true }

        let path = canonicalize(rawPath)
        for protectedPath in protectedAbsolutePaths
        where hasComponentPrefix(path: path, prefix: protectedPath) {
            return true
        }
        return false
    }

    /// True when the bundle is excluded from cleaning
    /// regardless of state (case-insensitive).
    static func isProtectedBundle(_ bundleID: String) -> Bool {
        protectedBundleIDs.contains(bundleID)
            || protectedBundleIDs.contains { $0.lowercased() == bundleID.lowercased() }
    }

    /// Pure path normalizer for cleaner policy: rejects
    /// empty/non-absolute paths, backslashes, NUL/control
    /// characters, and raw "." / ".." components before mapping
    /// "/var" to "/private/var" and standardizing. Does NOT call
    /// realpath, so it is deterministic for planned (possibly
    /// missing) paths.
    static func normalizedCleanerPath(_ rawPath: String) -> String? {
        guard rawPath.hasPrefix("/"), !rawPath.contains("\\"),
              !rawPath.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return nil }
        let rawSegments = rawPath.components(separatedBy: "/").filter { !$0.isEmpty }
        guard !rawSegments.isEmpty,
              !rawSegments.contains("."),
              !rawSegments.contains("..") else { return nil }
        var mapped = rawPath
        if mapped == "/var" || mapped.hasPrefix("/var/") {
            mapped = "/private" + mapped
        }
        let standardized = (mapped as NSString).standardizingPath
        guard standardized.hasPrefix("/"), standardized != "/" else { return nil }
        return standardized
    }

    /// True only when `path` equals or lies strictly below
    /// `root` in resolved space (both sides resolved through
    /// symlinks). Used for the in-container symlink check.
    static func isPath(_ path: String, containedIn root: String) -> Bool {
        let resolvedPath = (path as NSString).resolvingSymlinksInPath
        let resolvedRoot = (root as NSString).resolvingSymlinksInPath
        return resolvedPath == resolvedRoot
            || resolvedPath.hasPrefix(resolvedRoot + "/")
    }

    // MARK: - Identity snapshots (TOCTOU protection)

    /// A (dev, ino) snapshot of one path at scan time.
    struct FileIdentitySnapshot: Equatable, Codable {
        let device: dev_t
        let inode: ino_t
        let existed: Bool

        /// lstat identity (the entry itself, symlink included).
        static func capture(atPath path: String) -> FileIdentitySnapshot {
            var st = stat()
            if lstat(path, &st) == 0 {
                return FileIdentitySnapshot(device: st.st_dev, inode: st.st_ino,
                                            existed: true)
            }
            return FileIdentitySnapshot(device: 0, inode: 0, existed: false)
        }

        /// stat identity of the resolved target (an in-container
        /// symlink like `Library/Caches` records the directory
        /// it points at).
        static func captureResolved(atPath path: String) -> FileIdentitySnapshot {
            var st = stat()
            if stat(path, &st) == 0 {
                return FileIdentitySnapshot(device: st.st_dev, inode: st.st_ino,
                                            existed: true)
            }
            return FileIdentitySnapshot(device: 0, inode: 0, existed: false)
        }

        func matchesResolvedPath(_ path: String) -> Bool {
            var st = stat()
            let ok = stat(path, &st) == 0
            if !existed { return !ok }
            guard ok else { return false }
            return st.st_dev == device && st.st_ino == inode
        }

        /// Re-stat and compare identity. A path that existed at
        /// scan time must keep the same (dev, ino) to be touched
        /// now; a path missing at scan time must still be
        /// missing — if it appeared, it is treated as changed
        /// and skipped.
        func matchesCurrentPath(_ path: String) -> Bool {
            var st = stat()
            let ok = lstat(path, &st) == 0
            if !existed { return !ok }
            guard ok else { return false }
            return st.st_dev == device && st.st_ino == inode
        }
    }

    // MARK: - Pre-clean target validation

    enum TargetCheckResult: Equatable {
        case allowed
        case rejected(reason: TargetRejectReason)
    }

    enum TargetRejectReason: Equatable {
        case protectedSystemPath
        case protectedBundle
        case symlinkEscapesContainer
        case identityChanged
        case malformedPath
    }

    /// Full pre-clean validation of one absolute target inside
    /// a container root: blacklist first, then a component walk
    /// (lstat, never following symlinks) proving every existing
    /// component below the root resolves inside the root, then
    /// the scan-time identity re-check.
    static func checkTarget(absolutePath: String, containerRoot: String,
                            bundleID: String?,
                            snapshot: FileIdentitySnapshot?) -> TargetCheckResult {
        guard absolutePath.hasPrefix("/"),
              absolutePath.hasPrefix(containerRoot + "/") else {
            return .rejected(reason: .malformedPath)
        }
        if let bundleID, isProtectedBundle(bundleID) {
            return .rejected(reason: .protectedBundle)
        }
        if isProtectedSystemPath(absolutePath) {
            return .rejected(reason: .protectedSystemPath)
        }
        let resolvedRootPath = (containerRoot as NSString).resolvingSymlinksInPath
        let components = absolutePath.split(separator: "/").map(String.init)
        var prefix = ""
        for component in components {
            prefix += "/" + component
            var st = stat()
            if lstat(prefix, &st) != 0 {
                if errno == ENOENT && prefix == absolutePath { continue }
                return .rejected(reason: .malformedPath)
            }
            if (st.st_mode & S_IFMT) == S_IFLNK {
                let resolved = (prefix as NSString).resolvingSymlinksInPath
                let atOrBelowRoot = prefix == containerRoot
                    || prefix.hasPrefix(containerRoot + "/")
                if atOrBelowRoot {
                    if !isPath(resolved, containedIn: containerRoot) {
                        return .rejected(reason: .symlinkEscapesContainer)
                    }
                } else {
                    // Above the root (system path like /var): fine
                    // while it still leads to the container root
                    // in resolved space.
                    if !isPath(resolvedRootPath, containedIn: resolved) {
                        return .rejected(reason: .symlinkEscapesContainer)
                    }
                }
            }
        }
        if let snapshot, !snapshot.matchesCurrentPath(absolutePath) {
            return .rejected(reason: .identityChanged)
        }
        return .allowed
    }

    // MARK: - Three-stage confirmation gate

    /// Cleaning may only run after an explicit scope
    /// acknowledgement followed by authorization, both bound to
    /// the same operation identifier, in order. Out-of-order or
    /// cross-operation calls are rejected, so a UI cannot
    /// accidentally skip the confirmation sheet.
    final class ConfirmationGate {
        enum Stage: Equatable {
            case idle
            case scopeAcknowledged
            case authorized
        }

        private let lock = NSLock()
        private var operationID: String?
        private(set) var stage: Stage = .idle

        /// Stage 1: an operation presents its scope.
        func begin(operationID: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard stage == .idle else { return false }
            self.operationID = operationID
            stage = .scopeAcknowledged
            return true
        }

        /// Stage 2: the user acknowledges that exact scope.
        func acknowledgeScope(operationID: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard stage == .scopeAcknowledged,
                  self.operationID == operationID else { return false }
            stage = .authorized
            return true
        }

        /// Stage 3: execution may proceed only from
        /// `.authorized`, for the same operation.
        func authorize(operationID: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard stage == .authorized,
                  self.operationID == operationID else { return false }
            return true
        }

        func finish(operationID: String) {
            lock.lock(); defer { lock.unlock() }
            guard self.operationID == operationID else { return }
            self.operationID = nil
            stage = .idle
        }

        func cancel() {
            lock.lock(); defer { lock.unlock() }
            self.operationID = nil
            stage = .idle
        }
    }
}
