// SPDX-License-Identifier: GPL-3.0-only
//
//  CacheCleanEngine.swift
//  缓存真清理引擎：跨应用缓存分档清理 + 崩溃日志清理，
//  全部结果回读校验。
//
//  Design reference: WQ Files by kolbicz (GPL-3.0,
//  https://github.com/kolbicz/WQFiles), whose Cache Cleaner
//  established this shape on iOS 26/27 over the same access
//  channels: per-app measurement of `Library/Caches` + `tmp`,
//  per-app cleaning with a freed-space report, and crash-log
//  clearing. No WQ Files code is copied; this engine is
//  LilaShift's own implementation over its existing container
//  lease (`GXCustomizationAccess`), written for the tiered
//  policy below. See Licenses/ThirdPartyNotices.txt §6b.
//
//  Tier policy (hard rules, not UI hints):
//  - Safe tier: the contents of an app container's
//    `Library/Caches` and `tmp`. Cleanable directly.
//  - Cautious tier: any other folder inside a container. The
//    engine can measure it, but cleaning requires the caller
//    to pass the path explicitly per item (the page asks for
//    a separate confirmation per item).
//  - Never-touch tier: Spotlight indexes, Keychain, CloudKit,
//    cookies / HTTP storage, preferences, databases and the
//    system container (`/var/containers/Data/System`). These
//    are refused in code — `refusalReason` — and no caller can
//    override that; there is deliberately no API that cleans
//    them.
//
//  Every clean measures before and after inside the same
//  lease and reports the read-back difference as the freed
//  amount. A target that cannot be re-measured is reported as
//  a failure with the real reason — never as freed space.
//
//  Capability: the lease is the worse_query / token channel
//  family. From iOS 27.3 beta 2 the primary channel is
//  blocked; only the fallback remains and it is NOT verified
//  on 27.3 from LilaShift's side. `capability(osBuild:)`
//  therefore reports `.experimental` there instead of the
//  hard gate AdLock uses: operations still run, the page
//  labels the state plainly, and read-back decides what is
//  reported. On iOS 27.0–27.2.1 the capability is `.full`.

import Darwin
import Foundation

/// Cleaning tier of one container-relative path.
enum CacheCleanTier: Equatable, Sendable {
    case safe
    case cautious
    case neverTouch
}

/// Capability of the cache cleaner on this device, derived
/// from the one sentinel predicate so surfaces cannot drift.
enum CacheCleanCapability: Equatable, Sendable {
    /// iOS 27.0–27.2.1 (sentinel-supported builds): normal use.
    case full
    /// Sentinel-gated builds (iOS 27.3 beta 2 and later, or an
    /// unreadable build): fallback channel only, unverified.
    /// The associated value is the sentinel's range description
    /// for display.
    case experimental(String)

    var isExperimental: Bool {
        if case .experimental = self { return true }
        return false
    }
}

/// Read-back result of cleaning one target (an app's cache
/// roots, one cautious folder, or the crash-log directory).
struct CacheCleanResult: Equatable, Sendable {
    /// The container (or directory) could not be opened at all.
    let reachable: Bool
    /// Bytes measured before cleaning; 0 when unreachable.
    let bytesBefore: Int64
    /// Bytes measured after cleaning by read-back; nil when the
    /// read-back itself failed (then nothing is claimed freed).
    let bytesAfter: Int64?
    /// Per-item failure descriptions (step + system reason).
    let failures: [String]

    /// Freed bytes proven by read-back. Zero unless both
    /// measurements exist.
    var freedBytes: Int64 {
        guard let bytesAfter else { return 0 }
        return max(0, bytesBefore - bytesAfter)
    }

    var succeeded: Bool {
        reachable && bytesAfter != nil && failures.isEmpty
    }
}

/// Hard safety policy for the cache cleaner. The never-touch
/// list is enforced here, in the engine, so no page or future
/// caller can offer these targets for deletion.
enum CacheCleanPolicy {
    /// Container-relative roots in the safe tier.
    static let safeRoots: [String] = ["Library/Caches", "tmp"]

    /// Path components that are never cleaned, at any depth:
    /// search indexes, credentials, sync databases, web
    /// storage, preferences and database stores. Deleting
    /// these loses logins or synced data — that is not cache
    /// cleaning.
    static let neverTouchComponents: Set<String> = [
        "spotlight", "keychain", "keychains", "cloudkit",
        "cookies", "httpstorages", "preferences",
        "saved application state", "database", "databases",
        "splashboard", "metadata", "com.apple.nsurlsessiond",
        "webkit",
        // Media stores (WQFiles v0.9.94 media protection):
        // camera rolls and the media library database are
        // user data, not cache. Photo deletion belongs to the
        // Photos library, which also keeps thumbnails in sync;
        // deleting these directories directly would orphan
        // thumbnails and lose originals.
        "dcim", "photodata", "itunes_control",
    ]

