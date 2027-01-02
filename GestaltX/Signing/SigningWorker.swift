// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine
import ZIPFoundation

/// Display evidence only. A different signing channel can change every
/// identifier without changing the extension roles. Never use this evidence
/// as an authorization for host renewal, OTA matching, or provisioning.
struct SigningInstalledLayout: Sendable, Equatable {
    typealias Role = InstalledGroupPlan.Peer
    let host: String
    let byRole: [Role: String]
    var variant: SigningPolicy.BuildVariant { byRole[.tunnel] == nil ? .free : .full }

    init?(host: String, components: [(String, String)]) {
        guard SigningPolicy.validID(host) else { return nil }
        var roles: [Role: String] = [:]
        var seen = Set([host])
        for (point, id) in components {
            guard let role = Role(rawValue: point), roles[role] == nil, seen.insert(id).inserted,
                  SigningPolicy.validID(id), id.hasPrefix(host + ".") else { return nil }
            roles[role] = id
        }
        guard roles[.share] != nil else { return nil }
        self.host = host
        self.byRole = roles
    }

    static func read(_ bundle: Bundle) -> Self? {
        guard let id = bundle.bundleIdentifier, let plugins = bundle.builtInPlugInsURL,
              let children = try? FileManager.default.contentsOfDirectory(
                at: plugins, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return nil }
        var entries = [(String, String)]()
        for url in children where url.pathExtension == "appex" {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let child = Bundle(url: url), let name = child.bundleIdentifier,
                  let meta = child.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  let point = meta["NSExtensionPointIdentifier"] as? String else { return nil }
            entries.append((point, name))
        }
        return Self(host: id, components: entries)
    }
}

struct SigningOverview: Sendable {
    var installed: SignedReceipt?
    // Informational only. A matched host profile does not establish the
    // expiry or renewal eligibility of an entire multi-component package.
    var hostOnlyExpiry: Date?
    var expiryHeadline: String {
        if let installed { return signingRemainingText(expiry: installed.expiry) }
        if let hostOnlyExpiry { return signCopy("主程序 · ", "Host · ") + signingRemainingText(expiry: hostOnlyExpiry) }
        return signCopy("未读到有效期", "Expiry unavailable")
    }

    var expiryExplanation: String {
        if let installed { return installed.expiry.formatted(date: .abbreviated, time: .shortened) }
        if hostOnlyExpiry != nil {
            return signCopy("仅核对到主程序描述文件，扩展有效期未确认。", "Only the host profile was verified. Extension expiry is unknown.")
        }
        return signCopy("未取得完整的安装描述文件。仍可为其他应用准备签名资料。", "Installed profiles are incomplete. You can still set up signing for other apps.")
    }
    var certificateExpiry: Date?
    var profileCount = 0
    var earliestProfileExpiry: Date?
    var latestProfileExpiry: Date?
    var hasTeam = false
    var usesImportedIdentity = false
    var inactiveAccountSaved = false
    var appleIDUsername: String?
    var appleIDTeam: String?
    var appleIDTeamIsFree: Bool?
    var appleIDDeviceUDID: String?
    /// UDID the saved material was checked against.
    var savedDeviceUDID: String?
    var extraApp: String?
    /// Manually imported package waiting to install. It is
    /// independent of renewal staging: renewing another app
    /// must never replace or clear it.
    var pendingImport: PendingImport?
    /// A legacy pending package from an older build turned
    /// out to be LilaShift itself and was not adopted (self
    /// packages go through renewal / the OTA handoff). Set
    /// once per install so the centre can tell the user
    /// instead of the package vanishing silently (audit S3).
    var legacySelfPackageIgnored = false
    /// Why the saved material cannot sign the pending
    /// import's main identifier, when that is already
    /// certain before signing starts (no Apple ID account
    /// to fetch a fresh profile). Nil when it can sign, or
    /// when an Apple ID refresh may still fix it. Shown
    /// beside the install button so a package that cannot
    /// install says so up front instead of after a tap
    /// that looks like it did nothing.
    var pendingDiagnosis: SigningPolicy.ProfileMatchDiagnosis?
    /// Explicit identifiers the pending import could be
    /// renamed to with the saved material (random bundle-ID
    /// certificate bound to another identifier). Empty when
    /// it can sign as-is or renaming cannot help. The user
    /// confirms the rename in the interface; nothing is
    /// renamed without that confirmation.
    var pendingRenameCandidates: [String] = []
    // Current material only. No profile blobs, certificates or UDIDs are
    // retained by the component checklist.
    var pendingProfileChecks: [SigningComponentCheck.Profile]?
    var signedApps: [SignedAppRecord] = []
    /// Material file present, whether or not its
    /// certificate still parses. Distinct from "nothing
    /// imported" so expiry rows never conflate the two.
    var materialSaved = false
    /// Saved material exists but the imported certificate
    /// cannot be parsed; its expiry is unknown, not absent.
    var certificateUnreadable = false
    /// Saved profiles that cannot be parsed; the earliest
    /// readable profile expiry must not stand in for them.
    var profileUnreadableCount = 0
    /// The other-app registry file exists but cannot be
    /// decoded: the empty list is not evidence that no
    /// other apps need renewal.
    var registryUnreadable = false
    /// A pending-renewal record exists but cannot be
    /// decoded: verification state is unknown.
    var pendingRenewalUnreadable = false
    /// Recorded apps whose renewal cache file is gone.
    var cacheMissingIDs: Set<String> = []
    var installedError: String?
    /// Package shape read from the installed bundle itself.
    var variant: SigningPolicy.BuildVariant?
    var installedLayout: SigningInstalledLayout?
    var displayVariant: SigningPolicy.BuildVariant? { variant ?? installedLayout?.variant }
    var displaysWidgets: Bool {
        if variant != nil { return renewalIDs.contains(SigningPolicy.widgetsID) }
        return installedLayout?.byRole[.widget] != nil
    }
    var installedIDs = Set<String>()
    var renewalIDs: Set<String> {
        guard let variant else { return [] }
        return SigningPolicy.variant(componentIDs: installedIDs) == variant ? installedIDs : variant.componentIDs
    }
    /// Measured capability answers for the saved material.
    var capabilities: SigningPolicy.Capabilities?
    var capabilityFacts: SigningPolicy.CapabilityFacts?
    /// Last verified renewal outcome (readback-confirmed
    /// success, or a confirmed failure), never a submission.
    var lastRenewalAt: Date?
    var lastRenewalSucceeded: Bool?
    /// Local install channel: pairing record present or not.
    /// Presence is not a live connection claim.
    /// nil = Keychain unreadable. Peer metadata can outlive the file.
    var installPairingRecordPresent: Bool?
    /// Whether the shared App Group container is reachable
    /// in this install (measured, not inferred from profiles).
    var appGroupContainerReachable = false
}

struct RenewalRecord: Codable, Sendable {
    var at: Date
    var succeeded: Bool
    var expiry: Date?
}

/// An other-app install kept for renewal: the imported IPA stays
/// on this device so expiry renewal re-signs the same package
/// instead of asking for a re-import.
/// Why automatic renewal of a recorded app is paused.
/// The record and cache stay visible with this reason
/// until the user resumes, removes the record or clears
/// the cache; a paused app is never silently reinstalled.
enum SignedAppSuspension: String, Codable, Sendable, Equatable {
    case notInstalled
    case installedVersionMismatch
    case installedUnverifiable
    case cacheMissing
    case cacheMismatch
    case cacheSaveFailed
}

struct SignedAppRecord: Codable, Sendable, Equatable, Identifiable {
    var bundleID: String
    var version: String
    var build: String
    var expiry: Date
    var signedAt: Date
    /// Optional so records saved by older builds decode.
    var suspension: SignedAppSuspension?
    var suspendedAt: Date?
    /// nil means enabled (records from older builds).
    var autoRenewEnabled: Bool?
    /// When the user removed this app from the active set
    /// (free-account slot management). This is a user state,
    /// deliberately distinct from `suspension`: suspension is
    /// a renewal pause the system recorded with a reason
    /// (not installed, cache missing, …), while deactivation
    /// is the user's own choice and clears only by the user
    /// re-activating. Optional so older records decode.
    var deactivatedAt: Date?
    /// Whether this record currently occupies an active
    /// slot. Suspended records still occupy their slot —
    /// suspension pauses renewal, it does not free the slot —
    /// only an explicit user deactivation removes a record
    /// from the active set.
    var slotActive: Bool { deactivatedAt == nil }
    /// Original IPA identifier when this app was installed
    /// renamed to the certificate's bound identifier;
    /// `bundleID` is always the installed identifier.
    /// Optional so records saved by older builds decode.
    var renamedFrom: String?
    /// Sign-time increased memory was injected for this
    /// app. The plist-side enhancements (120 Hz, name, icon,
    /// edits) live in the cached signed package itself;
    /// the memory entitlement is regenerated at every
    /// signing, so renewal needs this flag to re-inject it
    /// (and to fail clearly if the profile lost the grant).
    /// Optional so records saved by older builds decode.
    var increasedMemory: Bool?
    /// Plugin library IDs injected at install time, so
    /// renewal reproduces the same injection. Optional so
    /// records saved by older builds decode.
    var pluginIDs: [String]?
    var pluginWeakDowngrade: Bool?
    /// Component IDs the user confirmed stripping at install
    /// time because no profile could sign them. Renewal reads
    /// the set back and strips the same components again, so a
    /// renewal never silently reinstalls an extension the user
    /// chose to drop (nor fails on its missing profile without
    /// saying why). Optional so records saved by older builds
    /// decode.
    var strippedComponentIDs: [String]?
    var id: String { bundleID }
    var autoRenewActive: Bool {
        suspension == nil && autoRenewEnabled != false && deactivatedAt == nil
    }
    var snapshot: SigningPolicy.AppSnapshot {
        SigningPolicy.AppSnapshot(bundleID: bundleID, version: version, build: build)
    }
}

/// A manually imported IPA waiting for the user to confirm
/// installation. Persisted beside its file so the displayed
/// identity survives a restart and always matches the file
/// that will be installed.
struct PendingImport: Codable, Sendable, Equatable {
    var bundleID: String
    var version: String
    var build: String
    var importedAt: Date
    // Retain only the package digest, never the consumable OTA credential.
    // Older non-OTA pending records still decode with nil.
    var updateSHA256: String? = nil
    // Missing in legacy records. Nil means unknown, not "no extensions".
    var componentIDs: [String]? = nil
    // NSExtensionPointIdentifier per component ID, read from the
    // package at import. Drives the strip path's impact copy and
    // the packet-tunnel strip ban. Missing in legacy records;
    // nil means unknown, never "no tunnel".
    var componentExtensionPoints: [String: String]? = nil
    // Independent of the permission to install an OTA update. Only new file
    // imports carry this integrity binding. Legacy entries require re-import for export.
    var sourceSHA256: String? = nil
    // App-relative paths of FairPlay-protected extensions the
    // user confirmed stripping at import time (the main app
    // itself was unprotected). Later re-extractions of the
    // stored package strip exactly this set again. Missing in
    // legacy records; nil means nothing was stripped.
    var protectedStrippedPaths: [String]? = nil

    func permitsFileExport(host: String?) -> Bool {
        guard !isLilaShiftUpdate, updateSHA256 == nil, let sourceSHA256,
              sourceSHA256.utf8.count == 64, sourceSHA256.allSatisfy({ $0.isHexDigit }),
              let ids = componentIDs, ids.first == bundleID, Set(ids).count == ids.count else { return false }
        return ids.allSatisfy { SigningPolicy.validID($0) && $0 != host && !SigningPolicy.requiredIDs.contains($0) }
    }
    var isLilaShiftUpdate: Bool { bundleID == SigningPolicy.aurora }

    /// Only the validated inventory of a user-selected app may be registered.
    /// Legacy records without the original inventory require a fresh import.
    /// A selected other-app IPA that no longer passes preflight is not a
    /// request for host profiles. Fail before asking the account service.
    static func profileRequest(_ pending: Self?, preferImport: Bool,
                               stale: Bool, hostID: String?) throws -> Self? {
        guard !stale else { throw SigningLocalError.staleTask }
        guard preferImport, let pending, !pending.isLilaShiftUpdate else { return nil }
        _ = try pending.accountTargets(hostID: hostID)
        return pending
    }

    func accountTargets(hostID: String?) throws -> [String] {
        guard !isLilaShiftUpdate, updateSHA256 == nil, let ids = componentIDs,
              ids.first == bundleID, Set(ids).count == ids.count,
              ids.allSatisfy({ SigningPolicy.validID($0) && $0 != hostID &&
                  !SigningPolicy.requiredIDs.contains($0) }),
              ids.dropFirst().allSatisfy({ $0.hasPrefix(bundleID + ".") })
        else { throw SigningLocalError.staleTask }
        guard ids.count <= 12 else { throw SigningPackageIssue.componentCount }
        return ids
    }
    var displayText: String { "\(bundleID) · \(version) (\(build))" }
    var identity: SigningTaskIdentity {
        SigningTaskIdentity(bundleID: bundleID, version: version, build: build)
    }
}

/// Immutable identity captured when a signing task starts.
/// The interface displays this identity and the worker
/// executes exactly this identity, even if lists refresh
/// while the task runs.
struct SigningTaskIdentity: Sendable, Equatable {
    var bundleID: String
    var version: String
    var build: String
}

/// One signing job, bound to its target at creation. Manual
/// installs read the pending-import area, renewals read the
/// per-app renewal cache, self-renewal reads the installed
/// bundle; the three sources never share a file.
enum SigningInstallTask: Sendable {
    case manual(PendingImport)
    case renewApp(SignedAppRecord)
    case renewSelf

