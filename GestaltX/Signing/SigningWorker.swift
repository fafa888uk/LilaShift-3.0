// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine

struct StoredCertificate: Sendable, Identifiable {
    let id: String
    let note: String?
    let expiry: Date?
    let profiles: [SigningProfile]
    let matchFacts: [SigningPolicy.ProfileMatchFacts]
    let error: String?
    var deviceUDID: String?
    var canRefresh = false

    func supports(_ record: SignedAppRecord, now: Date) -> Bool {
        guard id == record.certificateID, error == nil, let expiry, expiry > now else { return false }
        if canRefresh { return true }
        return zip(profiles, matchFacts).contains { profile, facts in
            facts.containsCertificate && profile.expiration > now
                && (record.teamID == nil || record.teamID == profile.team)
                && SigningPolicy.matches(pattern: profile.identifier, id: record.bundleID)
                && SigningPolicy.checkProfiles([profile.scope], deviceUDID: deviceUDID) == .ok
        }
    }

    var label: String {
        if let note, !note.isEmpty { return note }
        return String(id.prefix(12))
    }
}

enum CertificateAction: Sendable {
    case select, remove, rename(String)
}

struct SigningOverview: Sendable {
    var certificates: [StoredCertificate] = []
    var selectedID: String?
    var hasUsableProfile = false
    var installed: SignedReceipt?
    var certificateExpiry: Date?
    var profileCount = 0
    var earliestProfileExpiry: Date?
    var hasTeam = false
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
    /// Why the saved material cannot sign the pending
    /// import's main identifier, when that is already
    /// certain before signing starts (no Apple ID account
    /// to fetch a fresh profile). Nil when it can sign, or
    /// when an Apple ID refresh may still fix it. Shown
    /// beside the install button so a package that cannot
    /// install says so up front instead of after a tap
    /// that looks like it did nothing.
    var pendingDiagnosis: SigningPolicy.ProfileMatchDiagnosis?
    var pendingIdentifierMatched: Bool?
    /// Explicit identifiers the pending import could be
    /// renamed to with the saved material (random bundle-ID
    /// certificate bound to another identifier). Empty when
    /// it can sign as-is or renaming cannot help. The user
    /// confirms the rename in the interface; nothing is
    /// renamed without that confirmation.
    var pendingRenameCandidates: [String] = []
    /// Whether the saved profile that would sign the pending
    /// import grants the increased memory limit. Nil when it
    /// cannot be known yet (no material, or an Apple ID
    /// refresh may still fetch a granting profile); signing
    /// itself is the final check and fails by name.
    var pendingGrantsIncreasedMemory: Bool?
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
    /// Measured capability answers for the saved material.
    var capabilities: SigningPolicy.Capabilities?
    var capabilityFacts: SigningPolicy.CapabilityFacts?
    /// Last verified renewal outcome (readback-confirmed
    /// success, or a confirmed failure), never a submission.
    var lastRenewalAt: Date?
    var lastRenewalSucceeded: Bool?
    /// Local install channel: pairing record present or not.
    /// Presence is not a live connection claim.
    var installChannelPaired = false
    var installChannelPeerName: String?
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
    var certificateID: String?
    var profileIDs: [String]?
    var teamID: String?
    var displayName: String?
    var signedOutput: Bool?
    var thumbnail: Data?
    var id: String { bundleID }
    var autoRenewActive: Bool { suspension == nil && autoRenewEnabled != false }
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
    case reinstall(SignedAppRecord)
    case update(SignedAppRecord, URL, String)
    case renewSelf

    var isSelfRenewal: Bool {
        if case .renewSelf = self { return true }
        return false
    }
    var bundleID: String {
        switch self {
        case .manual(let pending): return pending.bundleID
        case .renewApp(let record), .reinstall(let record), .update(let record, _, _): return record.bundleID
        case .renewSelf: return SigningPolicy.aurora
        }
    }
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

    func checkedRegistry() throws -> [SignedAppRecord] {
        guard fm.fileExists(atPath: registryURL.path) else { return [] }
        let records = try PropertyListDecoder().decode([SignedAppRecord].self, from: Data(contentsOf: registryURL))
        guard Set(records.map(\.bundleID)).count == records.count,
              records.allSatisfy({ SigningPolicy.validID($0.bundleID) }) else { throw SigningLocalError.readback }
        return records
    }