    /// Selectable minimum-size thresholds (in MB) for the
    /// storage-analysis list (WQFiles v0.9.95): an app whose
    /// measured cleanable total is below the selected
    /// threshold is hidden from the list, and a hidden app is
    /// never offered a Clean action — small apps cannot be
    /// wiped by accident and the list stays focused on the
    /// apps that actually hold space. 0 disables the filter.
    static let minimumSizeOptionsMB: [Int64] = [0, 1, 10, 50, 100, 500]

    static func passesMinimumSize(totalBytes: Int64, minimumMB: Int64) -> Bool {
        minimumMB <= 0 || totalBytes >= minimumMB * 1024 * 1024
    }

    /// Absolute prefixes outside any app container that are
    /// refused outright: the system data container is
    /// root-owned and is where most of Settings' "System Data"
    /// lives; no lease makes deleting it safe or possible.
    static let systemContainerPrefixes: [String] = [
        "/var/containers/Data/System",
        "/private/var/containers/Data/System",
    ]

    /// The tier of a container-relative path.
    static func tier(forRelativePath relativePath: String) -> CacheCleanTier {
        let components = relativePath.split(separator: "/").map { $0.lowercased() }
        for component in components where neverTouchComponents.contains(component) {
            return .neverTouch
        }
        for root in safeRoots where relativePath == root || relativePath.hasPrefix(root + "/") {
            return .safe
        }
        return .cautious
    }

    /// Returns `nil` when cleaning `relativePath` inside
    /// `containerRoot` may proceed, or the refusal reason.
    /// Never-touch refusals cannot be overridden by callers.
    static func refusalReason(containerRoot: URL, relativePath: String) -> String? {
        let rootPath = containerRoot.standardizedFileURL.path
        for prefix in systemContainerPrefixes where rootPath == prefix || rootPath.hasPrefix(prefix + "/") {
            return L("The system data container is never cleaned.")
        }
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else {
            return L("Invalid target path.")
        }
        let rawComponents = relativePath.split(separator: "/").map(String.init)
        guard !rawComponents.isEmpty, !rawComponents.contains(".."), !rawComponents.contains(".") else {
            return L("Invalid target path.")
        }
        if tier(forRelativePath: relativePath) == .neverTouch {
            let bad = rawComponents.first {
                neverTouchComponents.contains($0.lowercased())
            } ?? relativePath
            return String(format: L("Protected path component: %@"), bad)
        }
        let targetPath = containerRoot.appendingPathComponent(relativePath)
            .standardizedFileURL.path
        guard targetPath.hasPrefix(rootPath + "/") else {
            return L("Target escapes the app container.")
        }
        // T-18: the 16-entry protected absolute-path blacklist
        // (CleanerSafetyPolicy) guards the resolved absolute
        // target on top of the relative tier classification —
        // the two lists are reconciled, neither replaces the
        // other.
        if CleanerSafetyPolicy.isProtectedSystemPath(targetPath) {
            return L("The target is on the protected system path list.")
        }
        return nil
    }

    /// Captures the (dev, ino) identity of a clean target at
    /// scan time. Callers keep the snapshot and hand it back
    /// at clean time; the engine re-validates it immediately
    /// before deleting (T-18 TOCTOU protection).
    static func identitySnapshot(containerRoot: URL, relativePath: String)
        -> CleanerSafetyPolicy.FileIdentitySnapshot {
        CleanerSafetyPolicy.FileIdentitySnapshot.captureResolved(
            atPath: containerRoot.appendingPathComponent(relativePath).path)
    }
}

enum CacheCleanEngine {
    /// Crash-log locations covered by the cleaner. Only the
    /// mobile CrashReporter directory has a stable path; the
    /// osanalytics system-group store has no stable path and
    /// sits inside the never-touch system container, so it is
    /// deliberately not listed — the page says logs are
    /// covered only where this path is reachable.
    static let crashLogPaths: [String] = [
        "/var/mobile/Library/Logs/CrashReporter",
    ]