    var isSelfRenewal: Bool {
        if case .renewSelf = self { return true }
        return false
    }
    var bundleID: String {
        switch self {
        case .manual(let pending): return pending.bundleID
        case .renewApp(let record): return record.bundleID
        case .renewSelf: return SigningPolicy.aurora
        }
    }
}

/// An unclassified failure pinned to the import-pipeline step
/// that raised it. Errors that already have dedicated user copy
/// (SigningLocalError, OTAUpdateHandoffError, DVTInstallError
/// and the other types `signingDescription` switches on) are
/// never wrapped in this — they keep their own wording. Only a
/// raw error that would otherwise surface as a bare code is
/// wrapped, so its report names the step plus the original
/// domain and code and the failure localises itself.
struct SigningImportStepError: Error, Sendable {
    let stepChinese: String
    let stepEnglish: String
    let underlying: NSError

    /// True for errors whose dedicated copy must survive
    /// unwrapped. Cancellation also passes through untouched.
    static func isClassified(_ error: Error) -> Bool {
        error is SigningImportStepError || error is SigningLocalError || error is IPAAuditError
            || error is SigningPackageIssue
            || error is OTAUpdateHandoffError || error is DVTInstallError
            || error is SigningFailure || error is SigningProfileError
            || error is SigningEnhancementError || error is SigningRenameError
            || error is SigningStageError
            || error is AppleIDError || error is ProvisioningError
            || error is DVTError || error is URLError || error is CancellationError
    }

    /// Runs one import step, rethrowing classified errors as-is
    /// and wrapping anything else with the step's name.
    static func run<T>(chinese: String, english: String,
                       _ body: () throws -> T) throws -> T {
        do { return try body() } catch {
            if isClassified(error) { throw error }
            throw SigningImportStepError(stepChinese: chinese, stepEnglish: english,
                                         underlying: error as NSError)
        }
    }
}

/// Stage taggers for the signing execution chain, mirroring
/// the engine's `signingStageTagged`: whatever a step throws
/// leaves with the step's stage and the component in context
/// attached, so a failure recorded afterwards can name the
/// guard that fired. Observation only — the helpers rethrow
/// every error, wrapping solely to carry the tag, and an
/// error that already carries a stage keeps the innermost
/// one.
private func stageTagged<T>(_ stage: SigningStage, _ componentID: String?,
                            _ body: () throws -> T) throws -> T {
    do { return try body() }
    catch let staged as SigningStageError { throw staged }
    catch { throw SigningStageError(stage: stage, componentID: componentID, underlying: error) }
}

private func stageTaggedAsync<T>(_ stage: SigningStage, _ componentID: String?,
                                 _ body: () async throws -> T) async throws -> T {
    do { return try await body() }
    catch let staged as SigningStageError { throw staged }
    catch { throw SigningStageError(stage: stage, componentID: componentID, underlying: error) }
}

/// File store for the pending manual import, separated from
/// the renewal cache (`apps/<bundleID>.ipa`) so renewal
/// success, failure or cancellation cannot touch it. The
/// package file and its identity metadata are committed as
/// one unit: a failed save restores the previous pending
/// package byte-for-byte.
struct PendingImportStore: Sendable {
    let root: URL
    private var directory: URL { root.appendingPathComponent("pending", isDirectory: true) }
    var packageURL: URL { directory.appendingPathComponent("input.ipa") }
    private var metadataURL: URL { directory.appendingPathComponent("pending.plist") }
    private var legacyURL: URL { root.appendingPathComponent("input.ipa") }

    func current() -> PendingImport? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: packageURL.path),
              let data = try? Data(contentsOf: metadataURL),
              let pending = try? PropertyListDecoder().decode(PendingImport.self, from: data)
        else { return nil }
        return pending
    }

    /// Commits a validated staged package as the pending
    /// import. Any failure leaves the previous pending
    /// package and metadata exactly as they were.
    func save(staged: URL, identity: PendingImport) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let backupPackage = directory.appendingPathComponent(".backup-" + UUID().uuidString)
        let backupMetadata = directory.appendingPathComponent(".backup-meta-" + UUID().uuidString)
        let hadPackage = fm.fileExists(atPath: packageURL.path)
        let hadMetadata = fm.fileExists(atPath: metadataURL.path)
        if hadPackage { try fm.copyItem(at: packageURL, to: backupPackage) }
        if hadMetadata { try fm.copyItem(at: metadataURL, to: backupMetadata) }
        defer {
            try? fm.removeItem(at: backupPackage)
            try? fm.removeItem(at: backupMetadata)
        }
        do {
            try SigningWorker.replaceFile(at: packageURL, with: staged)
            try PropertyListEncoder().encode(identity)
                .write(to: metadataURL, options: .atomic)
            guard current() == identity else { throw SigningLocalError.readback }
        } catch {
            // Roll both halves back; the original error wins.
            if hadPackage {
                let restore = directory.appendingPathComponent(".restore-" + UUID().uuidString)
                if (try? fm.copyItem(at: backupPackage, to: restore)) != nil {
                    try? SigningWorker.replaceFile(at: packageURL, with: restore)
                }
            } else {
                try? fm.removeItem(at: packageURL)
            }
            if hadMetadata {
                try? fm.removeItem(at: metadataURL)
                try? fm.copyItem(at: backupMetadata, to: metadataURL)
            } else {
                try? fm.removeItem(at: metadataURL)
            }
            throw error
        }
    }

    /// Clears the pending import only when it is still the
    /// identity that was just installed; a newer import made
    /// in the meantime is never deleted by an old task.
    func clear(ifMatches identity: PendingImport) {
        guard current() == identity else { return }
        try? FileManager.default.removeItem(at: packageURL)
        try? FileManager.default.removeItem(at: metadataURL)
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: packageURL)
        try? FileManager.default.removeItem(at: metadataURL)
        try? FileManager.default.removeItem(at: legacyURL)
    }

    var hasLegacyPackage: Bool {
        FileManager.default.fileExists(atPath: legacyURL.path)
    }

    /// Moves a pre-separation `input.ipa` into the pending
    /// area once its identity has been inspected, so an
    /// import made by an older build is not lost or confused
    /// with a renewal cache entry.
    func adoptLegacy(identity: PendingImport) throws {
        let staged = directory.appendingPathComponent(".legacy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: legacyURL, to: staged)
        try save(staged: staged, identity: identity)
        try? FileManager.default.removeItem(at: legacyURL)
    }
}

/// Why saving the renewal cache after a verified install
/// failed. The install itself already succeeded; this is
/// reported as partial success, never as install failure
/// and never hidden inside a full-success message.
enum SigningCacheError: Error, Sendable, Equatable {
    case outOfSpace
    case copyFailed
    case verificationFailed
    case registryFailed
    /// The local signing storage directory could not be
    /// prepared, so neither cache nor record was saved.
    case storageUnavailable

    static func mapping(_ error: Error) -> SigningCacheError {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain,
           ns.code == CocoaError.fileWriteOutOfSpace.rawValue {
            return .outOfSpace
        }
        if ns.domain == NSPOSIXErrorDomain, ns.code == 28 { // ENOSPC
            return .outOfSpace
        }
        return .copyFailed
    }
}

struct SigningCacheCommit: Sendable, Equatable {
    var cacheSaved: Bool
    var registrySaved: Bool
    var error: SigningCacheError?
}

/// Result of a signing job whose install was verified on
/// the device. `cache.error` non-nil means partial success:
/// installed, but the renewal cache and/or record could
/// not be saved as one unit.
struct SigningInstallOutcome: Sendable {
    var receipt: SignedReceipt
    var cache: SigningCacheCommit
    /// Identifier actually installed and read back on the
    /// device; differs from the imported IPA identifier
    /// when the package was renamed to sign.
    var bundleID: String
    /// Original IPA identifier when a rename was applied.
    var renamedFrom: String?
}

/// Transactional renewal-cache store. The new package is
/// copied to a temporary file in the cache directory,
/// verified against the record identity, then atomically
/// swapped over the old cache; the registry is written
/// last and any failure rolls the cache back, so cache
/// and registry never describe different packages. Disk
/// full, copy failure or interruption leaves the previous
/// cache and registry intact (stale temporaries are
/// cleaned on the next overview).
struct SigningCacheStore: Sendable {
    let root: URL
    private var directory: URL { root.appendingPathComponent("apps", isDirectory: true) }
    func cacheURL(_ bundleID: String) -> URL {
        directory.appendingPathComponent(bundleID + ".ipa")
    }

    func commit(source: URL, record: SignedAppRecord,
                registry: [SignedAppRecord],
                verify: (URL) throws -> SigningPolicy.AppSnapshot,
                saveRegistry: ([SignedAppRecord]) throws -> Void) -> SigningCacheCommit {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                      error: SigningCacheError.mapping(error))
        }
        let temporary = directory.appendingPathComponent(".tmp-" + UUID().uuidString + ".ipa")
        let backup = directory.appendingPathComponent(".backup-" + UUID().uuidString + ".ipa")
        defer {
            try? fm.removeItem(at: temporary)
            try? fm.removeItem(at: backup)
        }
        // 1. Copy beside the old cache; failure here (disk
        //    full, interruption) touches nothing existing.
        do {
            try fm.copyItem(at: source, to: temporary)
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
        } catch {
            return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                      error: SigningCacheError.mapping(error))
        }
        // 2. Verify the staged copy is the recorded package
        //    before it can replace anything.
        do {
            let staged = try verify(temporary)
            guard staged == record.snapshot else {
                return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                          error: .verificationFailed)
            }
        } catch {
            return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                      error: .verificationFailed)
        }
        // 3. Keep the old cache until the registry commits.
        let destination = cacheURL(record.bundleID)
        let hadCache = fm.fileExists(atPath: destination.path)
        if hadCache {
            do { try fm.copyItem(at: destination, to: backup) }
            catch {
                return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                          error: SigningCacheError.mapping(error))
            }
        }
        do {
            try SigningWorker.replaceFile(at: destination, with: temporary)
        } catch {
            return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                      error: SigningCacheError.mapping(error))
        }
        // 4. Registry last; on failure roll the cache back
        //    so the pair stays consistent.
        do {
            try saveRegistry(registry)
        } catch {
            if hadCache {
                let restore = directory.appendingPathComponent(
                    ".restore-" + UUID().uuidString + ".ipa")
                if (try? fm.copyItem(at: backup, to: restore)) != nil {
                    try? SigningWorker.replaceFile(at: destination, with: restore)
                }
            } else {
                try? fm.removeItem(at: destination)
            }
            return SigningCacheCommit(cacheSaved: false, registrySaved: false,
                                      error: .registryFailed)
        }
        return SigningCacheCommit(cacheSaved: true, registrySaved: true, error: nil)
    }

    /// Removes temporaries left by an interrupted commit.
    /// Only known prefixes in the cache and pending areas;
    /// real caches and the pending package are untouched.
    func cleanupStaleTemporaries() {
        let fm = FileManager.default
        for area in [directory, root.appendingPathComponent("pending", isDirectory: true)] {
            guard let names = try? fm.contentsOfDirectory(atPath: area.path) else { continue }
            for name in names where name.hasPrefix(".tmp-")
                || name.hasPrefix(".backup-") || name.hasPrefix(".restore-")
                || name.hasPrefix(".incoming-") || name.hasPrefix(".legacy-") {
                try? fm.removeItem(at: area.appendingPathComponent(name))
            }
        }
    }
}

struct PendingRenewal: Codable, Sendable {
    let before: Date
    let expected: SignedReceipt
    let requested: Date
}

