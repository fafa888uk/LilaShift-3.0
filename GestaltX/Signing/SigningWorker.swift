// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigningEngine

struct SigningOverview: Sendable {
    var installed: SignedReceipt?
    var certificateExpiry: Date?
    var profileCount = 0
    var hasTeam = false
    var extraApp: String?
    var installedError: String?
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

    func overview() throws -> SigningOverview {
        var result = SigningOverview()
        if fm.fileExists(atPath: SigningStorage.folder.appendingPathComponent("material.bin").path) {
            let material = try SigningStorage.load()
            result.hasTeam = material.team != nil
            result.profileCount = material.profiles.count
            result.certificateExpiry = try? material.identity().validUntil
        }
        do { result.installed = try BundleSigner.receipt(in: Bundle.main.bundleURL) }
        catch { result.installedError = signingDescription(error) }
        if let imported { result.extraApp = "\(imported.id) · \(imported.version) (\(imported.build))" }
        return result
    }

    func configure(archive: Data, password: String, profiles: [Data], team: DeveloperTeam?) throws {
        guard !busy, pending() == nil else { throw SigningLocalError.renewalPending }
        let material = SigningMaterial(archive: archive, password: password, profiles: profiles, team: team)
        let identity = try material.identity()
        guard team != nil || !profiles.isEmpty else { throw SigningLocalError.missingAccountOrProfiles }
        for raw in profiles {
            let profile = try SigningProfile(data: raw)
            guard profile.expiration > Date(), profile.certificates.contains(identity.certificate) else {
                throw SigningFailure.profileMismatch
            }
        }
        try SigningStorage.save(material)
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
        imported = nil
        if fm.fileExists(atPath: ipa.path) { try fm.removeItem(at: ipa) }
        try fm.moveItem(at: copy, to: ipa)
        imported = (info.bundleID, version, build)
    }

    private func workDirectory() throws -> URL {
        let staging = fm.temporaryDirectory.appendingPathComponent("Signing-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return staging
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
    func signAndInstall(renewSelf: Bool, report: @escaping @Sendable (String) -> Void) async throws -> SignedReceipt {
        guard !busy else { throw DVTInstallError.alreadyInProgress }
        guard pending() == nil else { throw SigningLocalError.renewalPending }
        busy = true
        defer { busy = false }
        let staging = try workDirectory()
        defer { try? fm.removeItem(at: staging) }
        var material = try SigningStorage.load()
        let identity = try material.identity()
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
            if !SigningPolicy.requiredIDs.isSubset(of: Set(usable.map(\.identifier))) {
                guard let team = material.team else { throw SigningLocalError.missingAccountOrProfiles }
                report("Apple Developer")
                let fresh = try await DeveloperProvisioning(team: team).renewAurora(identity: identity, replacing: current)
                material.profiles = profiles.filter { !SigningPolicy.requiredIDs.contains($0.identifier) }.map(\.data) + fresh
                try SigningStorage.save(material)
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
        try Task.checkCancellation()
        report("ZSign")
        let profiles = try material.profiles.map { try SigningProfile(data: $0) }.filter { profile in
            guard let prior else { return true }
            return profile.team == prior.team
        }
        let receipt = try BundleSigner.sign(copy: app, identity: identity, profiles: profiles, currentExpiry: prior?.expiry)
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
                imported = nil
                try? fm.removeItem(at: ipa)
            }
            return receipt
        } catch {
            await transport.close()
            if renewSelf { try? clearPending() }
            throw error
        }
    }
}