    /// The whole mobile log directory (checklist item 176,
    /// Samae CleanerStore reconciliation, 2026-12-26): Samae's
    /// cleaner also clears `/private/var/mobile/Library/Logs`
    /// itself, not only the CrashReporter subfolder. The purge
    /// still honours the never-touch component list inside it.
    static let systemLogPaths: [String] = [
        "/private/var/mobile/Library/Logs",
    ]

    /// One measured non-app container (app-extension or shared
    /// group container), checklist item 176/178 reconciliation.
    struct OtherContainer: Equatable, Sendable {
        /// Display identity: container class + metadata
        /// identifier (directory name when unidentifiable).
        let identifier: String
        let path: String
        let caches: Int64
        let tmp: Int64
        var total: Int64 { caches + tmp }
    }

    /// Container classes beyond Data/Application that Samae's
    /// CleanerStore scans and this engine previously did not:
    /// PluginKitPlugin (app extensions) and Shared/AppGroup.
    static let otherContainerRoots: [(kind: String, root: String)] = [
        ("PluginKitPlugin", "/private/var/mobile/Containers/Data/PluginKitPlugin"),
        ("AppGroup", "/private/var/mobile/Containers/Shared/AppGroup"),
    ]

    /// Samae does not report containers under 64 KB; the same
    /// floor keeps the list free of empty-container noise.
    static let otherContainerReportFloor: Int64 = 64 * 1024

    /// Scans the other container classes, measuring the same
    /// safe-tier roots (`Library/Caches`, `tmp`) per container.
    /// Unreachable roots contribute nothing; containers under
    /// the report floor are skipped, per Samae's rule.
    static func scanOtherContainers() -> [OtherContainer] {
        // 2-23: a tripped 4097 circuit breaker stops background
        // scanning instead of hammering a dead channel.
        if Hotd0g.circuitBreakerBlocksWork { return [] }
        var found: [OtherContainer] = []
        for (kind, rootPath) in otherContainerRoots {
            let scanned: [OtherContainer]? = withAccess(path: rootPath) {
                var rows: [OtherContainer] = []
                let root = URL(fileURLWithPath: rootPath, isDirectory: true)
                let names = (try? FileManager.default
                    .contentsOfDirectory(atPath: rootPath)) ?? []
                for name in names.prefix(2_000) {
                    let url = root.appendingPathComponent(name, isDirectory: true)
                    guard let m = measureAppCache(containerRoot: url),
                          m.caches + m.tmp >= otherContainerReportFloor
                    else { continue }
                    let id = AppGroupDiscovery.groupID(for: url) ?? name
                    rows.append(OtherContainer(
                        identifier: "\(kind) · \(id)", path: url.path,
                        caches: m.caches, tmp: m.tmp))
                }
                return rows
            }
            if let scanned { found += scanned }
        }
        return found.sorted { $0.total > $1.total }
    }

    static func capability(osBuild: String?) -> CacheCleanCapability {
        let sentinel = VersionSentinel.state(forBuild: osBuild)
        guard VersionSentinel.gatesFunction(sentinel) else { return .full }
        return .experimental(VersionSentinel.supportedRangeDescription(for: sentinel))
    }

    // MARK: - Access scope (same pattern as AdLockEngine)

    private static func withAccess<T>(path: String, _ body: () -> T) -> T? {
        if FileManager.default.isWritableFile(atPath: path) {
            return body()
        }
        var result: T?
        let leased = GXCustomizationAccess.withLease(for: path) {
            result = body()
        }
        guard leased else { return nil }
        return result
    }

    // MARK: - Measurement (read-only, read-back source)

    /// Measures the safe-tier cache roots of one app
    /// container. Returns nil when the container cannot be
    /// opened at all.
    static func measureAppCache(containerRoot: URL) -> (caches: Int64, tmp: Int64)? {
        withAccess(path: containerRoot.path) {
            let caches = W6FileBrowser.measureDirectory(
                containerRoot.appendingPathComponent("Library/Caches"))
            let tmp = W6FileBrowser.measureDirectory(
                containerRoot.appendingPathComponent("tmp"))
            return (caches.byteCount, tmp.byteCount)
        }
    }

