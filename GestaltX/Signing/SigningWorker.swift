// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine

struct SigningOverview: Sendable {
    var installed: SignedReceipt?
    var certificateExpiry: Date?
    var profileCount = 0
    var earliestProfileExpiry: Date?
    var hasTeam = false
    var appleIDUsername: String?
    var appleIDTeam: String?
    var appleIDTeamIsFree: Bool?
    var appleIDDeviceUDID: String?
    var extraApp: String?
    var signedApps: [SignedAppRecord] = []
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
struct SignedAppRecord: Codable, Sendable, Equatable, Identifiable {
    var bundleID: String
    var version: String
    var build: String
    var expiry: Date
    var signedAt: Date
    var id: String { bundleID }
}

struct PendingRenewal: Codable, Sendable {
    let before: Date
    let expected: SignedReceipt
    let requested: Date
}

actor SigningWorker {
    private let fm = FileManager.default
    private var busy = false
    private var imported: (id: String, version: String, build: String)?
    private var ipa: URL { SigningStorage.folder.appendingPathComponent("input.ipa") }
    private var pendingURL: URL { SigningStorage.folder.appendingPathComponent("pending.plist") }
    private var registryURL: URL { SigningStorage.folder.appendingPathComponent("signed-apps.plist") }
    private func storedIPA(_ bundleID: String) -> URL {
        SigningStorage.folder.appendingPathComponent("apps", isDirectory: true)
            .appendingPathComponent(bundleID + ".ipa")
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
    }

    /// Stage a previously signed app for renewal from its kept IPA.
    func stageSignedApp(_ bundleID: String) throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard let record = signedApps().first(where: { $0.bundleID == bundleID }),
              fm.fileExists(atPath: storedIPA(bundleID).path) else {
            throw SigningLocalError.invalidArchive
        }
        try SigningStorage.prepare()
        if fm.fileExists(atPath: ipa.path) { try fm.removeItem(at: ipa) }
        try fm.copyItem(at: storedIPA(bundleID), to: ipa)
        imported = (record.bundleID, record.version, record.build)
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

    func overview() throws -> SigningOverview {
        var result = SigningOverview()
        var material: SigningMaterial?
        if fm.fileExists(atPath: SigningStorage.folder.appendingPathComponent("material.bin").path) {
            material = try SigningStorage.load()
            result.hasTeam = material?.team != nil
            result.profileCount = material?.profiles.count ?? 0
            result.earliestProfileExpiry = material?.profiles
                .compactMap { try? SigningProfile(data: $0).expiration }.min()
            result.certificateExpiry = try? material?.identity().validUntil
        }
        if let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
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
        if let imported { result.extraApp = "\(imported.id) · \(imported.version) (\(imported.build))" }
        result.signedApps = signedApps()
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
        let udid = [overview.appleIDDeviceUDID, material?.team?.deviceUDID]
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
            coversDevice: !usable.isEmpty && usable.allSatisfy { covers($0) })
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
        [supplied, team?.deviceUDID, existing?.team?.deviceUDID,
         SigningStorage.loadAccount()?.deviceUDID]
            .compactMap { $0 }
            .first { DeveloperTeam.isValidDeviceUDID($0) }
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
        let existing = try? SigningStorage.load()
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
                variant: profile.identifier == SigningPolicy.tunnelID ? .full : .free)
            fresh.append(profile)
        }
        try checkImport(fresh, deviceUDID: udid)
        let sameCertificate = existing?.archive == archive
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
                    variant: profile.identifier == SigningPolicy.tunnelID ? .full : .free)
            } catch {
                if isNew { throw error }
                continue
            }
            usable.append(raw)
        }
        let material = SigningMaterial(
            archive: archive, password: password, profiles: usable,
            team: team ?? (sameCertificate ? existing?.team : nil))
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
                variant: profile.identifier == SigningPolicy.tunnelID ? .full : .free)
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
                    variant: profile.identifier == SigningPolicy.tunnelID ? .full : .free)) != nil
            }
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
                    try? SigningStorage.saveAccount(AppleIDAccount(
                        username: username, password: password, deviceUDID: deviceUDID,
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
            team: nil)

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
              let material = try? SigningStorage.load() else { return nil }
        return (material.archive, material.password, account.teamID)
    }

    /// Re-runs the Apple ID flow for the given bundle identifiers and
    /// merges the fresh profiles into the saved material. Used by
    /// renewal and by signing other apps whose profile is missing.
    private func refreshAppleIDProfiles(bundleIDs: [String], appGroup: String?,
                                        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String,
                                        report: @escaping @Sendable (String) -> Void) async throws {
        guard let account = SigningStorage.loadAccount(), !account.teamID.isEmpty else {
            throw SigningLocalError.missingAccountOrProfiles
        }
        let prior = try? SigningStorage.load()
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
            ?? SigningMaterial(archive: result.archive, password: result.archivePassword,
                               profiles: [], team: nil)
        if material.archive != result.archive {
            material.archive = result.archive
            material.password = result.archivePassword
            material.profiles = []
        }
        let freshIDs = Set(try result.profiles.map { try SigningProfile(data: $0).identifier })
        material.profiles = material.profiles.filter { raw in
            guard let profile = try? SigningProfile(data: raw) else { return false }
            return !freshIDs.contains(profile.identifier)
        } + result.profiles
        var saved = account
        saved.teamID = result.teamID
        saved.teamIsFree = result.teamIsFree
        saved.state = result.state
        try SigningStorage.commit(material: material, account: saved,
                                  priorMaterial: prior,
                                  priorAccount: SigningStorage.loadAccount() ?? account)
    }

    func forget() throws {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        try SigningStorage.erase()
        imported = nil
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
        // Replace only after the new package is fully staged
        // beside the old one; any failure keeps the old
        // package and its imported state.
        try Self.replaceFile(at: ipa, with: copy)
        imported = (info.bundleID, version, build)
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

    /// A fresh, user-paired local connection avoids changing any active
    /// simulation or submitting a location command just to install an app.
    func signAndInstall(renewSelf: Bool,
                        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String = { _ in
                            throw AppleIDError.twoFactorRejected
                        },
                        report: @escaping @Sendable (String) -> Void) async throws -> SignedReceipt {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard pending() == nil else { throw SigningLocalError.renewalPending }
        busy = true
        defer { busy = false }
        let staging = try workDirectory()
        defer { try? fm.removeItem(at: staging) }
        var material = try SigningStorage.load()
        var identity = try material.identity()
        let app: URL
        let id: String
        var prior: SignedReceipt?
        if renewSelf {
            guard Bundle.main.bundleIdentifier == SigningPolicy.aurora else { throw SigningLocalError.wrongTeam }
            let current = try BundleSigner.receipt(in: Bundle.main.bundleURL)
            prior = current
            id = SigningPolicy.aurora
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
                } else if let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
                    report("Apple ID")
                    try await refreshAppleIDProfiles(
                        bundleIDs: componentIDs.sorted(),
                        appGroup: SigningPolicy.sharedGroup,
                        twoFactor: twoFactor, report: report)
                    material = try SigningStorage.load()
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
            guard let imported else { throw SigningLocalError.invalidArchive }
            id = imported.id
            app = try SigningArchive.extract(ipa, in: staging)
            let info = try DVTIPAPackageInspector.inspect(ipa)
            guard info.bundleID == id, info.version == imported.version, info.build == imported.build else {
                throw SigningLocalError.invalidArchive
            }
        }
        if !renewSelf, let account = SigningStorage.loadAccount(), !account.teamID.isEmpty {
            let saved = try material.profiles.map { try SigningProfile(data: $0) }
            // Renewal must extend validity: a profile that merely
            // has not expired yet would re-sign to the same expiry.
            let recordedExpiry = signedApps().first(where: { $0.bundleID == id })?.expiry
            let usable = saved.contains {
                $0.identifier == id && $0.certificates.contains(identity.certificate)
                    && $0.expiration > max(Date(), recordedExpiry ?? .distantPast)
            }
            if !usable {
                report("Apple ID")
                try await refreshAppleIDProfiles(bundleIDs: Self.componentIDs(in: app, fallback: id),
                                                 appGroup: nil,
                                                 twoFactor: twoFactor, report: report)
                material = try SigningStorage.load()
                identity = try material.identity()
            }
        }
        try Task.checkCancellation()
        report("ZSign")
        let profiles = try material.profiles.map { try SigningProfile(data: $0) }.filter { profile in
            guard let prior else { return true }
            return profile.team == prior.team
        }
        let currentExpiry = prior?.expiry
            ?? (renewSelf ? nil : signedApps().first(where: { $0.bundleID == id })?.expiry)
        let receipt = try BundleSigner.sign(copy: app, identity: identity, profiles: profiles, currentExpiry: currentExpiry)
        if let prior {
            guard receipt.team == prior.team, receipt.version == prior.version, receipt.build == prior.build else {
                throw SigningLocalError.wrongTeam
            }
        }
        let output = staging.appendingPathComponent("signed.ipa")
        try SigningArchive.package(app, at: output, receipt: receipt, bundleID: id)
        try Task.checkCancellation()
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
                try await pipeline.install(packageAt: output) { progress in
                    if progress.fraction == 0 || progress.fraction == 1 {
                        report(progress.stage.rawValue)
                    }
                }
            } onCancel: {
                pipeline.cancel()
            }
            guard result.bundleID == id, result.version == receipt.version, result.build == receipt.build else {
                throw SigningLocalError.installUnverified
            }
            await transport.close()
            if !renewSelf {
                // Keep the IPA and record for expiry renewal and
                // validity display; only a verified install (device
                // readback above) is recorded, never a submission.
                try SigningStorage.prepare()
                let stored = storedIPA(id)
                try fm.createDirectory(at: stored.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                if fm.fileExists(atPath: stored.path) { try fm.removeItem(at: stored) }
                try fm.copyItem(at: ipa, to: stored)
                var records = signedApps().filter { $0.bundleID != id }
                records.append(SignedAppRecord(
                    bundleID: id, version: receipt.version, build: receipt.build,
                    expiry: receipt.expiry, signedAt: Date()))
                try saveSignedApps(records)
            }
            return receipt
        } catch {
            await transport.close()
            if renewSelf { try? clearPending() }
            throw error
        }
    }
}