actor SigningWorker {
    private let fm = FileManager.default
    private var busy = false
    /// A legacy input.ipa inspected as LilaShift itself during
    /// pendingImport() adoption; consumed once by overview().
    private var legacySelfPackageDetected = false
    private static let legacySelfNoticeKey = "aurora.signing.legacySelfPackageNotice.v1"
    private var pendingStore: PendingImportStore {
        PendingImportStore(root: SigningStorage.folder)
    }
    private var pendingURL: URL { SigningStorage.folder.appendingPathComponent("pending.plist") }
    private var registryURL: URL { SigningStorage.folder.appendingPathComponent("signed-apps.plist") }
    private var cacheStore: SigningCacheStore {
        SigningCacheStore(root: SigningStorage.folder)
    }
    private func storedIPA(_ bundleID: String) -> URL {
        cacheStore.cacheURL(bundleID)
    }

    func signedApps() -> [SignedAppRecord] {
        guard let data = try? Data(contentsOf: registryURL),
              let records = try? PropertyListDecoder().decode([SignedAppRecord].self, from: data)
        else { return [] }
        return records.sorted { $0.expiry < $1.expiry }
    }

    private func saveSignedApps(_ records: [SignedAppRecord]) throws {
        try SigningStorage.prepare()
        try PropertyListEncoder().encode(records).write(to: registryURL, options: .atomic)
        guard signedApps().sorted(by: { $0.bundleID < $1.bundleID })
                == records.sorted(by: { $0.bundleID < $1.bundleID }) else {
            throw SigningLocalError.readback
        }
    }

    /// Updates one record in place and verifies the registry
    /// readback; returns the updated record.
    @discardableResult
    private func updateRecord(_ bundleID: String,
                              _ mutate: (inout SignedAppRecord) -> Void) throws -> SignedAppRecord {
        var records = signedApps()
        guard let index = records.firstIndex(where: { $0.bundleID == bundleID }) else {
            throw SigningLocalError.staleTask
        }
        mutate(&records[index])
        try saveSignedApps(records)
        return records[index]
    }

    func suspendSignedApp(_ bundleID: String, reason: SignedAppSuspension) {
        _ = try? updateRecord(bundleID) {
            $0.suspension = reason
            $0.suspendedAt = Date()
        }
    }

    /// User controls for one recorded app. Stopping keeps
    /// the record and cache but excludes it from automatic
    /// renewal; resuming clears a suspension so the next
    /// check re-verifies the installed state from scratch.
    func setAutoRenew(_ bundleID: String, enabled: Bool) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try updateRecord(bundleID) { $0.autoRenewEnabled = enabled }
    }

    /// Moves one recorded app in or out of the active set.
    /// Goes through the same record store as every other
    /// signed-app control (`updateRecord`), and touches
    /// neither the installed app nor any install channel.
    /// Suspension state is left exactly as recorded: a
    /// suspended app that is re-activated is still suspended
    /// until renewal is resumed separately.
    func setSignedAppActive(_ bundleID: String, active: Bool) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try updateRecord(bundleID) {
            $0.deactivatedAt = active ? nil : Date()
        }
    }

    func resumeSignedApp(_ bundleID: String) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try updateRecord(bundleID) {
            $0.suspension = nil
            $0.suspendedAt = nil
            $0.autoRenewEnabled = true
        }
    }

    /// Removes the renewal record, optionally with its
    /// cached package. The installed app itself is never
    /// touched.
    func removeSignedApp(_ bundleID: String, clearCache: Bool) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        let records = signedApps().filter { $0.bundleID != bundleID }
        try saveSignedApps(records)
        if clearCache {
            try? fm.removeItem(at: storedIPA(bundleID))
        }
    }

    /// Deletes only the cached package and pauses renewal
    /// with the reason shown; re-importing and installing
    /// the app recreates both.
    func clearSignedAppCache(_ bundleID: String) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        if fm.fileExists(atPath: storedIPA(bundleID).path) {
            try fm.removeItem(at: storedIPA(bundleID))
        }
        try updateRecord(bundleID) {
            $0.suspension = .cacheMissing
            $0.suspendedAt = Date()
        }
    }

    /// The record a renewal task was created for must still
    /// be the stored record; a changed list means the user
    /// is looking at stale state and must refresh instead of
    /// renewing a different package than the one displayed.
    func verifiedRecord(_ snapshot: SignedAppRecord) throws -> SignedAppRecord {
        guard let record = signedApps().first(where: { $0.bundleID == snapshot.bundleID }),
              record == snapshot else {
            throw SigningLocalError.staleTask
        }
        return record
    }

    /// The pending import a manual task was created for must
    /// still be the pending import on disk.
    func verifiedPending(_ snapshot: PendingImport) throws -> PendingImport {
        guard let pending = pendingImport(), pending == snapshot else {
            throw SigningLocalError.staleTask
        }
        return pending
    }

    /// Current pending manual import, adopting a legacy
    /// single-file import from older builds on first read.
    func pendingImport() -> PendingImport? {
        if let pending = pendingStore.current() { return pending }
        guard pendingStore.hasLegacyPackage,
              let info = try? DVTIPAPackageInspector.inspect(
                SigningStorage.folder.appendingPathComponent("input.ipa")) else { return nil }
        if info.bundleID == SigningPolicy.aurora {
            // A legacy pending package of LilaShift itself is
            // never adopted (self packages go through renewal
            // / the OTA handoff). Flag it so overview() can
            // surface a one-time notice instead of the package
            // silently vanishing (audit S3).
            legacySelfPackageDetected = true
            return nil
        }
        guard SigningPolicy.validID(info.bundleID), !info.isFairPlayEncrypted,
              let version = info.version, let build = info.build else { return nil }
        let identity = PendingImport(bundleID: info.bundleID, version: version,
                                     build: build, importedAt: Date())
        try? SigningStorage.prepare()
        try? pendingStore.adoptLegacy(identity: identity)
        return pendingStore.current()
    }

    private var renewalRecordURL: URL {
        SigningStorage.folder.appendingPathComponent("renewal-record.plist")
    }

    func recordRenewal(succeeded: Bool, expiry: Date?) {
        let record = RenewalRecord(at: Date(), succeeded: succeeded, expiry: expiry)
        try? SigningStorage.prepare()
        try? PropertyListEncoder().encode(record)
            .write(to: renewalRecordURL, options: .atomic)
    }

    /// Only a positively identified, supported package is a host request.
    /// Guessing Free here would consume unrelated App IDs for a renamed host.
    func installedComponentIDs() throws -> [String] {
        guard let ids = try? BundleSigner.installedComponentIDs(in: Bundle.main.bundleURL) else {
            throw SigningPackageIssue.installedIdentity
        }
        return ids.sorted()
    }

    // The peer description may remain when its pairing record is missing.
    // Check just before install work, even for a background renewal.
    static func requireInstallPairing(_ store: DVTPairingStore) throws {
        do {
            guard try store.hasPairingFile() else { throw DVTError.noPairingRecord }
        } catch DVTError.underlying(_, let status, _) {
            throw SigningLocalError.keychain(status)
        }
    }

    func overview() throws -> SigningOverview {
        if !busy { cacheStore.cleanupStaleTemporaries() }
        var result = SigningOverview()
        var material: SigningMaterial?
        var savedIdentity: SigningIdentity?
        var parsedProfiles: [SigningProfile] = []
        if fm.fileExists(atPath: SigningStorage.folder.appendingPathComponent("material.bin").path) {
            result.materialSaved = true
            material = try SigningStorage.load()
            result.hasTeam = material?.team != nil
            result.profileCount = material?.profiles.count ?? 0
            result.usesImportedIdentity = material?.importedIdentity == true
            // Parsing CMS and opening a PKCS#12 archive are expensive. Use one
            // consistent snapshot for the banner, capabilities and component checks.
            parsedProfiles = (material?.profiles ?? []).compactMap { try? SigningProfile(data: $0) }
            result.profileUnreadableCount = result.profileCount - parsedProfiles.count
            let expiries = parsedProfiles.map(\.expiration)
            result.earliestProfileExpiry = expiries.min()
            result.latestProfileExpiry = expiries.max()
            savedIdentity = try? material?.identity()
            result.certificateExpiry = savedIdentity?.validUntil
            result.certificateUnreadable = result.certificateExpiry == nil
            result.savedDeviceUDID = material?.deviceUDID
        }
        if let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
            if result.usesImportedIdentity {
                result.inactiveAccountSaved = true
            } else {
                result.appleIDUsername = account.username
                result.appleIDTeam = account.teamID
                result.appleIDTeamIsFree = account.teamIsFree
                result.appleIDDeviceUDID = account.deviceUDID
            }
        }
        do { result.installed = try BundleSigner.receipt(in: Bundle.main.bundleURL) }
        catch {
            result.installedError = signingDescription(error)
            let profileURL = Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
            if let id = Bundle.main.bundleIdentifier,
               let raw = try? Data(contentsOf: profileURL, options: .mappedIfSafe),
               let host = try? SigningProfile(data: raw),
               SigningPolicy.matches(pattern: host.identifier, id: id) {
                result.hostOnlyExpiry = host.expiration
            }
        }
        result.installedIDs = (try? BundleSigner.installedComponentIDs(in: Bundle.main.bundleURL))
            ?? result.installed.map { Set($0.identifiers.keys) } ?? []
        result.variant = SigningPolicy.variant(componentIDs: result.installedIDs)
        if result.variant == nil { result.installedLayout = SigningInstalledLayout.read(.main) }
        if let record = try? PropertyListDecoder().decode(
            RenewalRecord.self, from: Data(contentsOf: renewalRecordURL)) {
            result.lastRenewalAt = record.at
            result.lastRenewalSucceeded = record.succeeded
        }
        result.installPairingRecordPresent = try? DVTPairingStore().hasPairingFile()
        result.appGroupContainerReachable = InstalledGroupPlan.Peer.allCases.contains {
            !InstalledAppGroups.routes(for: $0).isEmpty
        }
        result.capabilityFacts = capabilityFacts(
            material: material, overview: result, identity: savedIdentity, profiles: parsedProfiles)
        result.capabilities = result.capabilityFacts.map(SigningPolicy.capabilities)
        result.pendingImport = pendingImport()
        if legacySelfPackageDetected,
           !UserDefaults.standard.bool(forKey: Self.legacySelfNoticeKey) {
            UserDefaults.standard.set(true, forKey: Self.legacySelfNoticeKey)
            result.legacySelfPackageIgnored = true
        }
        result.extraApp = result.pendingImport?.displayText
        if let pending = result.pendingImport, let material,
           result.appleIDUsername == nil, let identity = savedIdentity {
            let now = Date()
            let device = [material.deviceUDID, result.appleIDDeviceUDID, material.team?.deviceUDID]
                .compactMap { $0 }.first { DeveloperTeam.isValidDeviceUDID($0) }
            let checks = parsedProfiles.map { profile -> SigningComponentCheck.Profile in
                let covers = profile.provisionsAllDevices ? true : device.map {
                    SigningPolicy.coversDevice(profile.scope, deviceUDID: $0)
                }
                return SigningComponentCheck.Profile(
                    facts: SigningPolicy.ProfileMatchFacts(
                        identifier: profile.identifier, expiration: profile.expiration,
                        containsCertificate: profile.certificates.contains(identity.certificate)),
                    deviceCovered: covers, team: profile.team,
                    grantsIncreasedMemory: profile.grantsIncreasedMemory)
            }
            let facts = checks.map(\.facts)
            result.pendingProfileChecks = checks
            let diagnosis = SigningPolicy.diagnoseProfile(
                componentID: pending.bundleID, profiles: facts, now: now)
            result.pendingDiagnosis = diagnosis == .ok ? nil : diagnosis
            let candidates = SigningPolicy.renameCandidates(
                mainID: pending.bundleID, profiles: facts, now: now)
            result.pendingRenameCandidates = SigningComponentCheck.prioritize(
                candidates, pending: pending, profiles: checks, now: now)
        }
        // Older builds could file a verified self-update as another app.
        // Leave the historical files intact, but never schedule them as peers.
        result.signedApps = signedApps().filter { $0.bundleID != SigningPolicy.aurora }
        result.registryUnreadable = fm.fileExists(atPath: registryURL.path)
            && (try? PropertyListDecoder().decode(
                [SignedAppRecord].self, from: Data(contentsOf: registryURL))) == nil
        result.pendingRenewalUnreadable = fm.fileExists(atPath: pendingURL.path)
            && pending() == nil
        result.cacheMissingIDs = Set(result.signedApps
            .filter { !fm.fileExists(atPath: storedIPA($0.bundleID).path) }
            .map(\.bundleID))
        return result
    }

    /// Measures the saved material against the installed
    /// package shape. Grants come from the parsed profiles
    /// themselves; a wildcard match grants nothing extra.
    private func capabilityFacts(material: SigningMaterial?,
                                 overview: SigningOverview, identity: SigningIdentity?,
                                 profiles: [SigningProfile])
        -> SigningPolicy.CapabilityFacts? {
        guard let variant = overview.displayVariant else { return nil }
        let now = Date()
        let matching = profiles.filter { profile in
            identity.map { profile.certificates.contains($0.certificate) } ?? false
        }
        let usable = matching.filter { $0.expiration > now }
        // Same UDID sources the import gate used, with the
        // persisted import UDID first so capability answers
        // match import decisions after a restart.
        let udid = [material?.deviceUDID, overview.appleIDDeviceUDID,
                    material?.team?.deviceUDID]
            .compactMap { $0 }.first { DeveloperTeam.isValidDeviceUDID($0) }
        func covers(_ profile: SigningProfile) -> Bool {
            profile.provisionsAllDevices
                || udid.map { SigningPolicy.coversDevice(profile.scope, deviceUDID: $0) }
                    ?? false
        }
        func profile(for id: String) -> SigningProfile? {
            usable.filter { SigningPolicy.matches(pattern: $0.identifier, id: id) }
                .max { $0.expiration < $1.expiration }
        }
        let componentProfiles = overview.renewalIDs.map { profile(for: $0) }
        let coversComponents = overview.variant != nil && !componentProfiles.isEmpty
            && (overview.installed.map { installed in
                guard Set(installed.identifiers.keys) == overview.renewalIDs else { return false }
                return componentProfiles.allSatisfy { profile in
                    guard let profile, let identity else { return false }
                    return profile.team == installed.team && covers(profile)
                        && min(profile.expiration, identity.validUntil) > installed.expiry
                }
            } ?? false)
        // Same entitlement rule signing applies, per
        // component profile, for this package shape.
        let grantsSatisfied = componentProfiles.allSatisfy { profile in
            guard let profile else { return false }
            return (try? profile.checkEntitlements(
                allowMissingTunnel: false, variant: variant)) != nil
        }
        // Saved profile evidence is not a permission for the running install.
        let mainProfile = profile(for: overview.installedLayout?.host ?? SigningPolicy.aurora)
        let shareProfile = profile(for: overview.installedLayout?.byRole[.share] ?? SigningPolicy.shareID)
        let tunnelProfile = profile(for: overview.installedLayout?.byRole[.tunnel] ?? SigningPolicy.tunnelID)
        let mainGroups = InstalledGroupPlan.validGroups(mainProfile?.grantedAppGroups ?? [])
        let shareGroups = InstalledGroupPlan.validGroups(shareProfile?.grantedAppGroups ?? [])
        return SigningPolicy.CapabilityFacts(
            variant: variant,
            identityValid: (identity?.validUntil ?? .distantPast) > now,
            hasUsableProfile: usable.contains { covers($0) },
            coversInstalledComponents: coversComponents,
            mainGrantsPacketTunnel: mainProfile?.grantsPacketTunnel ?? false,
            tunnelGrantsPacketTunnel: mainProfile?.team == tunnelProfile?.team &&
                tunnelProfile?.grantsPacketTunnel == true,
            mainGrantsSharedGroup: !mainGroups.isEmpty,
            shareGrantsSharedGroup: mainProfile?.team == shareProfile?.team &&
                !mainGroups.isDisjoint(with: shareGroups),
            coversDevice: !usable.isEmpty && usable.allSatisfy { covers($0) },
            componentGrantsSatisfied: grantsSatisfied)
    }

    /// Merge profile sets without duplicates: same profile UUID
    /// (or identical bytes when unparseable) keeps the newer entry.
    nonisolated static func mergedProfiles(existing: [Data], adding: [Data]) -> [Data] {
        var result: [Data] = []
        var seen: Set<String> = []
        for raw in adding + existing {
            let key = (try? SigningProfile(data: raw)).map { "uuid:" + $0.uuid }
                ?? "data:" + raw.base64EncodedString()
            if seen.insert(key).inserted { result.append(raw) }
        }
        return result
    }

    /// This device's UDID from the best available source:
    /// the value the user just confirmed, the team being
    /// saved, the saved team, or the saved Apple ID account.
    private func effectiveUDID(_ supplied: String?, team: DeveloperTeam?,
                               existing: SigningMaterial?) -> String? {
        [supplied, team?.deviceUDID, existing?.deviceUDID,
         existing?.team?.deviceUDID,
         SigningStorage.loadAccount()?.deviceUDID]
            .compactMap { $0 }
            .first { DeveloperTeam.isValidDeviceUDID($0) }
    }

    /// Package shape for import-time entitlement checks,
    /// read from the installed bundle's component list —
    /// never from the team type. A tunnel profile always
    /// checks as Full (it only exists in that shape, and
    /// preparing Full material on a Free install must not
    /// be rejected); other apps are unaffected by variant.
    private func importVariant(for profile: SigningProfile) -> SigningPolicy.BuildVariant {
        if profile.identifier == SigningPolicy.tunnelID { return .full }
        guard SigningPolicy.requiredIDs.contains(profile.identifier) else { return .full }
        do {
            if let variant = try BundleSigner.variant(in: Bundle.main.bundleURL) {
                return variant
            }
        } catch { /* fall through to the Free shape */ }
        return .free
    }

    /// Import gate shared by both save paths: one team across
    /// the batch and every profile covering this device.
    /// Failure saves nothing.
    private func checkImport(_ parsed: [SigningProfile], deviceUDID: String?) throws {
        switch SigningPolicy.checkProfiles(parsed.map(\.scope), deviceUDID: deviceUDID) {
        case .ok: return
        case .teamMismatch: throw SigningLocalError.profileTeamMismatch
        case .deviceMismatch: throw SigningLocalError.profileDeviceMismatch
        case .deviceUnknown: throw SigningLocalError.profileDeviceUnknown
        }
    }

    /// Saves signing material and returns the saved profile count.
    /// Re-saving the same certificate with no (or only some)
    /// profiles merges with the profiles already stored instead
    /// of silently wiping them; a different certificate starts
    /// fresh because old profiles cannot match it. The team key
    /// is likewise kept when the same certificate is re-saved
    /// without one.
    @discardableResult
    func configure(archive: Data, password: String, profiles: [Data], team: DeveloperTeam?,
                   deviceUDID: String? = nil) throws -> Int {
        guard !busy, pending() == nil else { throw SigningLocalError.renewalPending }
        let identity = try SigningIdentity(archive: archive, password: password)
        try SigningPolicy.checkIdentityNotExpired(validUntil: identity.validUntil)
        let existing = try SigningStorage.loadIfPresent()
        let udid = effectiveUDID(deviceUDID, team: team, existing: existing)
        // Newly supplied profiles must be usable and pass the
        // team/device gate before anything is saved.
        var fresh: [SigningProfile] = []
        for raw in profiles {
            guard let profile = try? SigningProfile(data: raw) else {
                throw SigningFailure.untrustedProfile
            }
            guard profile.expiration > Date() else { throw SigningFailure.expired }
            guard profile.certificates.contains(identity.certificate) else {
                throw SigningFailure.profileMismatch
            }
            try profile.checkEntitlements(
                allowMissingTunnel: true,
                variant: importVariant(for: profile))
            fresh.append(profile)
        }
        try checkImport(fresh, deviceUDID: udid)
        // Re-exporting a P12 changes the wrapper (including its password
        // and salt), not necessarily the actual signing certificate.
        let sameCertificate = (try? existing?.identity().certificate) == identity.certificate
        let merged = sameCertificate
            ? Self.mergedProfiles(existing: existing?.profiles ?? [], adding: profiles)
            : profiles
        // Merged-in older profiles that expired, no longer
        // match, belong to another team or do not cover this
        // device are dropped rather than blocking the save
        // (the returned count surfaces it).
        var usable: [Data] = []
        for raw in merged {
            let isNew = profiles.contains(raw)
            guard let profile = try? SigningProfile(data: raw),
                  profile.expiration > Date(),
                  profile.certificates.contains(identity.certificate),
                  fresh.isEmpty || profile.team == fresh[0].team,
                  udid.map({ SigningPolicy.coversDevice(profile.scope, deviceUDID: $0) }) ?? true
            else {
                // Fresh profiles were fully validated above and
                // passed the team/device gate, so failing here
                // means a merged-in older profile: drop it
                // instead of blocking the save.
                if isNew { throw SigningFailure.profileMismatch }
                continue
            }
            do {
                try profile.checkEntitlements(
                    allowMissingTunnel: true,
                    variant: importVariant(for: profile))
            } catch {
                if isNew { throw error }
                continue
            }
            usable.append(raw)
        }
        let material = SigningMaterial(
            archive: archive, password: password, profiles: usable,
            team: team, deviceUDID: udid, importedIdentity: true)
        try SigningStorage.save(material)
        return usable.count
    }

    /// Adds profiles to the already-saved certificate without
    /// re-importing the .p12. Returns the saved profile count.
    @discardableResult
    func addProfiles(_ profiles: [Data], deviceUDID: String? = nil) throws -> Int {
        guard !busy, pending() == nil else { throw SigningLocalError.renewalPending }
        guard !profiles.isEmpty else { throw SigningLocalError.missingAccountOrProfiles }
        var material = try SigningStorage.load()
        let identity = try material.identity()
        try SigningPolicy.checkIdentityNotExpired(validUntil: identity.validUntil)
        var fresh: [SigningProfile] = []
        for raw in profiles {
            let profile = try SigningProfile(data: raw)
            guard profile.expiration > Date() else { throw SigningFailure.expired }
            guard profile.certificates.contains(identity.certificate) else {
                throw SigningFailure.profileMismatch
            }

            try profile.checkEntitlements(
                allowMissingTunnel: true,
                variant: importVariant(for: profile))
            fresh.append(profile)
        }
        let udid = effectiveUDID(deviceUDID, team: nil, existing: material)
        try checkImport(fresh, deviceUDID: udid)
        material.profiles = Self.mergedProfiles(existing: material.profiles, adding: profiles)
            .filter { raw in
                guard let profile = try? SigningProfile(data: raw),
                      profile.expiration > Date(),
                      profile.certificates.contains(identity.certificate),
                      profile.team == fresh[0].team,
                      udid.map({ SigningPolicy.coversDevice(profile.scope, deviceUDID: $0) }) ?? true
                else { return false }
                return (try? profile.checkEntitlements(
                    allowMissingTunnel: true,
                    variant: importVariant(for: profile))) != nil
            }
        material.deviceUDID = udid
        try SigningStorage.save(material)
        return material.profiles.count
    }

    /// Logs in with a free Apple ID and saves the resulting certificate
    /// and profiles as the signing material. The password itself is kept
    /// only in the Keychain account record, for later renewals.
    func configureAppleID(username: String, password: String, deviceUDID: String, server: String,
                          signingTarget: PendingImport? = nil,
                          twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String,
                          chooseTeam: @escaping @Sendable ([AppleTeam]) async throws -> String,
                          progress: @escaping @Sendable (String) -> Void)
        async throws -> (teamIsFree: Bool, appGroupGranted: Bool) {
        guard !busy, pending() == nil else { throw SigningLocalError.renewalPending }
        busy = true
        defer { busy = false }
        let existingAccount = try SigningStorage.loadAccountIfPresent()
        let prior = try SigningStorage.loadIfPresent()
        let state = existingAccount.flatMap { $0.state.server == server ? $0.state : nil }
            ?? AnisetteState(server: server)
        let existing = existingMaterial()

        // Identity is not committed before sign-in and
        // provisioning both succeed: saving the new account up
        // front would pair the new username with the old team
        // ID and read as "signed in" after a failed attempt.
        // Anisette state provisioned during the attempt is
        // still kept (see onState below) so a failed or
        // cancelled try does not re-provision from scratch: it
        // updates only the state field of the saved record, or
        // a placeholder with an empty team (never treated as
        // signed in) when no account exists yet. The old
        // username, password and team stay untouched on
        // failure; the final account is committed with the
        // provision result.
        // Request only the installed package's components,
        // and keep the team that signed this install when the
        // account has several (never silently prefer free).
        let installedTeam = (try? BundleSigner.receipt(in: Bundle.main.bundleURL))?.team
        let requestedIDs: [String]
        if let signingTarget {
            let pending = try verifiedPending(signingTarget)
            requestedIDs = try pending.accountTargets(hostID: Bundle.main.bundleIdentifier)
        } else {
            requestedIDs = try installedComponentIDs()
        }
        let result = try await AppleIDProvisioner.provision(
            username: username, password: password, deviceUDID: deviceUDID,
            bundleIDs: requestedIDs,
            appGroup: signingTarget == nil ? SigningPolicy.sharedGroup : nil,
            state: state, existing: existing,
            installedTeamID: installedTeam,
            onState: { updated in
                if var account = SigningStorage.loadAccount() {
                    account.state = updated
                    try? SigningStorage.saveAccount(account)
                } else {
                    // Placeholder keeps only the anisette
                    // state: a failed or cancelled login must
                    // not persist the entered credentials.
                    try? SigningStorage.saveAccount(AppleIDAccount(
                        username: "", password: "", deviceUDID: deviceUDID,
                        teamID: "", teamIsFree: nil, state: updated))
                }
            },
            twoFactor: twoFactor, chooseTeam: chooseTeam, progress: progress)
        // Keep other apps' profiles when the same certificate was reused;
        // a fresh certificate invalidates them anyway.
        let signingIdentity = try SigningIdentity(archive: result.archive, password: result.archivePassword)
        let sameCertificate = (try? prior?.identity().certificate) == signingIdentity.certificate
        let kept = sameCertificate ? (prior?.profiles ?? []) : []
        let freshIDs = Set(try result.profiles.map { try SigningProfile(data: $0).identifier })
        let material = SigningMaterial(
            archive: result.archive, password: result.archivePassword,
            profiles: kept.filter { raw in
                guard let profile = try? SigningProfile(data: raw),
                      profile.team == result.teamID,
                      profile.expiration > Date(),
                      profile.certificates.contains(signingIdentity.certificate),
                      SigningPolicy.coversDevice(profile.scope, deviceUDID: deviceUDID) else { return false }
                return !freshIDs.contains(profile.identifier)
            } + result.profiles,
            team: nil, deviceUDID: deviceUDID, importedIdentity: false)

        try SigningStorage.commit(
            material: material,
            account: AppleIDAccount(
                username: username, password: password, deviceUDID: deviceUDID,
                teamID: result.teamID, teamIsFree: result.teamIsFree, state: result.state),
            priorMaterial: prior,
            // Rollback restores the record as it stands now,
            // including anisette state kept during the attempt,
            // never the new identity.
            priorAccount: SigningStorage.loadAccountIfPresent())
        return (result.teamIsFree, result.appGroupGranted)
    }

    func forgetAppleID() throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try SigningStorage.eraseAccount()
    }

    /// Live App ID quota for the saved Apple ID account. The
    /// records come from Apple's `listAppIds` answer during
    /// this call; the per-identifier expiry map is read from
    /// the profiles already saved on this device (Apple's
    /// App ID list itself carries no expiry). Throws when no
    /// usable account is saved or the query fails — callers
    /// must show that error, never a cached or assumed count.
    func appIDQuota(twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String)
        async throws -> (records: [AppleAppIDRecord], teamIsFree: Bool,
                         profileExpiryByID: [String: Date]) {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard let account = SigningStorage.loadAccount(),
              !account.username.isEmpty, !account.teamID.isEmpty else {
            throw AppleIDError.localValidation("username")
        }
        busy = true
        defer { busy = false }
        let result = try await AppleIDProvisioner.appIDQuota(
            username: account.username, password: account.password,
            deviceUDID: account.deviceUDID, teamID: account.teamID,
            state: account.state,
            onState: { updated in
                if var saved = SigningStorage.loadAccount() {
                    saved.state = updated
                    try? SigningStorage.saveAccount(saved)
                }
            },
            twoFactor: twoFactor)
        var expiryByID: [String: Date] = [:]
        if let material = try? SigningStorage.load() {
            for raw in material.profiles {
                guard let profile = try? SigningProfile(data: raw) else { continue }
                if let known = expiryByID[profile.identifier] {
                    expiryByID[profile.identifier] = min(known, profile.expiration)
                } else {
                    expiryByID[profile.identifier] = profile.expiration
                }
            }
        }
        return (result.records, result.teamIsFree, expiryByID)
    }

    private func existingMaterial() -> (archive: Data, password: String, teamID: String)? {
        guard let account = SigningStorage.loadAccount(),
              let material = try? SigningStorage.load() else { return nil }
        return (material.archive, material.password, account.teamID)
    }

    /// Re-runs the Apple ID flow for the given bundle identifiers and
    /// merges the fresh profiles into the saved material. Used by
    /// renewal and by signing other apps whose profile is missing.
    private func refreshAppleIDProfiles(bundleIDs: [String], appGroup: String?,
                                        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String,
                                        report: @escaping @Sendable (String) -> Void) async throws {
        // Reject oversize requests before contacting the provisioner.
        // Do not truncate the inventory used to inspect an update.
        guard (1...12).contains(bundleIDs.count) else { throw SigningPackageIssue.componentCount }
        guard let account = try SigningStorage.loadAccountIfPresent(), !account.teamID.isEmpty else {
            throw SigningLocalError.missingAccountOrProfiles
        }
        let prior = try SigningStorage.load()
        guard prior.allowsAccountRefresh else { throw SigningLocalError.missingAccountOrProfiles }
        // Same commit rule as sign-in: a failed refresh leaves
        // the saved identity and material exactly as they were.
        // Only the anisette state is kept during the attempt,
        // so a failure does not force re-provisioning.
        let result = try await AppleIDProvisioner.provision(
            username: account.username, password: account.password,
            deviceUDID: account.deviceUDID, bundleIDs: bundleIDs, appGroup: appGroup,
            state: account.state, existing: existingMaterial(),
            preferredTeamID: account.teamID,
            installedTeamID: (try? BundleSigner.receipt(in: Bundle.main.bundleURL))?.team,
            onState: { updated in
                if var saved = SigningStorage.loadAccount() {
                    saved.state = updated
                    try? SigningStorage.saveAccount(saved)
                }
            },
            twoFactor: twoFactor, progress: report)
        var material = prior
        let refreshed = try SigningIdentity(archive: result.archive, password: result.archivePassword)
        if (try? prior.identity().certificate) != refreshed.certificate || result.teamID != account.teamID {
            material.profiles = []
            material.team = nil
        }
        material.archive = result.archive
        material.password = result.archivePassword
        let freshIDs = Set(try result.profiles.map { try SigningProfile(data: $0).identifier })
        material.profiles = material.profiles.filter { raw in
            guard let profile = try? SigningProfile(data: raw),
                  profile.team == result.teamID,
                  profile.expiration > Date(),
                  profile.certificates.contains(refreshed.certificate),
                  SigningPolicy.coversDevice(profile.scope, deviceUDID: account.deviceUDID) else { return false }
            return !freshIDs.contains(profile.identifier)
        } + result.profiles
        material.deviceUDID = account.deviceUDID
        var saved = account
        saved.teamID = result.teamID
        saved.teamIsFree = result.teamIsFree
        saved.state = result.state
        try SigningStorage.commit(material: material, account: saved,
                                  priorMaterial: prior,
                                  priorAccount: SigningStorage.loadAccountIfPresent())
    }

    func forget() throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try SigningStorage.erase()
    }

    func importIPA(_ url: URL, strippingProtectedExtensions: Set<String> = []) throws {
        try importPackage(from: url, handoff: nil,
                          strippingProtectedExtensions: strippingProtectedExtensions)
    }

    /// File URL of the package currently staged as the pending
    /// import, or nil when the pending area is empty. Callers
    /// that hand this URL out (share/export) must pair it with
    /// the pending identity from the overview, so a replaced
    /// pending package is never shared under a stale name.
    func pendingPackageURL() -> URL? {
        guard pendingStore.current() != nil,
              fm.fileExists(atPath: pendingStore.packageURL.path) else { return nil }
        return pendingStore.packageURL
    }

    /// Builds the one-shot export package for the bound
    /// (imported) certificate. The saved .p12 archive is copied
    /// byte-for-byte — it keeps the password saved with it, which
    /// is verified by opening the identity with that password
    /// before anything is written — and every saved profile is
    /// added under its own UUID name, the same layout the
    /// certificate-import path accepts back. Nothing is exported
    /// for account-obtained material: only an explicitly imported
    /// certificate is "the bound certificate" here.
    func boundCertificateExport() throws -> BoundCertificateExport {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        let material = try SigningStorage.load()
        guard material.importedIdentity == true else {
            throw SigningLocalError.missingAccountOrProfiles
        }
        // Opening the identity proves the saved archive parses
        // with the saved password, so the exported pair is known
        // to belong together before it leaves the app.
        let identity = try material.identity()
        guard !material.profiles.isEmpty else {
            throw SigningLocalError.missingAccountOrProfiles
        }
        var entries: [(name: String, data: Data)] = [
            (BoundCertificateExport.archiveEntryName, material.archive)
        ]
        var teamID: String?
        // Every exported profile is re-verified against the
        // identity it leaves with: an unparseable, expired or
        // foreign-certificate profile must fail the whole
        // export closed instead of travelling under a fallback
        // name as if it were part of the set — the receiver
        // would import it back as trusted material.
        for raw in material.profiles {
            guard let profile = try? SigningProfile(data: raw) else {
                throw SigningFailure.untrustedProfile
            }
            guard profile.expiration > Date() else { throw SigningFailure.expired }
            guard profile.certificates.contains(identity.certificate) else {
                throw SigningFailure.profileMismatch
            }
            entries.append((profile.uuid + ".mobileprovision", raw))
            if teamID == nil { teamID = profile.team }
        }
        let directory = fm.temporaryDirectory
            .appendingPathComponent("Certificate-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let target = directory.appendingPathComponent(BoundCertificateExport.fileName)
        do {
            let archive = try Archive(url: target, accessMode: .create)
            for entry in entries {
                let data = entry.data
                try archive.addEntry(with: entry.name, type: .file,
                                     uncompressedSize: Int64(data.count),
                                     compressionMethod: .deflate) { position, size in
                    let start = Int(position)
                    let end = min(start + size, data.count)
                    guard start < end else { return Data() }
                    return data.subdata(in: start..<end)
                }
            }
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
        return BoundCertificateExport(
            directory: directory, password: material.password,
            teamID: teamID, profileCount: material.profiles.count)
    }

    /// OTA 官方更新包的移交导入：与普通导入同一条管线，
    /// 唯一区别在自家包守卫处——出示有效移交凭据且逐项
    /// 核对通过时放行（见 verifyOTAUpdateHandoff），其余
    /// 情形与普通导入完全一致，照旧 useRenewal 拒绝。
    func importOTAUpdateIPA(_ url: URL, credential: OTAUpdateHandoffCredential) throws {
        try importPackage(from: url, handoff: credential)
    }

    private func importPackage(from url: URL, handoff: OTAUpdateHandoffCredential?,
                               strippingProtectedExtensions: Set<String> = []) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        // A verified OTA update package is never altered at
        // import: the protected-extension strip set only exists
        // on the plain manual path.
        let stripSet = handoff == nil ? strippingProtectedExtensions : []
        // Each I/O step wraps its own unclassified errors with
        // the step name (SigningImportStepError); errors that
        // already carry dedicated copy pass through untouched.
        try SigningImportStepError.run(chinese: "准备存储", english: "prepare storage") {
            try SigningStorage.prepare()
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let staging = try SigningImportStepError.run(chinese: "复制到临时目录", english: "copy to staging") {
            try workDirectory()
        }
        defer { try? fm.removeItem(at: staging) }
        let copy = staging.appendingPathComponent("import.ipa")
        try SigningImportStepError.run(chinese: "复制到临时目录", english: "copy to staging") {
            guard let bytes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]).fileSize,
                  bytes > 0, bytes <= SigningArchive.maxIPAFileBytes else { throw SigningLocalError.importLimit }
            try copyForImport(from: url, to: copy)
        }
        let extracted = try SigningImportStepError.run(chinese: handoff == nil ? "解压安装包" : "解压更新包", english: "extract package") {
            try SigningArchive.extract(copy, in: staging,
                                       strippingProtectedExtensions: stripSet)
        }
        let app = extracted.app
        let strippedProtected = extracted.strippedProtectedExtensions
        let info = try SigningImportStepError.run(chinese: "检查器复核", english: "inspect package") {
            try DVTIPAPackageInspector.inspect(copy)
        }
        // The inspector reads only the main executable, so
        // this gate is the main-app refusal; protected
        // extensions were already resolved by the extract
        // above (stripped with confirmation, or proposed).
        guard !info.isFairPlayEncrypted else { throw SigningPackageIssue.protectedCode(info.bundleID) }
        guard SigningPolicy.validID(info.bundleID) else { throw SigningPackageIssue.bundleID }
        guard let version = info.version, !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw SigningPackageIssue.version }
        guard let build = info.build, !build.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw SigningPackageIssue.build }
        if handoff != nil && info.bundleID != SigningPolicy.aurora {
            throw OTAUpdateHandoffError.packageMismatch
        }
        if info.bundleID == Bundle.main.bundleIdentifier || SigningPolicy.requiredIDs.contains(info.bundleID) {
            // 自家包守卫：放行条件只有移交凭据，绝不以
            // bundle ID 本身为条件——没有凭据（普通手动
            // 导入、应用源、侧载追踪）照旧拒绝；验签通过
            // 后继续走下面同一条提交管线。
            guard let handoff else { throw SigningLocalError.useRenewal }
            try SigningImportStepError.run(chinese: "凭据校验", english: "verify handoff credential") {
                try verifyOTAUpdateHandoff(handoff, file: copy, app: app, bundleID: info.bundleID)
            }
        }
        let inventory = try SigningImportStepError.run(chinese: "核对主程序与扩展", english: "verify component inventory") {
            // Keep the separate authenticated update and bridge checks intact.
            if handoff != nil { return Self.componentIDs(in: app, fallback: info.bundleID) }
            let identifiers = try BundleSigner.componentIdentifiers(in: app)
            guard identifiers.first == info.bundleID else { throw SigningFailure.invalidPackage }
            return identifiers
        }
        // Commit only after the new package is fully staged
        // and validated; any failure keeps the previous
        // pending package and its displayed identity.
        try SigningImportStepError.run(chinese: "提交待导入区", english: "commit pending import") {
            try pendingStore.save(
                staged: copy,
                identity: PendingImport(bundleID: info.bundleID, version: version,
                                        build: build, importedAt: Date(), updateSHA256: handoff?.sha256,
                                        componentIDs: inventory,
                                        componentExtensionPoints: Self.componentExtensionPoints(in: app),
                                        sourceSHA256: handoff == nil ? try OTASHA256.fileDigest(copy) : nil,
                                        protectedStrippedPaths: strippedProtected.isEmpty ? nil : strippedProtected))
        }
    }

    /// Copies the picked/downloaded package into the staging
    /// directory. `copyItem` can be refused outright (notably
    /// EPERM on some security-scoped sources); on a POSIX-domain
    /// refusal, retry once with a streamed read/write copy
    /// before giving up. Any failure of the retry propagates.
    private func copyForImport(from source: URL, to destination: URL) throws {
        do {
            try fm.copyItem(at: source, to: destination)
        } catch {
            guard (error as NSError).domain == NSPOSIXErrorDomain else { throw error }
            try? fm.removeItem(at: destination)
            guard fm.createFile(atPath: destination.path, contents: nil) else {
                throw SigningLocalError.storage
            }
            let reader = try FileHandle(forReadingFrom: source)
            defer { try? reader.close() }
            let writer = try FileHandle(forWritingTo: destination)
            defer { try? writer.close() }
            while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
                try writer.write(contentsOf: chunk)
            }
        }
    }

    /// 窄例外的全部核对（任一不过即以具体原因拒绝，
    /// 待导入区保持原样）：
    /// 1. 消费凭据——凭据必须与待导入文件逐项对上
    ///    （文件 SHA-256、清单 sequence、包型），未过期、
    ///    未用过；消费成功即作废，之后每一步失败都要
    ///    回更新页重新校验下载、重新签发。
    /// 2. R4 包型——包内实际组件集按严格集合判定包型，
    ///    必须与凭据包型一致，未知组合失败关闭。
    /// 3. R2/R3 条款——按续签通道同口径：已存签名材料
    ///    的团队须与已安装收据团队一致，且描述文件/证书
    ///    须能把有效期延到收据到期之后并覆盖包内全部
    ///    组件（判定逻辑在 OTAHandoffTerms）。
    private func verifyOTAUpdateHandoff(_ credential: OTAUpdateHandoffCredential,
                                        file: URL, app: URL, bundleID: String) throws {
        let digest = try OTASHA256.fileDigest(file)
        if let rejection = OTAUpdateHandoffRegistry.shared.consume(credential, fileSHA256: digest) {
            throw rejection
        }
        let components = Set(Self.componentIDs(in: app, fallback: bundleID))
        guard let actual = OTAPackageVariant.installed(componentIDs: components) else {
            throw OTAUpdateHandoffError.variantUnverifiable
        }
        guard credential.variant.accepts(installed: actual) else {
            throw OTAUpdateHandoffError.variantMismatch
        }
        try verifyUpdateMaterial(components: components)
    }

    /// Download-time precheck for the OTA update path: the
    /// same material terms the import-time verification
    /// applies (`verifyUpdateMaterial`), judged against the
    /// component set the manifest's variant will bring, plus
    /// one check that only makes sense before the download —
    /// the saved profiles must cover this device, or the
    /// signed result could never install here. Returns the
    /// rejection instead of throwing, and consumes nothing:
    /// no handoff credential exists yet at this point, and
    /// the import-time verification still runs in full when
    /// the package actually arrives.
    func otaUpdateMaterialRejection(variant: OTAPackageVariant) -> OTAUpdateHandoffError? {
        let buildVariant: SigningPolicy.BuildVariant = variant == .free ? .free : .full
        let components = SigningPolicy.componentIDs(variant: buildVariant)
        do {
            try verifyUpdateMaterial(components: components)
        } catch let rejection as OTAUpdateHandoffError {
            return rejection
        } catch {
            return .receiptUnavailable
        }
        guard let material = try? SigningStorage.load(),
              let profiles = try? material.profiles.map({ try SigningProfile(data: $0) })
        else { return nil }
        let udid = (try? DVTPairingStore().loadPeerDevice())?.udid ?? material.deviceUDID
        guard let udid else { return nil }
        switch SigningPolicy.checkProfiles(profiles.map(\.scope), deviceUDID: udid) {
        case .deviceMismatch, .deviceUnknown:
            return .deviceNotCovered
        case .teamMismatch:
            return .teamMismatch
        case .ok:
            return nil
        }
    }

    private func verifyUpdateMaterial(components: Set<String>) throws {
        guard let material = try? SigningStorage.load(),
              let identity = try? material.identity() else {
            throw OTAUpdateHandoffError.missingMaterial
        }
        guard let receipt = try? BundleSigner.receipt(in: Bundle.main.bundleURL) else {
            throw OTAUpdateHandoffError.receiptUnavailable
        }
        let profiles = (try? material.profiles.map { try SigningProfile(data: $0) })?
            .map {
                OTAHandoffProfileTerms(identifier: $0.identifier, team: $0.team,
                                       expiration: $0.expiration,
                                       containsIdentityCertificate: $0.certificates.contains(identity.certificate))
            } ?? []
        if let rejection = OTAHandoffTerms.rejection(
            profiles: profiles, identityValidUntil: identity.validUntil,
            receiptTeam: receipt.team, receiptExpiry: receipt.expiry,
            requiredComponents: components) {
            throw rejection
        }
    }

    /// Main Info.plist of the pending import, for the
    /// enhancement preview and the plist editor. The
    /// identity is re-checked against the pending record so
    /// the preview can never describe a different package
    /// than the one that will be signed.
    func pendingInfoPlist() throws -> [String: Any] {
        guard let pending = pendingImport() else {
            throw SigningLocalError.invalidArchive
        }
        let info = try SigningArchive.readInfoPlist(
            fromIPA: pendingStore.packageURL)
        guard info["CFBundleIdentifier"] as? String == pending.bundleID else {
            throw SigningLocalError.invalidArchive
        }
        return info
    }

    /// Moves `staged` into the destination directory first,
    /// then swaps it over `destination`. The old file is
    /// removed only by the swap itself, so a failed move or
    /// swap leaves it byte-for-byte intact.
    nonisolated static func replaceFile(at destination: URL, with staged: URL) throws {
        let fm = FileManager.default
        let incoming = destination.deletingLastPathComponent()
            .appendingPathComponent(".incoming-" + UUID().uuidString)
        try fm.moveItem(at: staged, to: incoming)
        do {
            if fm.fileExists(atPath: destination.path) {
                do {
                    _ = try fm.replaceItemAt(destination, withItemAt: incoming)
                } catch {
                    // replaceItemAt can be refused (notably
                    // EPERM) on files carrying data-protection
                    // or provenance state the swap dislikes.
                    // Fall back to a manual swap with the same
                    // commit semantics: move the old file aside,
                    // move the new one in, delete the old file
                    // only after the new one is in place; if the
                    // move-in fails, roll the old file back.
                    let aside = destination.deletingLastPathComponent()
                        .appendingPathComponent(".replaced-" + UUID().uuidString)
                    try fm.moveItem(at: destination, to: aside)
                    do {
                        try fm.moveItem(at: incoming, to: destination)
                    } catch {
                        try? fm.moveItem(at: aside, to: destination)
                        throw error
                    }
                    try? fm.removeItem(at: aside)
                }
            } else {
                try fm.moveItem(at: incoming, to: destination)
            }
        } catch {
            try? fm.removeItem(at: incoming)
            throw error
        }
    }

    /// Local, file-only operation. Never provisions, calls the installer, writes
    /// renewal state or touches the imported original. The archive contains the
    /// signed Payload only, never the identity or temporary input.
    func signedFile(for snapshot: PendingImport) throws -> LocalSignedIPA {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard pending() == nil else { throw SigningLocalError.renewalPending }
        let selected = try stageTagged(.materialSelection, snapshot.bundleID) {
            try verifiedPending(snapshot)
        }
        guard selected.permitsFileExport(host: Bundle.main.bundleIdentifier),
              let digest = selected.sourceSHA256, let ids = selected.componentIDs else {
            throw SigningStageError(
                stage: .materialSelection, componentID: snapshot.bundleID,
                underlying: SigningLocalError.staleTask)
        }
        busy = true
        defer { busy = false }
        let material = try stageTagged(.materialSelection, snapshot.bundleID) {
            try SigningStorage.load()
        }
        guard material.importedIdentity == true else {
            throw SigningStageError(
                stage: .materialSelection, componentID: snapshot.bundleID,
                underlying: SigningLocalError.missingAccountOrProfiles)
        }
        let identity = try stageTagged(.materialSelection, snapshot.bundleID) {
            try material.identity()
        }
        try stageTagged(.materialSelection, snapshot.bundleID) {
            try SigningPolicy.checkIdentityNotExpired(validUntil: identity.validUntil)
        }
        let profiles = try stageTagged(.materialSelection, snapshot.bundleID) {
            try material.profiles.map { try SigningProfile(data: $0) }
        }
        guard !profiles.isEmpty else {
            throw SigningStageError(
                stage: .materialSelection, componentID: snapshot.bundleID,
                underlying: SigningLocalError.missingAccountOrProfiles)
        }
        try stageTagged(.deviceGate, snapshot.bundleID) {
            try checkImport(profiles, deviceUDID: material.deviceUDID)
        }
        let staging = try workDirectory()
        defer { try? fm.removeItem(at: staging) }
        try Task.checkCancellation()
        let source = staging.appendingPathComponent("input.ipa")
        try fm.copyItem(at: pendingStore.packageURL, to: source)
        guard try OTASHA256.fileDigest(source) == digest else {
            throw SigningStageError(
                stage: .materialSelection, componentID: selected.bundleID,
                underlying: SigningLocalError.staleTask)
        }
        let app = try SigningArchive.extract(
            source, in: staging,
            strippingProtectedExtensions: Set(selected.protectedStrippedPaths ?? [])).app
        let actual = try stageTagged(.materialSelection, selected.bundleID) {
            try BundleSigner.componentIdentifiers(in: app)
        }
        guard actual.first == selected.bundleID, actual.count == ids.count, Set(actual) == Set(ids) else {
            throw SigningStageError(
                stage: .materialSelection, componentID: selected.bundleID,
                underlying: SigningLocalError.staleTask)
        }
        try Task.checkCancellation()
        let receipt = try BundleSigner.sign(copy: app, identity: identity, profiles: profiles)
        // File export does not support stripping in this phase:
        // there is no strip parameter on this path, and the
        // full-set assertion below compares the receipt against
        // the pending import's original component inventory, so
        // a package signed without any component fails here
        // explicitly instead of exporting silently incomplete.
        guard receipt == (try stageTagged(.receiptReadback, selected.bundleID) {
                  try BundleSigner.receipt(in: app, identity: identity)
              }),
              Set(receipt.identifiers.keys) == Set(ids), receipt.expiry > Date(),
              receipt.version == selected.version, receipt.build == selected.build else {
            throw SigningStageError(
                stage: .workerVerification, componentID: selected.bundleID,
                underlying: SigningLocalError.installUnverified)
        }
        let output = LocalSignedIPA(directory: try workDirectory())
        try SigningArchive.package(app, at: output.url, receipt: receipt, bundleID: selected.bundleID)
        try Task.checkCancellation()
        return output
    }

    private func workDirectory() throws -> URL {
        let staging = fm.temporaryDirectory.appendingPathComponent("Signing-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return staging
    }

    /// Bundle identifiers of the main app and its embedded extensions,
    /// so Apple ID provisioning can request a profile for each.
    nonisolated static func hasEveryProfile(components: [String], eligiblePatterns: [String]) -> Bool {
        !components.isEmpty && components.allSatisfy { component in
            eligiblePatterns.contains { SigningPolicy.matches(pattern: $0, id: component) }
        }
    }

    /// NSExtensionPointIdentifier for every embedded extension,
    /// keyed by component ID. Read from each .appex Info.plist —
    /// never inferred from the identifier or file name.
    static func componentExtensionPoints(in app: URL) -> [String: String] {
        var points: [String: String] = [:]
        let fm = FileManager.default
        guard let files = fm.enumerator(at: app, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return points
        }
        for case let file as URL in files where file.pathExtension == "appex" && file != app {
            guard let data = try? Data(contentsOf: file.appendingPathComponent("Info.plist")),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: Any],
                  let identifier = info["CFBundleIdentifier"] as? String,
                  SigningPolicy.validID(identifier),
                  let meta = info["NSExtension"] as? [String: Any],
                  let point = meta["NSExtensionPointIdentifier"] as? String else { continue }
            points[identifier] = point
        }
        return points
    }

    /// Removes the user-confirmed extensions from the extracted
    /// copy, before plugin injection and before signing. The
    /// original package file is never touched. Fail-closed at
    /// every step: a main app that itself declares an extension
    /// host, a tunnel extension in the set, a component set that
    /// drifted from the task's expectation, or a post-strip set
    /// that is not exactly (original − strip) all abort with
    /// nothing signed.
    /// `expectedIDs` is the task's original component inventory
    /// for manual installs; renewal passes nil because its cache
    /// may already be the stripped (transformed) package, in
    /// which case already-absent IDs in the recorded set are the
    /// expected state, not drift.
    func stripComponents(_ stripIDs: [String], from app: URL, mainID: String,
                         expectedIDs: [String]?) throws {
        let strip = Set(stripIDs)
        guard !strip.isEmpty, !strip.contains(mainID) else { throw SigningLocalError.staleTask }
        // Fail-closed NSExtension check: extensions are not listed
        // in the main Info.plist, so a top-level NSExtension dict
        // there means the main app is itself an extension host —
        // refuse to strip rather than rewriting its plist.
        let mainInfoURL = app.appendingPathComponent("Info.plist")
        guard let mainData = try? Data(contentsOf: mainInfoURL),
              let mainInfo = try? PropertyListSerialization.propertyList(from: mainData, format: nil)
                as? [String: Any] else { throw SigningFailure.invalidPackage }
        guard mainInfo["NSExtension"] == nil else { throw SigningLocalError.mainAppHostsExtension }
        // Worker-layer tunnel ban (the UI/helper layer is the
        // first): read the points from the package itself, not
        // from any UI-supplied table.
        let points = Self.componentExtensionPoints(in: app)
        for id in strip where SigningComponentCheck.extensionPointIsTunnel(points[id]) {
            throw SigningLocalError.stripTunnelForbidden
        }
        let before = try BundleSigner.componentIdentifiers(in: app)
        guard before.first == mainID else { throw SigningFailure.invalidPackage }
        if let expectedIDs {
            guard before.count == expectedIDs.count, Set(before) == Set(expectedIDs),
                  strip.isSubset(of: Set(before)) else { throw SigningLocalError.staleTask }
        }
        // Locate each extension by the ID in its own Info.plist,
        // never by file name (same inventory rule as the engine).
        var pathByID: [String: URL] = [:]
        if let files = fm.enumerator(at: app, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let file as URL in files where file.pathExtension == "appex" && file != app {
                guard let data = try? Data(contentsOf: file.appendingPathComponent("Info.plist")),
                      let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
                        as? [String: Any],
                      let identifier = info["CFBundleIdentifier"] as? String else { continue }
                pathByID[identifier] = file
            }
        }
        for id in strip where before.contains(id) {
            guard let path = pathByID[id] else { throw SigningLocalError.staleTask }
            try fm.removeItem(at: path)
        }
        let after = try BundleSigner.componentIdentifiers(in: app)
        guard after.first == mainID,
              Set(after) == Set(before).subtracting(strip) else {
            throw SigningLocalError.staleTask
        }
        try SigningArchive.verifyNoProtectedComponents(in: app)
    }

    private static func componentIDs(in app: URL, fallback: String) -> [String] {
        var ids: [String] = [fallback]
        let fm = FileManager.default
        guard let files = fm.enumerator(at: app, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return ids
        }
        for case let file as URL in files
        where ["app", "appex"].contains(file.pathExtension) && file != app {
            guard let data = try? Data(contentsOf: file.appendingPathComponent("Info.plist")),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: Any],
                  let identifier = info["CFBundleIdentifier"] as? String,
                  SigningPolicy.validID(identifier), !ids.contains(identifier) else { continue }
            ids.append(identifier)
        }
        return ids
    }

    func pending() -> PendingRenewal? {
        guard let data = try? Data(contentsOf: pendingURL) else { return nil }
        return try? PropertyListDecoder().decode(PendingRenewal.self, from: data)
    }

    func clearPending() throws {
        if fm.fileExists(atPath: pendingURL.path) { try fm.removeItem(at: pendingURL) }
    }

    func confirm(_ pending: PendingRenewal) throws -> Bool {
        let identity = try SigningStorage.load().identity()
        let installed = try BundleSigner.receipt(in: Bundle.main.bundleURL, identity: identity)
        return pending.expected.validates(installed, previous: pending.before)
    }

    private static func suspension(
        for decision: SigningPolicy.RenewalGuard) -> SignedAppSuspension? {
        switch decision {
        case .proceed: return nil
        case .notInstalled: return .notInstalled
        case .installedVersionMismatch: return .installedVersionMismatch
        case .installedUnverifiable: return .installedUnverifiable
        case .cacheMissing: return .cacheMissing
        case .cacheMismatch: return .cacheMismatch
        }
    }

    /// Pre-renewal installed-state check: the recorded
    /// version must still be installed, or renewal pauses
    /// with the reason recorded instead of reinstalling an
    /// uninstalled app or overwriting an external upgrade.
    /// A lookup that cannot run (pairing/channel failure)
    /// throws its own error and never suspends the record.
    private func verifyRenewalInstalled(record: SignedAppRecord,
                                        cache: SigningPolicy.AppSnapshot) async throws {
        let transport = DVTFFITransport(pairingStore: DVTPairingStore())
        let installed: DVTInstalledAppInfo?
        do {
            _ = try await transport.verifyPairing()
            try await transport.persistPairingFileIfNeeded()
            _ = try await transport.createTunnel()
            try await transport.persistPairingFileIfNeeded()
            installed = try await transport.makeInstallTransport()
                .lookupInstalledApp(bundleID: record.bundleID)
        } catch {
            await transport.close()
            throw error
        }
        await transport.close()
        let decision = SigningPolicy.renewalGuard(
            record: record.snapshot,
            installed: installed.map {
                SigningPolicy.AppSnapshot(bundleID: $0.bundleID,
                                          version: $0.version, build: $0.build)
            },
            cache: cache)
        if let reason = Self.suspension(for: decision) {
            suspendSignedApp(record.bundleID, reason: reason)
            throw SigningLocalError.renewalSuspended(reason)
        }
    }

    /// Persists the renewal cache and record after the
    /// device install has already been verified. This
    /// never throws: a local storage failure (including
    /// `SigningStorage.prepare()`) is partial success --
    /// the app really is installed -- reported through
    /// the returned commit, never as an install failure.
    /// `prepareStorage` is injectable for fault-injection
    /// tests.
    func persistVerifiedInstallCache(
        bundleID id: String, version: String, build: String,
        expiry: Date, sourcePackage: URL?, renamedFrom: String? = nil,
        increasedMemory: Bool? = nil,
        pluginIDs: [String]? = nil, pluginWeakDowngrade: Bool? = nil,
        strippedComponentIDs: [String]? = nil,
        prepareStorage: @Sendable () throws -> Void = {
            try SigningStorage.prepare()
        }) -> SigningCacheCommit {
        // Keep the IPA and record for expiry renewal and
        // validity display; only a verified install (device
        // readback in the caller) is recorded, never a
        // submission. The cache and registry commit as one
        // unit.
        let previous = signedApps().first(where: { $0.bundleID == id })
        guard let sourcePackage else {
            if previous != nil {
                suspendSignedApp(id, reason: .cacheSaveFailed)
            }
            return SigningCacheCommit(cacheSaved: false,
                                      registrySaved: false,
                                      error: .copyFailed)
        }
        do {
            try prepareStorage()
        } catch {
            if previous != nil {
                // Record and device may now disagree; pause
                // instead of renewing blindly. The suspend
                // write itself is best-effort here because
                // storage preparation just failed.
                suspendSignedApp(id, reason: .cacheSaveFailed)
            }
            let mapped = SigningCacheError.mapping(error)
            return SigningCacheCommit(
                cacheSaved: false, registrySaved: false,
                error: mapped == .outOfSpace ? .outOfSpace
                                             : .storageUnavailable)
        }
        let record = SignedAppRecord(
            bundleID: id, version: version, build: build,
            expiry: expiry, signedAt: Date(),
            autoRenewEnabled: previous?.autoRenewEnabled,
            renamedFrom: renamedFrom ?? previous?.renamedFrom,
            increasedMemory: increasedMemory ?? previous?.increasedMemory,
            pluginIDs: pluginIDs ?? previous?.pluginIDs,
            pluginWeakDowngrade: pluginWeakDowngrade
                ?? previous?.pluginWeakDowngrade,
            strippedComponentIDs: strippedComponentIDs
                ?? previous?.strippedComponentIDs)
        var records = signedApps().filter { $0.bundleID != id }
        records.append(record)
        var cacheCommit = cacheStore.commit(
            source: sourcePackage, record: record, registry: records,
            verify: { url in
                let info = try DVTIPAPackageInspector.inspect(url)
                return SigningPolicy.AppSnapshot(
                    bundleID: info.bundleID, version: info.version,
                    build: info.build)
            },
            saveRegistry: { try saveSignedApps($0) })
        if !cacheCommit.cacheSaved {
            // The old cache may already be this exact
            // package (same-version renewal): then the
            // registry alone can still be updated and
            // the pair stays consistent.
            let existingCache = (try? DVTIPAPackageInspector.inspect(storedIPA(id)))
                .map { SigningPolicy.AppSnapshot(bundleID: $0.bundleID,
                                                 version: $0.version,
                                                 build: $0.build) }
            if existingCache == record.snapshot,
               (try? saveSignedApps(records)) != nil {
                cacheCommit.registrySaved = true
            } else if previous != nil {
                // Record and device may now disagree;
                // pause instead of renewing blindly.
                suspendSignedApp(id, reason: .cacheSaveFailed)
            }
        }
        return cacheCommit
    }

    /// A fresh, user-paired local connection avoids changing any active
    /// simulation or submitting a location command just to install an app.
    /// `renameTarget` is the explicit identifier the user
    /// confirmed renaming a manual import to; renewal and
    /// self-renewal never rename, so a scheduled renewal
    /// can never silently install under a new identifier.
    func signAndInstall(task: SigningInstallTask,
                        renameTarget: String? = nil,
                        enhancements: SigningEnhancements = .none,
                        pluginIDs: [String] = [],
                        pluginWeakDowngrade: Bool = false,
                        stripComponentIDs: [String] = [],
                        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String = { _ in
                            throw AppleIDError.twoFactorRejected
                        },
                        report: @escaping @Sendable (String) -> Void) async throws -> SigningInstallOutcome {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard pending() == nil else { throw SigningLocalError.renewalPending }
        let store = DVTPairingStore()
        try stageTagged(.deviceGate, nil) { try Self.requireInstallPairing(store) }
        busy = true
        defer { busy = false }
        let staging = try workDirectory()
        defer { try? fm.removeItem(at: staging) }
        var material = try stageTagged(.materialSelection, task.bundleID) {
            try SigningStorage.load()
        }
        var identity = try stageTagged(.materialSelection, task.bundleID) {
            try material.identity()
        }
        let renewSelf = task.isSelfRenewal
        let isUpdate = !renewSelf && task.bundleID == SigningPolicy.aurora
        if isUpdate {
            guard case .manual(let pending) = task, pending.updateSHA256 != nil,
                  renameTarget == nil, enhancements.isEmpty, pluginIDs.isEmpty,
                  !pluginWeakDowngrade else { throw SigningLocalError.useRenewal }
        }
        // Strip hard gate: a caller-supplied strip set is a
        // manual-install choice only. Update packages and
        // self-renewal never strip (stripping would break the
        // LilaShift package shape), and renewal takes its set
        // from the record, never from a caller.
        if !stripComponentIDs.isEmpty {
            guard case .manual = task, !isUpdate, !renewSelf else {
                throw SigningStageError(
                    stage: .materialSelection, componentID: task.bundleID,
                    underlying: SigningLocalError.staleTask)
            }
        }
        // The effective strip set for this task: the confirmed
        // manual selection, or the recorded set on renewal so the
        // same components are stripped again.
        let effectiveStripIDs: [String] = {
            switch task {
            case .manual: return stripComponentIDs
            case .renewApp(let record): return record.strippedComponentIDs ?? []
            case .renewSelf: return []
            }
        }()
        let app: URL
        let id = task.bundleID
        /// Immutable source snapshot inside this task's own
        /// work directory. Manual installs copy from the
        /// pending area, renewals copy from the renewal
        /// cache; neither writes to the other's area, so a
        /// renewal can never replace a pending import and a
        /// manual import can never replace a renewal cache.
        var sourcePackage: URL?
        var injectedPluginIDs: [String] = []
        var injectedWeakDowngrade = false
        var strippedIDs: [String] = []
        var cacheSnapshot: SigningPolicy.AppSnapshot?
        var prior: SignedReceipt?
        if renewSelf {
            guard Bundle.main.bundleIdentifier == SigningPolicy.aurora else {
                throw SigningStageError(
                    stage: .workerVerification, componentID: SigningPolicy.aurora,
                    underlying: SigningLocalError.wrongTeam)
            }
            let current = try stageTagged(.receiptReadback, SigningPolicy.aurora) {
                try BundleSigner.receipt(in: Bundle.main.bundleURL)
            }
            prior = current
            let profiles = try material.profiles.map { try SigningProfile(data: $0) }
            let usable = profiles.filter { $0.team == current.team && $0.certificates.contains(identity.certificate) &&
                min($0.expiration, identity.validUntil) > current.expiry }
            // Renewal covers exactly the installed shape: a
            // Free install renews with main + share profiles
            // and no tunnel grant; a Full install still needs
            // all three. Wildcard profiles count by pattern.
            let componentIDs = Set(current.identifiers.keys)
            let covered = componentIDs.allSatisfy { id in
                usable.contains { SigningPolicy.matches(pattern: $0.identifier, id: id) }
            }
            if !covered {
                if let team = material.team {
                    report("Apple Developer")
                    try await stageTaggedAsync(.materialSelection, SigningPolicy.aurora) {
                        let fresh = try await DeveloperProvisioning(team: team).renewAurora(identity: identity, replacing: current)
                        material.profiles = profiles.filter { !componentIDs.contains($0.identifier) }.map(\.data) + fresh
                        try SigningStorage.save(material)
                    }
                } else if material.allowsAccountRefresh,
                          let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
                    report("Apple ID")
                    try await stageTaggedAsync(.materialSelection, SigningPolicy.aurora) {
                        try await refreshAppleIDProfiles(
                            bundleIDs: componentIDs.sorted(),
                            appGroup: SigningPolicy.sharedGroup,
                            twoFactor: twoFactor, report: report)
                        material = try SigningStorage.load()
                        identity = try material.identity()
                    }
                } else {
                    throw SigningStageError(
                        stage: .materialSelection, componentID: SigningPolicy.aurora,
                        underlying: SigningLocalError.missingAccountOrProfiles)
                }
            }
            let payload = staging.appendingPathComponent("Payload", isDirectory: true)
            try fm.createDirectory(at: payload, withIntermediateDirectories: false)
            app = payload.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent, isDirectory: true)
            try fm.copyItem(at: Bundle.main.bundleURL, to: app)
            try SigningArchive.verifyNoProtectedComponents(in: app)
        } else {
            // Resolve the task's own source and verify it
            // still is the identity the task was created for
            // before copying it into this task's work area.
            let origin: URL
            let expected: SigningTaskIdentity
            switch task {
            case .manual(let snapshot):
                let pending = try stageTagged(.materialSelection, task.bundleID) {
                    try verifiedPending(snapshot)
                }
                origin = pendingStore.packageURL
                expected = pending.identity
            case .renewApp(let snapshot):
                let record = try stageTagged(.materialSelection, task.bundleID) {
                    try verifiedRecord(snapshot)
                }
                origin = storedIPA(record.bundleID)
                expected = SigningTaskIdentity(bundleID: record.bundleID,
                                               version: record.version,
                                               build: record.build)
            case .renewSelf:
                throw SigningLocalError.invalidArchive
            }
            guard fm.fileExists(atPath: origin.path) else {
                if case .renewApp(let record) = task {
                    suspendSignedApp(record.bundleID, reason: .cacheMissing)
                    throw SigningStageError(
                        stage: .materialSelection, componentID: record.bundleID,
                        underlying: SigningLocalError.renewalSuspended(.cacheMissing))
                }
                throw SigningStageError(
                    stage: .materialSelection, componentID: expected.bundleID,
                    underlying: SigningLocalError.invalidArchive)
            }
            let snapshot = staging.appendingPathComponent("source.ipa")
            try fm.copyItem(at: origin, to: snapshot)
            let info = try DVTIPAPackageInspector.inspect(snapshot)
            guard info.bundleID == expected.bundleID,
                  info.version == expected.version,
                  info.build == expected.build,
                  !info.isFairPlayEncrypted else {
                if case .renewApp(let record) = task {
                    suspendSignedApp(record.bundleID, reason: .cacheMismatch)
                    throw SigningStageError(
                        stage: .materialSelection, componentID: record.bundleID,
                        underlying: SigningLocalError.renewalSuspended(.cacheMismatch))
                }
                throw SigningStageError(
                    stage: .materialSelection, componentID: expected.bundleID,
                    underlying: SigningLocalError.invalidArchive)
            }
            if !isUpdate, case .manual(let selected) = task, let digest = selected.sourceSHA256 {
                guard try OTASHA256.fileDigest(snapshot) == digest else {
                    throw SigningStageError(
                        stage: .materialSelection, componentID: expected.bundleID,
                        underlying: SigningLocalError.staleTask)
                }
            }
            if isUpdate, case .manual(let pending) = task {
                guard let digest = pending.updateSHA256,
                      try OTASHA256.fileDigest(snapshot) == digest else {
                    throw SigningStageError(
                        stage: .materialSelection, componentID: expected.bundleID,
                        underlying: OTAUpdateHandoffError.packageMismatch)
                }
            }
            sourcePackage = snapshot
            cacheSnapshot = SigningPolicy.AppSnapshot(
                bundleID: info.bundleID, version: info.version, build: info.build)
            // A manual package whose protected extensions the
            // user confirmed stripping at import time extracts
            // with exactly that set stripped again; every other
            // source (renewal caches, update packages) extracts
            // under the plain gate.
            let importStripSet: Set<String> = {
                if case .manual(let pending) = task {
                    return Set(pending.protectedStrippedPaths ?? [])
                }
                return []
            }()
            app = try SigningArchive.extract(snapshot, in: staging,
                                             strippingProtectedExtensions: importStripSet).app
            if isUpdate {
                // The package was verified at handoff, but the user may
                // have switched teams or replaced profiles since then.
                try stageTagged(.materialSelection, id) {
                    try verifyUpdateMaterial(components: Set(Self.componentIDs(in: app, fallback: id)))
                }
            }
            // Strip runs on the extracted copy at the same layer
            // as plugin injection — after extract, before any
            // profile refresh or signing — so the engine signs
            // exactly the remaining component set and the receipt
            // matches the package. Manual installs assert against
            // the pending import's original inventory; renewal
            // asserts against its cache package's own inventory
            // (a transformed cache may already lack the stripped
            // components, which stripComponents tolerates only
            // when no expected set is pinned).
            if !effectiveStripIDs.isEmpty {
                // Manual installs pin the pending import's
                // original inventory as the expected set; renewal
                // passes nil (its cache may already be stripped).
                let expectedIDs: [String]? = {
                    if case .manual(let pending) = task { return pending.componentIDs }
                    return nil
                }()
                try stageTagged(.materialSelection, id) {
                    try stripComponents(effectiveStripIDs, from: app, mainID: id,
                                        expectedIDs: expectedIDs)
                }
                strippedIDs = effectiveStripIDs
            }
            // Plugin injection happens on the extracted copy,
            // before profile refresh (an injected appex needs
            // its profile requested too) and before signing,
            // so injected code is signed with the host. Manual
            // installs use the selection confirmed in the UI;
            // renewal reproduces the recorded selection and
            // fails by name when a plugin left the library.
            let selectionIDs: [String]
            let downgrade: Bool
            switch task {
            case .manual:
                selectionIDs = pluginIDs
                downgrade = pluginWeakDowngrade
            case .renewApp(let record):
                selectionIDs = record.pluginIDs ?? []
                downgrade = record.pluginWeakDowngrade ?? false
            case .renewSelf:
                selectionIDs = []
                downgrade = false
            }
            if !selectionIDs.isEmpty {
                report("PluginInject")
                let store = PluginLibraryStore.shared
                let plugins = try stageTagged(.materialSelection, id) {
                    try store.resolve(ids: selectionIDs)
                }
                _ = try stageTagged(.materialSelection, id) {
                    try PluginInjector.inject(
                        into: app, plugins: plugins, storeRoot: store.root,
                        weakDowngradeMissing: downgrade)
                }
                try SigningArchive.verifyNoProtectedComponents(in: app)
                injectedPluginIDs = selectionIDs
                injectedWeakDowngrade = downgrade
            }
        }
        // A confirmed rename applies only to a manual
        // import that cannot sign under its own identifier
        // with the saved material; the effective identifier
        // is what gets signed, installed, read back and
        // recorded, while the pending import keeps its
        // original identity until the install is verified.
        var effectiveID = id
        var confirmedRenameTarget: String?
        if case .manual = task, let renameTarget {
            let facts = try stageTagged(.renamePlan, id) {
                try material.profiles.map { data in
                    let profile = try SigningProfile(data: data)
                    return SigningPolicy.ProfileMatchFacts(
                        identifier: profile.identifier, expiration: profile.expiration,
                        containsCertificate: profile.certificates.contains(identity.certificate))
                }
            }
            // Never fall back to a different identifier after confirmation.
            guard SigningPolicy.renameCandidates(mainID: id, profiles: facts, now: Date())
                .contains(renameTarget) else {
                throw SigningStageError(
                    stage: .renamePlan, componentID: renameTarget,
                    underlying: SigningLocalError.staleTask)
            }
            effectiveID = renameTarget
            confirmedRenameTarget = renameTarget
        }
        let recordedApp: SignedAppRecord? = isUpdate ? nil : signedApps().first { $0.bundleID == effectiveID }
        let installKind: SigningPolicy.InstallKind = {
            switch task {
            case .renewSelf:
                return .selfRenewal
            case .renewApp:
                return .renewal
            case .manual:
                guard let cacheSnapshot else { return .firstInstall }
                return SigningPolicy.installKind(
                    isSelf: false, record: recordedApp?.snapshot,
                    package: SigningPolicy.AppSnapshot(
                        bundleID: effectiveID, version: cacheSnapshot.version,
                        build: cacheSnapshot.build))
            }
        }()
        if case .renewApp(let record) = task, let cacheSnapshot {
            try Task.checkCancellation()
            try await stageTaggedAsync(.workerVerification, record.bundleID) {
                try await verifyRenewalInstalled(record: record, cache: cacheSnapshot)
            }
        }
        // A confirmed rename signs with the saved material
        // as-is; requesting fresh Apple ID profiles for the
        // original identifier would undo the user's choice.
        if !renewSelf, !isUpdate, confirmedRenameTarget == nil, material.allowsAccountRefresh,
           let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
            let saved = try material.profiles.map { try SigningProfile(data: $0) }
            // Renewal must extend validity: a profile that merely
            // has not expired yet would re-sign to the same expiry.
            // Only a renewal needs a profile that extends
            // the recorded expiry; a first install or an
            // ordinary upgrade only needs an unexpired one,
            // so it must not trigger (or fail on) a refresh
            // that cannot extend validity.
            let extensionFloor = installKind.requiresExtension
                ? (recordedApp?.expiry ?? .distantPast) : .distantPast
            let components = try stageTagged(.materialSelection, id) {
                try BundleSigner.componentIdentifiers(in: app)
            }
            guard components.first == id else {
                throw SigningStageError(
                    stage: .materialSelection, componentID: id,
                    underlying: SigningFailure.invalidPackage)
            }
            let threshold = max(Date(), extensionFloor)
            let covered = saved.filter {
                $0.team == account.teamID && $0.certificates.contains(identity.certificate)
                    && $0.expiration > threshold
                    && SigningPolicy.coversDevice($0.scope, deviceUDID: account.deviceUDID)
            }.map(\.identifier)
            if !Self.hasEveryProfile(components: components, eligiblePatterns: covered) {
                report("Apple ID")
                try await stageTaggedAsync(.materialSelection, id) {
                    try await refreshAppleIDProfiles(bundleIDs: components,
                                                     appGroup: nil,
                                                     twoFactor: twoFactor, report: report)
                    material = try SigningStorage.load()
                    identity = try material.identity()
                }
            }
        }
        try Task.checkCancellation()
        report("ZSign")
        let profiles = try material.profiles.map { try SigningProfile(data: $0) }.filter { profile in
            guard let prior else { return true }
            return profile.team == prior.team
        }
        let renewalExpiry = installKind.requiresExtension
            ? (prior?.expiry ?? recordedApp?.expiry) : nil
        // Enhancements belong to a manual install the user
        // just confirmed. Renewal of a recorded app re-injects
        // only the memory entitlement (the plist-side edits
        // are already inside the cached signed package);
        // self-renewal never takes enhancements.
        let effectiveEnhancements: SigningEnhancements = {
            switch task {
            case .manual: return enhancements
            case .renewApp(let record):
                return record.increasedMemory == true
                    ? SigningEnhancements(increasedMemory: true) : .none
            case .renewSelf: return .none
            }
        }()
        // Re-verify the exact material about to sign still
        // covers the device being installed to, with the same
        // gate the file-export path applies before signing:
        // stored profiles can have been merged, refreshed or
        // replaced since import, and a set that no longer
        // covers this device must fail here with the import
        // gate's named error instead of producing a package
        // the device then refuses.
        try stageTagged(.deviceGate, id) {
            try checkImport(profiles,
                            deviceUDID: store.loadPeerDevice()?.udid ?? material.deviceUDID)
        }
        let signed = try BundleSigner.signWithOutcome(
            copy: app, identity: identity, profiles: profiles,
            renewalExpiry: renewalExpiry, renameTo: confirmedRenameTarget,
            enhancements: effectiveEnhancements)
        let receipt = signed.receipt
        // The signed package must carry exactly the
        // identifier the user confirmed; a rename that did
        // not happen (or happened to another identifier)
        // never reaches the install channel.
        guard (signed.rename?.renamedMainID ?? id) == effectiveID,
              receipt.identifiers[effectiveID] != nil else {
            throw SigningStageError(
                stage: .workerVerification, componentID: effectiveID,
                underlying: SigningLocalError.installUnverified)
        }
        if let prior {
            guard receipt.team == prior.team, receipt.version == prior.version, receipt.build == prior.build else {
                throw SigningStageError(
                    stage: .workerVerification, componentID: effectiveID,
                    underlying: SigningLocalError.wrongTeam)
            }
        }
        let output = staging.appendingPathComponent("signed.ipa")
        try SigningArchive.package(app, at: output, receipt: receipt, bundleID: effectiveID)
        try Task.checkCancellation()
        report("LocalDevVPN")
        let transport = DVTFFITransport(pairingStore: store)
        do {
            _ = try await transport.verifyPairing()
            try await transport.persistPairingFileIfNeeded()
            _ = try await transport.createTunnel()
            try await transport.persistPairingFileIfNeeded()
            try Task.checkCancellation()
            let pipeline = DVTInstallPipeline(transport: transport.makeInstallTransport())
            if let prior {
                let intent = PendingRenewal(before: prior.expiry, expected: receipt, requested: Date())
                try PropertyListEncoder().encode(intent).write(to: pendingURL, options: .atomic)
            }
            let result = try await withTaskCancellationHandler {
                let expectation: DVTInstallExpectation = {
                    if case .renewApp(let record) = task {
                        return .renewal(version: record.version, build: record.build)
                    }
                    return .any
                }()
                return try await pipeline.install(packageAt: output, expectation: expectation) { progress in
                    if progress.fraction == 0 || progress.fraction == 1 {
                        report(progress.stage.rawValue)
                    }
                }
            } onCancel: {
                pipeline.cancel()
            }
            // Readback is by the effective identifier: the
            // pipeline looks the package's own (possibly
            // renamed) identifier up on the device.
            guard result.bundleID == effectiveID, result.version == receipt.version, result.build == receipt.build else {
                throw SigningStageError(
                    stage: .workerVerification, componentID: effectiveID,
                    underlying: SigningLocalError.installUnverified)
            }
            await transport.close()
            var cacheCommit = SigningCacheCommit(
                cacheSaved: true, registrySaved: true, error: nil)
            if !renewSelf && !isUpdate {
                // The install is verified on the device at
                // this point; saving the renewal cache and
                // record is a separate, non-throwing step
                // whose failure is partial success, never
                // an install failure. A renamed install
                // caches the renamed package itself, so the
                // cache, the record and the installed app all
                // carry the effective identifier and renewal
                // re-signs it as-is.
                // An enhanced install caches the signed
                // package itself, like a renamed one: the
                // 120 Hz key, name, icon and plist edits must
                // survive renewal, which re-signs the cache.
                cacheCommit = persistVerifiedInstallCache(
                    bundleID: effectiveID, version: receipt.version,
                    build: receipt.build, expiry: receipt.expiry,
                    // Cache the transformed output when a rename
                    // or plist enhancement is baked into it; the
                    // injected plugins are then already inside the
                    // cached package, so the record must not ask
                    // renewal to inject them a second time. When
                    // the plain source is cached instead, record
                    // the selection for renewal to reproduce.
                    sourcePackage: signed.rename == nil
                        && effectiveEnhancements.isEmpty
                        ? sourcePackage : output,
                    renamedFrom: signed.rename?.originalMainID,
                    increasedMemory: {
                        if case .manual = task {
                            return effectiveEnhancements.increasedMemory
                        }
                        return nil
                    }(),
                    pluginIDs: signed.rename == nil
                        && effectiveEnhancements.isEmpty
                        ? injectedPluginIDs : [],
                    pluginWeakDowngrade: signed.rename == nil
                        && effectiveEnhancements.isEmpty
                        ? injectedWeakDowngrade : false,
                    // The strip set is recorded even when the
                    // transformed (signed) package is cached: the
                    // record is also the display/filter source,
                    // and renewal tolerates the already-absent
                    // components when it re-applies the set.
                    strippedComponentIDs: strippedIDs)
            }
            if case .manual(let pending) = task, cacheCommit.registrySaved {
                // Installed and recorded: the pending slot is
                // free again, unless a newer import replaced
                // it in the meantime (busy rules prevent that,
                // and the identity check keeps it that way).
                // When nothing was recorded the pending
                // package stays so the user can retry.
                pendingStore.clear(ifMatches: pending)
            }
            return SigningInstallOutcome(
                receipt: receipt, cache: cacheCommit,
                bundleID: effectiveID,
                renamedFrom: signed.rename?.originalMainID)
        } catch {
            await transport.close()
            if renewSelf { try? clearPending() }
            // The authoritative pre-install lookup caught an
            // uninstall or external upgrade racing the
            // signing work: pause with the reason recorded.
            if case .renewApp(let record) = task,
               let installError = error as? DVTInstallError {
                switch installError {
                case .notInstalled:
                    suspendSignedApp(record.bundleID, reason: .notInstalled)
                    throw SigningLocalError.renewalSuspended(.notInstalled)
                case .installedMismatch:
                    suspendSignedApp(record.bundleID, reason: .installedVersionMismatch)
                    throw SigningLocalError.renewalSuspended(.installedVersionMismatch)
                default:
                    break
                }
            }
            throw error
        }
    }
}