    /// Measures one app's safe-tier roots and captures each
    /// root's (dev, ino) identity inside the same lease, so
    /// the snapshot describes exactly what was measured
    /// (T-18). The clean path re-validates these snapshots
    /// before deleting anything.
    static func measureAppCacheWithIdentities(
        containerRoot: URL
    ) -> (caches: Int64, tmp: Int64,
          identities: [String: CleanerSafetyPolicy.FileIdentitySnapshot])? {
        withAccess(path: containerRoot.path) {
            let caches = W6FileBrowser.measureDirectory(
                containerRoot.appendingPathComponent("Library/Caches"))
            let tmp = W6FileBrowser.measureDirectory(
                containerRoot.appendingPathComponent("tmp"))
            var identities: [String: CleanerSafetyPolicy.FileIdentitySnapshot] = [:]
            for root in CacheCleanPolicy.safeRoots {
                identities[root] = CleanerSafetyPolicy.FileIdentitySnapshot
                    .captureResolved(atPath: containerRoot.appendingPathComponent(root).path)
            }
            return (caches.byteCount, tmp.byteCount, identities)
        }
    }

    /// Measures one crash-log directory. Returns nil when it
    /// cannot be opened at all.
    static func measureDirectory(atPath path: String) -> Int64? {
        withAccess(path: path) {
            W6FileBrowser.measureDirectory(URL(fileURLWithPath: path, isDirectory: true)).byteCount
        }
    }

    // MARK: - Cleaning

    /// Cleans the safe-tier roots (`Library/Caches`, `tmp`)
    /// of one app container, then re-measures inside the same
    /// lease. Never-touch components inside the roots are
    /// skipped and reported, never deleted.
    /// `expectedIdentities` carries the scan-time (dev, ino)
    /// snapshots (T-18): a target whose identity changed since
    /// the scan is skipped with an identity-changed failure,
    /// never deleted.
    static func cleanAppCache(
        containerRoot: URL,
        expectedIdentities: [String: CleanerSafetyPolicy.FileIdentitySnapshot] = [:]
    ) -> CacheCleanResult {
        clean(containerRoot: containerRoot,
              relativePaths: CacheCleanPolicy.safeRoots,
              expectedIdentities: expectedIdentities)
    }

    /// Cleans one cautious-tier folder inside a container.
    /// The caller must have confirmed this exact path with
    /// the user; the engine still applies every hard refusal.
    static func cleanFolder(containerRoot: URL, relativePath: String) -> CacheCleanResult {
        clean(containerRoot: containerRoot, relativePaths: [relativePath])
    }