    func signedApps() -> [SignedAppRecord] {
        guard let records = try? checkedRegistry() else { return [] }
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
        try? updateRecord(bundleID) {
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
        let records = try checkedRegistry().filter { $0.bundleID != bundleID }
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
                SigningStorage.folder.appendingPathComponent("input.ipa")),
              SigningPolicy.validID(info.bundleID), !info.isFairPlayEncrypted,
              info.bundleID != SigningPolicy.aurora,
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

    /// Component identifiers of the installed package, read
    /// from the bundle. Falls back to the receipt, then to
    /// the Free shape: requesting tunnel profiles for a
    /// package that has no tunnel is the failure this avoids.
    func installedComponentIDs() -> [String] {
        // variant(in:) throws and returns an optional, so
        // try? yields a double optional; ?? nil flattens it
        // (rebinding the same name in one condition is invalid).
        if let variant = (try? BundleSigner.variant(in: Bundle.main.bundleURL)) ?? nil {
            return variant.componentIDs.sorted()
        }
        if let receipt = try? BundleSigner.receipt(in: Bundle.main.bundleURL) {
            return receipt.identifiers.keys.sorted()
        }
        return SigningPolicy.BuildVariant.free.componentIDs.sorted()
    }

    func editCertificate(_ id: String, action: CertificateAction) throws {
        guard !busy, !fm.fileExists(atPath: pendingURL.path) else { throw SigningLocalError.renewalPending }
        switch action {
        case .select: try SigningStorage.vault.select(id)
        case .remove: try SigningStorage.removeCertificate(id)
        case .rename(let note):
            var value = try SigningStorage.load(id)
            value.note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            try SigningStorage.save(value, makeDefault: false)
        }
    }

    func overview() throws -> SigningOverview {
        if !busy { cacheStore.cleanupStaleTemporaries() }
        var result = SigningOverview()
        var material: SigningMaterial?
        try SigningStorage.prepare()
        let library = try SigningStorage.vault.inventory()
        result.selectedID = library.selected
        let savedAccount = SigningStorage.loadAccount()
        let pairedUDID = (try? DVTPairingStore().loadPeerDevice())?.udid
        for id in library.ids {
            do {
                let value = try SigningStorage.vault.load(id)
                let identity = try value.identity()
                guard identity.fingerprint == id else { throw SigningLocalError.damagedMaterial }
                let profiles = value.profiles.compactMap { try? SigningProfile(data: $0) }
                let device = pairedUDID ?? value.deviceUDID
                result.certificates.append(StoredCertificate(id: id, note: value.note,
                    expiry: identity.validUntil, profiles: profiles,
                    matchFacts: profiles.map {
                        .init(identifier: $0.identifier, expiration: $0.expiration,
                              containsCertificate: $0.certificates.contains(identity.certificate))
                    }, error: nil, deviceUDID: device,
                    canRefresh: savedAccount?.certificateID == id && savedAccount?.teamID.isEmpty == false))
                if id == library.selected {
                    material = value
                    result.hasUsableProfile = profiles.contains {
                        $0.expiration > Date() && $0.certificates.contains(identity.certificate)
                            && SigningPolicy.checkProfiles([$0.scope], deviceUDID: device) == .ok
                    }
                }
            } catch {
                result.certificates.append(StoredCertificate(id: id, note: nil, expiry: nil,
                    profiles: [], matchFacts: [], error: signingDescription(error)))
            }
        }
        result.materialSaved = library.selected != nil
        result.certificateUnreadable = result.materialSaved && material == nil
        if material != nil {
            result.hasTeam = material?.team != nil
            result.profileCount = material?.profiles.count ?? 0
            let profileExpiries = (material?.profiles ?? [])
                .map { try? SigningProfile(data: $0).expiration }
            result.profileUnreadableCount =
                profileExpiries.filter { $0 == nil }.count
            result.earliestProfileExpiry = profileExpiries.compactMap { $0 }.min()
            result.certificateExpiry = try? material?.identity().validUntil
            result.certificateUnreadable = result.certificateExpiry == nil
            result.savedDeviceUDID = material?.deviceUDID
        }
        if let account = SigningStorage.loadAccount(), !account.teamID.isEmpty,
           account.certificateID != nil && account.certificateID == library.selected {
            result.appleIDUsername = account.username
            result.appleIDTeam = account.teamID
            result.appleIDTeamIsFree = account.teamIsFree
            result.appleIDDeviceUDID = account.deviceUDID
        }
        do { result.installed = try BundleSigner.receipt(in: Bundle.main.bundleURL) }
        catch { result.installedError = signingDescription(error) }
        result.variant = (try? BundleSigner.variant(in: Bundle.main.bundleURL)) ?? nil
            ?? result.installed.flatMap {
                SigningPolicy.variant(componentIDs: Set($0.identifiers.keys))
            }
        if let record = try? PropertyListDecoder().decode(
            RenewalRecord.self, from: Data(contentsOf: renewalRecordURL)) {
            result.lastRenewalAt = record.at
            result.lastRenewalSucceeded = record.succeeded
        }
        if let peer = (try? DVTPairingStore().loadPeerDevice()) ?? nil {
            result.installChannelPaired = true
            result.installChannelPeerName = peer.name.isEmpty ? peer.model : peer.name
        }
        result.appGroupContainerReachable = fm.containerURL(
            forSecurityApplicationGroupIdentifier: SigningPolicy.sharedGroup) != nil
        result.capabilityFacts = capabilityFacts(
            material: material, overview: result)
        result.capabilities = result.capabilityFacts.map(SigningPolicy.capabilities)
        result.pendingImport = pendingImport()
        result.extraApp = result.pendingImport?.displayText
        if let pending = result.pendingImport, let material,
           result.appleIDUsername == nil,
           let identity = try? material.identity() {
            let facts = material.profiles.compactMap { data in
                (try? SigningProfile(data: data)).map {
                    SigningPolicy.ProfileMatchFacts(
                        identifier: $0.identifier, expiration: $0.expiration,
                        containsCertificate: $0.certificates.contains(identity.certificate))
                }
            }
            let diagnosis = SigningPolicy.diagnoseProfile(
                componentID: pending.bundleID, profiles: facts, now: Date())
            result.pendingDiagnosis = diagnosis == .ok ? nil : diagnosis
            result.pendingIdentifierMatched = diagnosis == .ok
            result.pendingRenameCandidates = SigningPolicy.renameCandidates(
                mainID: pending.bundleID, profiles: facts, now: Date())
            // The profile that would sign the main component
            // (as-is, or renamed to a bound identifier) is
            // the one whose memory grant counts.
            let signableIDs = [pending.bundleID] + result.pendingRenameCandidates
            let signingProfiles = material.profiles
                .compactMap { try? SigningProfile(data: $0) }
                .filter { profile in
                    profile.certificates.contains(identity.certificate)
                        && profile.expiration > Date()
                        && signableIDs.contains {
                            SigningPolicy.matches(pattern: profile.identifier, id: $0)
                        }
                }
            if let main = signingProfiles.max(by: { $0.expiration < $1.expiration }) {
                result.pendingGrantsIncreasedMemory = main.grantsIncreasedMemory
            }
        }
        result.signedApps = signedApps()
        result.registryUnreadable = (try? checkedRegistry()) == nil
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
                                 overview: SigningOverview)
        -> SigningPolicy.CapabilityFacts? {
        guard let variant = overview.variant else { return nil }
        let now = Date()
        let identity = try? material?.identity()
        let profiles = (material?.profiles ?? [])
            .compactMap { try? SigningProfile(data: $0) }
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
        let componentProfiles = variant.componentIDs.map { profile(for: $0) }
        let coversComponents = componentProfiles.allSatisfy { $0 != nil }
            && (overview.installed.map { installed in
                componentProfiles.compactMap { $0 }.allSatisfy {
                    min($0.expiration, identity?.validUntil ?? $0.expiration)
                        > installed.expiry
                }
            } ?? true)
        // Same entitlement rule signing applies, per
        // component profile, for this package shape.
        let grantsSatisfied = componentProfiles.allSatisfy { profile in
            guard let profile else { return false }
            return (try? profile.checkEntitlements(
                allowMissingTunnel: false, variant: variant)) != nil
        }
        return SigningPolicy.CapabilityFacts(
            variant: variant,
            identityValid: (identity?.validUntil ?? .distantPast) > now,
            hasUsableProfile: usable.contains { covers($0) },
            coversInstalledComponents: coversComponents,
            mainGrantsPacketTunnel: profile(for: SigningPolicy.aurora)?
                .grantsPacketTunnel ?? false,
            tunnelGrantsPacketTunnel: profile(for: SigningPolicy.tunnelID)?
                .grantsPacketTunnel ?? false,
            mainGrantsSharedGroup: profile(for: SigningPolicy.aurora)?
                .grantedAppGroups.contains(SigningPolicy.sharedGroup) ?? false,
            shareGrantsSharedGroup: profile(for: SigningPolicy.shareID)?
                .grantedAppGroups.contains(SigningPolicy.sharedGroup) ?? false,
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
        let paired = (try? DVTPairingStore().loadPeerDevice())?.udid
        return [paired, supplied, team?.deviceUDID, existing?.deviceUDID,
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
        try SigningStorage.prepare()
        let library = try SigningStorage.vault.inventory()
        let existing = library.ids.contains(identity.fingerprint)
            ? try SigningStorage.load(identity.fingerprint) : nil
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
        let sameCertificate = existing != nil
        let merged = Self.mergedProfiles(existing: existing?.profiles ?? [], adding: profiles)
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
            team: team ?? (sameCertificate ? existing?.team : nil),
            deviceUDID: udid, note: existing?.note)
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
                          twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String,
                          chooseTeam: @escaping @Sendable ([AppleTeam]) async throws -> String,
                          progress: @escaping @Sendable (String) -> Void)
        async throws -> (teamIsFree: Bool, appGroupGranted: Bool) {
        guard !busy, pending() == nil else { throw SigningLocalError.renewalPending }
        busy = true
        defer { busy = false }
        let existingAccount = SigningStorage.loadAccount()
        let prior = try? SigningStorage.load()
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
        let result = try await AppleIDProvisioner.provision(
            username: username, password: password, deviceUDID: deviceUDID,
            bundleIDs: installedComponentIDs(),
            appGroup: SigningPolicy.sharedGroup,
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
        let kept = (prior?.archive == result.archive) ? (prior?.profiles ?? []) : []
        let freshIDs = Set(try result.profiles.map { try SigningProfile(data: $0).identifier })
        let material = SigningMaterial(
            archive: result.archive, password: result.archivePassword,
            profiles: kept.filter { raw in
                guard let profile = try? SigningProfile(data: raw) else { return false }
                return !freshIDs.contains(profile.identifier)
            } + result.profiles,
            team: nil, deviceUDID: deviceUDID)

        try SigningStorage.commit(
            material: material,
            account: AppleIDAccount(
                username: username, password: password, deviceUDID: deviceUDID,
                teamID: result.teamID, teamIsFree: result.teamIsFree, state: result.state),
            priorMaterial: prior,
            // Rollback restores the record as it stands now,
            // including anisette state kept during the attempt,
            // never the new identity.
            priorAccount: SigningStorage.loadAccount() ?? existingAccount)
        return (result.teamIsFree, result.appGroupGranted)
    }

    func forgetAppleID() throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try SigningStorage.eraseAccount()
    }

    private func existingMaterial() -> (archive: Data, password: String, teamID: String)? {
        guard let account = SigningStorage.loadAccount(),
              let material = try? SigningStorage.load(),
              let id = try? material.id, id == account.certificateID else { return nil }
        return (material.archive, material.password, account.teamID)
    }

    /// Re-runs the Apple ID flow for the given bundle identifiers and
    /// merges the fresh profiles into the saved material. Used by
    /// renewal and by signing other apps whose profile is missing.
    private func refreshAppleIDProfiles(certificateID: String, bundleIDs: [String], appGroup: String?,
                                        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String,
                                        report: @escaping @Sendable (String) -> Void) async throws {
        guard let account = SigningStorage.loadAccount(), !account.teamID.isEmpty else {
            throw SigningLocalError.missingAccountOrProfiles
        }
        guard account.certificateID == certificateID else { throw SigningLocalError.certificateMissing }
        let prior = try SigningStorage.load(certificateID)
        guard try prior.id == certificateID else { throw SigningLocalError.damagedMaterial }
        // Same commit rule as sign-in: a failed refresh leaves
        // the saved identity and material exactly as they were.
        // Only the anisette state is kept during the attempt,
        // so a failure does not force re-provisioning.
        let result = try await AppleIDProvisioner.provision(
            username: account.username, password: account.password,
            deviceUDID: account.deviceUDID, bundleIDs: bundleIDs, appGroup: appGroup,
            state: account.state, existing: (prior.archive, prior.password, account.teamID),
            preferredTeamID: account.teamID,
            installedTeamID: (try? BundleSigner.receipt(in: Bundle.main.bundleURL))?.team,
            onState: { updated in
                if var saved = SigningStorage.loadAccount() {
                    saved.state = updated
                    try? SigningStorage.saveAccount(saved)
                }
            },
            twoFactor: twoFactor, progress: report)
        guard result.teamID == account.teamID else { throw SigningLocalError.wrongTeam }
        var material = prior
        material.archive = result.archive
        material.password = result.archivePassword
        guard try material.id == certificateID else { throw SigningLocalError.certificateMissing }
        let fresh = try result.profiles.map { try SigningProfile(data: $0) }
        let identity = try material.identity()
        guard !fresh.isEmpty, fresh.allSatisfy({
            $0.team == result.teamID && $0.expiration > Date() && $0.certificates.contains(identity.certificate)
        }) else { throw SigningFailure.profileMismatch }
        try checkImport(fresh, deviceUDID: account.deviceUDID)
        let freshIDs = Set(try result.profiles.map { try SigningProfile(data: $0).identifier })
        material.profiles = material.profiles.filter { raw in
            guard let profile = try? SigningProfile(data: raw) else { return false }
            return !freshIDs.contains(profile.identifier)
        } + result.profiles
        material.deviceUDID = account.deviceUDID
        var saved = account
        saved.teamID = result.teamID
        saved.teamIsFree = result.teamIsFree
        saved.state = result.state
        try SigningStorage.commit(material: material, account: saved,
                                  priorMaterial: prior,
                                  priorAccount: SigningStorage.loadAccount() ?? account, makeDefault: false)
    }

    func forget() throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try SigningStorage.erase()
    }

    func importIPA(_ url: URL) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try SigningStorage.prepare()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let staging = try workDirectory()
        defer { try? fm.removeItem(at: staging) }
        guard let bytes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]).fileSize,
              bytes > 0, bytes <= 1 << 30 else { throw SigningLocalError.importLimit }
        let copy = staging.appendingPathComponent("import.ipa")
        try fm.copyItem(at: url, to: copy)
        _ = try SigningArchive.extract(copy, in: staging)
        let info = try DVTIPAPackageInspector.inspect(copy)
        guard SigningPolicy.validID(info.bundleID), !info.isFairPlayEncrypted, let version = info.version, let build = info.build else {
            throw SigningLocalError.invalidArchive
        }
        guard info.bundleID != Bundle.main.bundleIdentifier && !SigningPolicy.requiredIDs.contains(info.bundleID) else {
            throw SigningLocalError.useRenewal
        }
        // Commit only after the new package is fully staged
        // and validated; any failure keeps the previous
        // pending package and its displayed identity.
        try pendingStore.save(
            staged: copy,
            identity: PendingImport(bundleID: info.bundleID, version: version,
                                    build: build, importedAt: Date()))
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
                _ = try fm.replaceItemAt(destination, withItemAt: incoming)
            } else {
                try fm.moveItem(at: incoming, to: destination)
            }
        } catch {
            try? fm.removeItem(at: incoming)
            throw error
        }
    }

    private static func thumbnail(in app: URL, info: NSDictionary?) -> Data? {
        let icons = info?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let names = primary?["CFBundleIconFiles"] as? [String]
            ?? info?["CFBundleIconFiles"] as? [String] ?? []
        for name in names.suffix(8).reversed() {
            guard !name.isEmpty, name.utf8.count <= 128, !name.contains("/"),
                  !name.contains("\\"), !name.utf8.contains(0) else { continue }
            let base = (name as NSString).deletingPathExtension
            for suffix in ["@3x.png", "@2x.png", ".png"] {
                let item = app.appendingPathComponent(base + suffix)
                guard let data = try? SigningArchive.read(item, limit: 2 << 20),
                      let icon = DisplayThumbnail.bytes(data, maxSide: 96),
                      icon.count < 65536 else { continue }
                return icon
            }
        }
        return nil
    }

    private func workDirectory() throws -> URL {
        let staging = fm.temporaryDirectory.appendingPathComponent("Signing-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return staging
    }

    /// Bundle identifiers of the main app and its embedded extensions,
    /// so Apple ID provisioning can request a profile for each.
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
        return Array(ids.prefix(12))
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
        certificateID: String? = nil, profileIDs: [String]? = nil, teamID: String? = nil,
        displayName: String? = nil, signedOutput: Bool? = nil, thumbnail: Data? = nil,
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
            certificateID: certificateID ?? previous?.certificateID,
            profileIDs: profileIDs ?? previous?.profileIDs,
            teamID: teamID ?? previous?.teamID, displayName: displayName, signedOutput: signedOutput,
            thumbnail: thumbnail)
        var records = signedApps().filter { $0.bundleID != id }
        records.append(record)
        let cacheCommit = cacheStore.commit(
            source: sourcePackage, record: record, registry: records,
            verify: { url in
                let info = try DVTIPAPackageInspector.inspect(url)
                return SigningPolicy.AppSnapshot(
                    bundleID: info.bundleID, version: info.version,
                    build: info.build)
            },
            saveRegistry: { try saveSignedApps($0) })
        if !cacheCommit.cacheSaved {
            // A same-version IPA can contain a different certificate, profile
            // or signature. A version match cannot attest the old cache.
            if previous != nil {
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
                        certificateID: String? = nil,
                        renameTarget: String? = nil,
                        cloneIntent: SigningPolicy.CloneIntent? = nil,
                        enhancements: SigningEnhancements = .none,
                        pluginIDs: [String] = [],
                        pluginWeakDowngrade: Bool = false,
                        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String = { _ in
                            throw AppleIDError.twoFactorRejected
                        },
                        installProgress: @escaping @Sendable (DVTInstallProgress) -> Void = { _ in },
                        report: @escaping @Sendable (String) -> Void) async throws -> SigningInstallOutcome {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard pending() == nil else { throw SigningLocalError.renewalPending }
        busy = true
        defer { busy = false }
        let staging = try workDirectory()
        defer { try? fm.removeItem(at: staging) }
        let boundID: String?
        switch task {
        case .renewApp(let record), .reinstall(let record), .update(let record, _, _):
            guard let pinned = record.certificateID else { throw SigningLocalError.certificateMissing }
            boundID = pinned
        case .manual: boundID = certificateID
        case .renewSelf: boundID = nil
        }
        var material = try SigningStorage.load(boundID)
        var identity = try material.identity()
        try SigningPolicy.checkIdentityNotExpired(validUntil: identity.validUntil)
        if let boundID, identity.fingerprint != boundID { throw SigningLocalError.damagedMaterial }
        if case .update = task { try Task.checkCancellation() }
        let canRefresh = SigningStorage.loadAccount()?.certificateID == identity.fingerprint
        let renewSelf = task.isSelfRenewal
        let app: URL
        let id = task.bundleID
        /// Immutable source snapshot inside this task's own
        /// work directory. Manual installs copy from the
        /// pending area, renewals copy from the renewal
        /// cache; neither writes to the other's area, so a
        /// renewal can never replace a pending import and a
        /// manual import can never replace a renewal cache.
        var cacheSnapshot: SigningPolicy.AppSnapshot?
        var prior: SignedReceipt?
        if renewSelf {
            guard Bundle.main.bundleIdentifier == SigningPolicy.aurora else { throw SigningLocalError.wrongTeam }
            let current = try BundleSigner.receipt(in: Bundle.main.bundleURL)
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
                    let fresh = try await DeveloperProvisioning(team: team).renewAurora(identity: identity, replacing: current)
                    material.profiles = profiles.filter { !componentIDs.contains($0.identifier) }.map(\.data) + fresh
                    try SigningStorage.save(material)
                } else if canRefresh, let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
                    report("Apple ID")
                    try await refreshAppleIDProfiles(
                        certificateID: identity.fingerprint, bundleIDs: componentIDs.sorted(),
                        appGroup: SigningPolicy.sharedGroup,
                        twoFactor: twoFactor, report: report)
                    material = try SigningStorage.load(identity.fingerprint)
                    identity = try material.identity()
                } else {
                    throw SigningLocalError.missingAccountOrProfiles
                }
            }
            let payload = staging.appendingPathComponent("Payload", isDirectory: true)
            try fm.createDirectory(at: payload, withIntermediateDirectories: false)
            app = payload.appendingPathComponent(Bundle.main.bundleURL.lastPathComponent, isDirectory: true)
            try fm.copyItem(at: Bundle.main.bundleURL, to: app)
            try SigningArchive.verifyExecutables(in: app)
        } else {
            // Resolve the task's own source and verify it
            // still is the identity the task was created for
            // before copying it into this task's work area.
            let origin: URL
            let expected: SigningTaskIdentity
            switch task {
            case .manual(let snapshot):
                let pending = try verifiedPending(snapshot)
                origin = pendingStore.packageURL
                expected = pending.identity
            case .update(let snapshot, let file, let advertised):
                let record = try verifiedRecord(snapshot)
                let info = try DVTIPAPackageInspector.inspect(file)
                guard record.autoRenewActive, record.renamedFrom == nil,
                      info.bundleID == record.bundleID, !info.isFairPlayEncrypted,
                      let version = info.version, let build = info.build,
                      VersionCompare.isValidVersion(version),
                      VersionCompare.isValidVersion(advertised),
                      VersionCompare.compare(version, advertised) == 0,
                      VersionCompare.isNewer(version, than: record.version)
                else { throw AppSourceIssue.mismatch }
                try await verifyRenewalInstalled(record: record, cache: record.snapshot)
                origin = file
                expected = SigningTaskIdentity(bundleID: record.bundleID, version: version, build: build)
            case .renewApp(let snapshot), .reinstall(let snapshot):
                let record = try verifiedRecord(snapshot)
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
                    throw SigningLocalError.renewalSuspended(.cacheMissing)
                }
                throw SigningLocalError.invalidArchive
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
                    throw SigningLocalError.renewalSuspended(.cacheMismatch)
                }
                throw SigningLocalError.invalidArchive
            }
            cacheSnapshot = SigningPolicy.AppSnapshot(
                bundleID: info.bundleID, version: info.version, build: info.build)
            app = try SigningArchive.extract(snapshot, in: staging)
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
            case .renewApp(let record), .reinstall(let record), .update(let record, _, _):
                selectionIDs = record.pluginIDs ?? []
                downgrade = record.pluginWeakDowngrade ?? false
            case .renewSelf:
                selectionIDs = []
                downgrade = false
            }
            if !selectionIDs.isEmpty {
                report("PluginInject")
                let store = PluginLibraryStore.shared
                let plugins = try store.resolve(ids: selectionIDs)
                _ = try PluginInjector.inject(
                    into: app, plugins: plugins, storeRoot: store.root,
                    weakDowngradeMissing: downgrade)
                try SigningArchive.verifyExecutables(in: app)
            }
        }
        // A confirmed rename applies only to a manual
        // import that cannot sign under its own identifier
        // with the saved material; the effective identifier
        // is what gets signed, installed, read back and
        // recorded, while the pending import keeps its
        // original identity until the install is verified.
        // The one exception is an explicit, user-confirmed
        // clone intent: under a full-wildcard profile the
        // original identifier is always "usable as-is", so a
        // clone would silently install under the original
        // identifier. `SigningPolicy.effectiveBundleID` owns
        // the decision; without a clone intent its rule is
        // exactly the historical guard above.
        var effectiveID = id
        var confirmedRenameTarget: String?
        if case .manual = task, let renameTarget, renameTarget != id {
            let saved = try material.profiles.map { try SigningProfile(data: $0) }
            let facts = saved.map {
                SigningPolicy.ProfileMatchFacts(
                    identifier: $0.identifier, expiration: $0.expiration,
                    containsCertificate: $0.certificates.contains(identity.certificate))
            }
            let decision = SigningPolicy.effectiveBundleID(
                originalID: id, renameTarget: renameTarget,
                cloneIntent: cloneIntent, profiles: facts, now: Date())
            if decision.renamed {
                effectiveID = decision.id
                confirmedRenameTarget = decision.id
            }
        }
        let recordedApp = try checkedRegistry().first(where: { $0.bundleID == effectiveID })
        if let pinned = recordedApp?.certificateID, pinned != identity.fingerprint {
            throw SigningLocalError.certificateMissing
        }
        let installKind: SigningPolicy.InstallKind = {
            switch task {
            case .renewSelf:
                return .selfRenewal
            case .update, .reinstall: return .upgrade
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
            try await verifyRenewalInstalled(record: record, cache: cacheSnapshot)
        }
        // A confirmed rename signs with the saved material
        // as-is; requesting fresh Apple ID profiles for the
        // original identifier would undo the user's choice.
        if !renewSelf, canRefresh, confirmedRenameTarget == nil,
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
            let targets = Self.componentIDs(in: app, fallback: id)
            let usable = targets.allSatisfy { target in
                saved.contains {
                    SigningPolicy.matches(pattern: $0.identifier, id: target)
                        && $0.certificates.contains(identity.certificate)
                        && $0.expiration > max(Date(), extensionFloor)
                }
            }
            if !usable {
                report("Apple ID")
                try await refreshAppleIDProfiles(certificateID: identity.fingerprint, bundleIDs: targets,
                                                 appGroup: nil,
                                                 twoFactor: twoFactor, report: report)
                material = try SigningStorage.load(identity.fingerprint)
                identity = try material.identity()
            }
        }
        try Task.checkCancellation()
        report("ZSign")
        let profiles = try material.profiles.map { try SigningProfile(data: $0) }.filter { profile in
            guard let prior else { return true }
            return profile.team == prior.team
        }
        if let boundID, identity.fingerprint != boundID { throw SigningLocalError.certificateMissing }
        let signerUDID = effectiveUDID(material.deviceUDID, team: material.team, existing: material)
        try checkImport(profiles, deviceUDID: signerUDID)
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
            case .renewApp(let record), .reinstall(let record), .update(let record, _, _):
                return record.increasedMemory == true
                    ? SigningEnhancements(increasedMemory: true) : .none
            case .renewSelf: return .none
            }
        }()
        let signed = try BundleSigner.signWithOutcome(
            copy: app, identity: identity, profiles: profiles,
            renewalExpiry: renewalExpiry, renameTo: confirmedRenameTarget,
            enhancements: effectiveEnhancements)
        let receipt = signed.receipt
        if let record = recordedApp, receipt.expiry < record.expiry {
            throw SigningFailure.noExtension
        }
        // The signed package must carry exactly the
        // identifier the user confirmed; a rename that did
        // not happen (or happened to another identifier)
        // never reaches the install channel.
        guard (signed.rename?.renamedMainID ?? id) == effectiveID,
              receipt.identifiers[effectiveID] != nil else {
            throw SigningLocalError.installUnverified
        }
        if let prior {
            guard receipt.team == prior.team, receipt.version == prior.version, receipt.build == prior.build else {
                throw SigningLocalError.wrongTeam
            }
        }
        if let team = recordedApp?.teamID, team != receipt.team { throw SigningLocalError.wrongTeam }
        let profileIDs = try BundleSigner.embeddedProfiles(in: app).map(\.uuid).sorted()
        let metadata = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist"))
        let displayName = metadata?["CFBundleDisplayName"] as? String ?? metadata?["CFBundleName"] as? String
        let output = staging.appendingPathComponent("signed.ipa")
        try SigningArchive.package(app, at: output, receipt: receipt, bundleID: effectiveID)
        try Task.checkCancellation()
        report("SignedVerified")
        report("LocalDevVPN")
        let store = DVTPairingStore()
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
                    switch task {
                    case .reinstall(let record):
                        return .reinstall(version: record.version, build: record.build)
                    case .renewApp(let record), .update(let record, _, _):
                        return .renewal(version: record.version, build: record.build)
                    case .manual, .renewSelf: return .any
                    }
                }()
                return try await pipeline.install(packageAt: output, expectation: expectation) { progress in
                    installProgress(progress)
                }
            } onCancel: {
                pipeline.cancel()
            }
            // Readback is by the effective identifier: the
            // pipeline looks the package's own (possibly
            // renamed) identifier up on the device.
            guard result.bundleID == effectiveID, result.version == receipt.version, result.build == receipt.build else {
                throw SigningLocalError.installUnverified
            }
            await transport.close()
            var cacheCommit = SigningCacheCommit(
                cacheSaved: true, registrySaved: true, error: nil)
            if !renewSelf {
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
                    sourcePackage: output,
                    renamedFrom: signed.rename?.originalMainID,
                    increasedMemory: {
                        if case .manual = task {
                            return effectiveEnhancements.increasedMemory
                        }
                        return nil
                    }(),
                    pluginIDs: [], pluginWeakDowngrade: false,
                    certificateID: identity.fingerprint, profileIDs: profileIDs,
                    teamID: receipt.team, displayName: displayName, signedOutput: true,
                    thumbnail: Self.thumbnail(in: app, info: metadata))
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