    /// Cleans the crash-log directories in `crashLogPaths`.
    /// Each directory is its own target; unreachable ones are
    /// reported, not silently skipped.
    static func cleanCrashLogs() -> [CacheCleanResult] {
        crashLogPaths.map { path in
            cleanDirectory(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    /// Cleans the system log directories in `systemLogPaths`
    /// (the whole mobile Library/Logs tree). Same reporting
    /// discipline as the crash logs.
    static func cleanSystemLogs() -> [CacheCleanResult] {
        systemLogPaths.map { path in
            cleanDirectory(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private static func clean(
        containerRoot: URL,
        relativePaths: [String],
        expectedIdentities: [String: CleanerSafetyPolicy.FileIdentitySnapshot] = [:]
    ) -> CacheCleanResult {
        for relativePath in relativePaths {
            if let refusal = CacheCleanPolicy.refusalReason(
                containerRoot: containerRoot, relativePath: relativePath) {
                return CacheCleanResult(reachable: true, bytesBefore: 0,
                                        bytesAfter: nil, failures: [refusal])
            }
            // T-18: full pre-clean validation (blacklist,
            // symlink containment, scan-time identity) for any
            // target the caller pinned an identity for.
            if let snapshot = expectedIdentities[relativePath] {
                let targetPath = containerRoot.appendingPathComponent(relativePath).path
                let check = CleanerSafetyPolicy.checkTarget(
                    absolutePath: targetPath, containerRoot: containerRoot.path,
                    bundleID: nil, snapshot: snapshot)
                if check != .allowed {
                    return CacheCleanResult(
                        reachable: true, bytesBefore: 0, bytesAfter: nil,
                        failures: [L("Identity changed since the scan; skipped for safety.")])
                }
            }
        }
        let outcome = withAccess(path: containerRoot.path) { () -> CacheCleanResult in
            var before: Int64 = 0
            var after: Int64 = 0
            var failures: [String] = []
            var readBackFailed = false
            for relativePath in relativePaths {
                let target = containerRoot.appendingPathComponent(relativePath)
                let beforeMeasure = W6FileBrowser.measureDirectory(target)
                guard beforeMeasure.reachable else {
                    // A missing cache root is an honest zero,
                    // not a failure: the app has no such folder.
                    var info = stat()
                    if lstat(target.path, &info) != 0 { continue }
                    failures.append(String(format: L("Measuring %@ failed."),
                                           relativePath))
                    readBackFailed = true
                    continue
                }
                before += beforeMeasure.byteCount
                failures += purgeContents(of: target, containerRoot: containerRoot,
                                          relativeBase: relativePath).failures
                let afterMeasure = W6FileBrowser.measureDirectory(target)
                guard afterMeasure.reachable else {
                    failures.append(String(format: L("Read-back of %@ failed after cleaning."),
                                           relativePath))
                    readBackFailed = true
                    continue
                }
                after += afterMeasure.byteCount
            }
            return CacheCleanResult(reachable: true, bytesBefore: before,
                                    bytesAfter: readBackFailed ? nil : after,
                                    failures: failures)
        }
        return outcome ?? CacheCleanResult(
            reachable: false, bytesBefore: 0, bytesAfter: nil,
            failures: [L("The app container could not be opened; the access channel is unavailable on this device or iOS version.")])
    }

    private static func cleanDirectory(_ directory: URL) -> CacheCleanResult {
        let outcome = withAccess(path: directory.path) { () -> CacheCleanResult in
            let beforeMeasure = W6FileBrowser.measureDirectory(directory)
            guard beforeMeasure.reachable else {
                return CacheCleanResult(reachable: false, bytesBefore: 0,
                                        bytesAfter: nil,
                                        failures: [L("The crash log directory could not be opened.")])
            }
            let failures = purgeContents(of: directory, containerRoot: directory,
                                         relativeBase: "").failures
            let afterMeasure = W6FileBrowser.measureDirectory(directory)
            guard afterMeasure.reachable else {
                return CacheCleanResult(reachable: true, bytesBefore: beforeMeasure.byteCount,
                                        bytesAfter: nil,
                                        failures: failures + [L("Read-back of the crash logs failed after cleaning.")])
            }
            return CacheCleanResult(reachable: true, bytesBefore: beforeMeasure.byteCount,
                                    bytesAfter: afterMeasure.byteCount, failures: failures)
        }
        return outcome ?? CacheCleanResult(
            reachable: false, bytesBefore: 0, bytesAfter: nil,
            failures: [L("The crash log directory could not be opened.")])
    }

    // MARK: - Purge (POSIX, never follows symlinks, skips protected)

    /// Recursively empties `directory`. Entries whose names
    /// hit the never-touch list are skipped and reported —
    /// at any depth — instead of being deleted. Symlinks are
    /// unlinked as entries, never descended into. Returns the
    /// failure descriptions plus how many protected entries
    /// were skipped (a directory that still holds protected
    /// entries cannot be rmdir'd; that is the protection
    /// working, not a failure).
    private static func purgeContents(of directory: URL, containerRoot: URL,
                                      relativeBase: String) -> (failures: [String], skippedProtected: Int) {
        var failures: [String] = []
        var skippedProtected = 0
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            return ([String(format: L("Listing the directory failed: %@"),
                            error.localizedDescription)], 0)
        }
        for name in names {
            if CacheCleanPolicy.neverTouchComponents.contains(name.lowercased()) {
                failures.append(String(format: L("Protected path component: %@"), name))
                skippedProtected += 1
                continue
            }
            let child = directory.appendingPathComponent(name)
            var info = stat()
            guard lstat(child.path, &info) == 0 else { continue }
            if (info.st_mode & S_IFMT) == S_IFDIR {
                let childBase = relativeBase.isEmpty ? name : relativeBase + "/" + name
                let sub = purgeContents(of: child, containerRoot: containerRoot,
                                        relativeBase: childBase)
                failures += sub.failures
                skippedProtected += sub.skippedProtected
                if rmdir(child.path) != 0 && sub.skippedProtected == 0 {
                    let reason = String(cString: strerror(errno))
                    failures.append(String(format: L("Step %@ failed on %@: %@"),
                                           "rmdir", child.path, reason))
                }
            } else if (info.st_mode & S_IFMT) == S_IFLNK {
                // Unlink the link itself (60000009, F-06 class):
                // the chmod in the generic branch follows the
                // link and would rewrite the mode of a file
                // outside the container it points at.
                if unlink(child.path) != 0 {
                    let reason = String(cString: strerror(errno))
                    failures.append(String(format: L("Step %@ failed on %@: %@"),
                                           "unlink", child.path, reason))
                }
            } else {
                _ = chmod(child.path, 0o644)
                if unlink(child.path) != 0 {
                    let reason = String(cString: strerror(errno))
                    failures.append(String(format: L("Step %@ failed on %@: %@"),
                                           "unlink", child.path, reason))
                }
            }
        }
        return (failures, skippedProtected)
    }
}
