// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import ZSignBridge

public struct SigningIdentity: Sendable {
    public let certificate: Data
    public let validUntil: Date
    public var fingerprint: String {
        SHA256.hash(data: certificate).map { String(format: "%02x", $0) }.joined()
    }
    fileprivate let archive: Data
    fileprivate let password: String

    public init(archive: Data, password: String) throws {
        guard !password.utf8.contains(0), let identity = LSCertificate(archive, password) else {
            throw SigningFailure.invalidIdentity
        }
        if let reason = identity["failure"] as? String {
            throw IdentityImportError(rawValue: reason) ?? .parse
        }
        guard let der = identity["der"] as? Data, let end = identity["end"] as? Date else {
            throw SigningFailure.invalidIdentity
        }
        self.certificate = der
        self.validUntil = end
        self.archive = archive
        self.password = password
    }
}

/// A bare certificate (.cer, DER or PEM) inspected for
/// display only. It carries no private key, so it can never
/// sign; the UI must say so instead of offering it as signing
/// material. (.pfx is PKCS#12 like .p12 and goes through
/// `SigningIdentity` instead.)
public struct SigningCertificateInfo: Sendable, Equatable {
    public let subject: String
    public let issuer: String
    public let validUntil: Date
    public let der: Data
    public var hasPrivateKey: Bool { false }
    public var canSign: Bool { false }
    /// SHA-256 of the DER encoding, in the same format as
    /// `SigningIdentity.fingerprint`, so a viewed certificate
    /// can be compared against stored signing material.
    public var fingerprint: String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// True when this viewed certificate is the very
    /// certificate inside a signable identity. Matching is an
    /// aid for pairing material; it never makes this
    /// certificate itself signable.
    public func matches(_ identity: SigningIdentity) -> Bool {
        der == identity.certificate
    }

    /// True when a profile lists this certificate among its
    /// developer certificates.
    public func matches(profile: SigningProfile) -> Bool {
        profile.certificates.contains(der)
    }

    public init(data: Data) throws {
        guard !data.isEmpty, data.count <= 1 << 20,
              let info = LSCertificateInfo(data),
              let subject = info["subject"] as? String,
              let issuer = info["issuer"] as? String,
              let end = info["end"] as? Date,
              let der = info["der"] as? Data else {
            throw SigningFailure.invalidIdentity
        }
        self.subject = subject
        self.issuer = issuer
        self.validUntil = end
        self.der = der
    }
}

/// Only an Apple-signed profile may supply identity, expiry or entitlements.
/// A profile is an allowlist, never the executable's entire entitlement set.
public struct SigningProfile: Sendable {
    public let data: Data
    public let identifier: String
    public let team: String
    public let expiration: Date
    public let uuid: String
    public let certificates: [Data]
    public let appIDPrefix: String
    public var grantedKeys: [String] { entitlementValues.keys.sorted() }

    /// Devices this profile may install on; empty only for
    /// all-device (enterprise) profiles.
    public let devices: [String]
    public let provisionsAllDevices: Bool
    private let entitlementData: Data

    public init(data: Data) throws {
        guard let payload = LSVerifiedProfile(data),
              let doc = try PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any],
              let team = (doc["TeamIdentifier"] as? [String])?.first, !team.isEmpty,
              let values = doc["Entitlements"] as? [String: Any],
              let application = values["application-identifier"] as? String,
              let prefix = (doc["ApplicationIdentifierPrefix"] as? [String])?.first(where: {
                  !$0.isEmpty && !$0.contains(".") && application.hasPrefix($0 + ".")
              }), values["com.apple.developer.team-identifier"] as? String == team,
              let uuid = doc["UUID"] as? String, UUID(uuidString: uuid) != nil,
              let end = doc["ExpirationDate"] as? Date,
              let certs = doc["DeveloperCertificates"] as? [Data], !certs.isEmpty,
              ((doc["ProvisionedDevices"] as? [String])?.isEmpty == false ||
               (doc["ProvisionsAllDevices"] as? Bool) == true) else { throw SigningFailure.untrustedProfile }
        self.data = data
        self.appIDPrefix = prefix
        self.identifier = String(application.dropFirst(prefix.count + 1))
        self.team = team
        self.uuid = uuid
        self.expiration = end
        self.certificates = certs

        self.devices = doc["ProvisionedDevices"] as? [String] ?? []
        self.provisionsAllDevices = (doc["ProvisionsAllDevices"] as? Bool) == true
        self.entitlementData = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }


    public var scope: SigningPolicy.ProfileScope {
        SigningPolicy.ProfileScope(team: team, devices: devices,
                                   provisionsAllDevices: provisionsAllDevices)
    }

    private var entitlementValues: [String: Any] {
        (try? PropertyListSerialization.propertyList(from: entitlementData, format: nil)
            as? [String: Any]) ?? [:]
    }

    /// Wildcard (enterprise-style) profile: it can cover many
    /// bundle identifiers but normally carries no App Group or
    /// Network Extension grant. Capability reporting must say
    /// "not granted" for those, never infer them from the
    /// wildcard match itself.
    public var isWildcard: Bool {
        identifier == "*" || identifier.hasSuffix(".*")
    }

    /// App Groups this profile actually grants (empty when the
    /// profile grants none, wildcard profiles included).
    public var grantedAppGroups: [String] {
        entitlementValues["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// Whether this profile actually grants the packet-tunnel
    /// Network Extension. A wildcard match is not a grant.
    public var grantsPacketTunnel: Bool {
        (entitlementValues["com.apple.developer.networking.networkextension"]
            as? [String])?.contains("packet-tunnel-provider") == true
    }

    /// Whether this profile actually grants the increased
    /// memory limit the sign-time enhancement injects. Most
    /// personal-team and random-identifier profiles do not;
    /// the interface warns before signing and signing itself
    /// refuses rather than emitting an ungranted entitlement
    /// installd would reject.
    public var grantsIncreasedMemory: Bool {
        entitlementValues[SigningEnhancements.increasedMemoryKey] as? Bool == true
    }

    /// Real entitlement validation for import: the profile's
    /// allowlist must actually produce rights for its identifier
    /// (app group / packet-tunnel included for LilaShift ids),
    /// not merely parse. Wildcard profiles are probed with a
    /// concrete id under the pattern.
    /// `allowMissingTunnel` is for free-team LilaShift profiles:
    /// Apple never grants them packet-tunnel, and refusing them
    /// at import/login would block signing other apps too. The
    /// missing tunnel still fails clearly when signing a Full
    /// package, whose tunnel extension needs the grant.
    /// `variant` is the package shape being signed: a Free
    /// package never requests the Network Extension at all, so
    /// its profiles are checked without it.
    public func checkEntitlements(allowMissingTunnel: Bool = false,
                                  variant: SigningPolicy.BuildVariant = .full) throws {
        _ = try rights(bundleID: SigningPolicy.probeID(pattern: identifier),
                       allowMissingTunnel: allowMissingTunnel, variant: variant)
    }

    func rights(bundleID: String, allowMissingTunnel: Bool = false,
                variant: SigningPolicy.BuildVariant = .full,
                enhancements: SigningEnhancements = .none,
                requested: [String: Any] = [:]) throws -> Data {
        let values = try PropertyListSerialization.propertyList(from: entitlementData, format: nil) as? [String: Any] ?? [:]
        let rights = try SigningPolicy.entitlements(allowed: values, team: team, id: bundleID,
                                                    allowMissingTunnel: allowMissingTunnel,
                                                    variant: variant,
                                                    enhancements: enhancements, requested: requested,
                                                    prefix: appIDPrefix)
        return try PropertyListSerialization.data(fromPropertyList: rights, format: .xml, options: 0)
    }
}

public enum BundleSigner {
    private struct Component {
        let root: URL
        let executableURL: URL
        let id: String
        let version: String
        let build: String

        init(_ root: URL) throws {
            let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
            guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let id = info["CFBundleIdentifier"] as? String, SigningPolicy.validID(id),
                  let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty,
                  executable != ".", executable != "..", !executable.contains("/"), !executable.contains("\\"),
                  !executable.utf8.contains(0),
                  try root.appendingPathComponent(executable).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                  let version = info["CFBundleShortVersionString"] as? String,
                  let build = info["CFBundleVersion"] as? String else { throw SigningFailure.invalidPackage }
            self.root = root
            self.executableURL = root.appendingPathComponent(executable)
            self.id = id
            self.version = version
            self.build = build
        }
    }

    private static func inventory(_ app: URL) throws -> [Component] {
        let main = try Component(app)
        var result = [main]
        var ids: Set<String> = [main.id]
        var enumerationFailed = false
        guard let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
            errorHandler: { _, _ in enumerationFailed = true; return false }) else { throw SigningFailure.invalidPackage }
        for case let file as URL in files {
            let attributes = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard attributes.isSymbolicLink != true else { throw SigningFailure.invalidPackage }
            if attributes.isDirectory == true && ["app", "appex"].contains(file.pathExtension) {
                let component = try Component(file)
                guard component.id.hasPrefix(main.id + "."), ids.insert(component.id).inserted else {
                    throw SigningFailure.duplicateBundle
                }
                result.append(component)
            }
        }
        guard !enumerationFailed else { throw SigningFailure.invalidPackage }
        // LilaShift itself must be exactly one of the two
        // package shapes; anything else (share missing,
        // tunnel without share, unknown extra) fails closed.
        if main.id == SigningPolicy.aurora,
           SigningPolicy.variant(componentIDs: ids) == nil {
            throw SigningFailure.invalidPackage
        }
        return result
    }

    /// The variant of the package at `app`, read from its
    /// embedded components. Other apps return nil.
    public static func variant(in app: URL) throws -> SigningPolicy.BuildVariant? {
        let components = try inventory(app)
        guard components.first?.id == SigningPolicy.aurora else { return nil }
        return SigningPolicy.variant(componentIDs: Set(components.map(\.id)))
    }

    public static func embeddedProfiles(in app: URL) throws -> [SigningProfile] {
        try inventory(app).map { item in
            let profile = try SigningProfile(data: Data(contentsOf: item.root.appendingPathComponent("embedded.mobileprovision")))
            guard SigningPolicy.matches(pattern: profile.identifier, id: item.id) else { throw SigningFailure.profileMismatch }
            return profile
        }
    }

    public static func receipt(in app: URL, identity: SigningIdentity? = nil) throws -> SignedReceipt {
        let main = try Component(app)
        let profiles = try embeddedProfiles(in: app)
        guard let first = profiles.first, profiles.allSatisfy({ $0.team == first.team }),
              let expiration = profiles.map(\.expiration).min() else { throw SigningFailure.profileMismatch }
        if let identity, !profiles.allSatisfy({ $0.certificates.contains(identity.certificate) }) {
            throw SigningFailure.profileMismatch
        }
        let components = try inventory(app)
        let ids = Dictionary(uniqueKeysWithValues: zip(components, profiles).map { ($0.id, Data(SHA256.hash(data: $1.data)).base64EncodedString()) })
        return SignedReceipt(identifiers: ids, expiry: min(expiration, identity?.validUntil ?? expiration),
                             team: first.team, version: main.version, build: main.build)
    }

    /// What one signing job produced: the verified receipt
    /// (keyed by the identifiers actually signed) and the
    /// rename that was applied, when the package was renamed
    /// to the explicit profile's identifier.
    public struct Outcome: Sendable {
        public let receipt: SignedReceipt
        public let rename: SigningPolicy.RenamePlan?
        public init(receipt: SignedReceipt, rename: SigningPolicy.RenamePlan?) {
            self.receipt = receipt
            self.rename = rename
        }
    }

    /// The caller owns a private disposable copy, never the live application.
    /// `renewalExpiry` is the current expiry a renewal must
    /// extend beyond; pass nil for first installs and
    /// ordinary upgrades, which only need a future expiry.
    public static func sign(copy app: URL, identity: SigningIdentity, profiles: [SigningProfile],
                            renewalExpiry: Date? = nil, now: Date = Date(),
                            renameTo: String? = nil,
                            enhancements: SigningEnhancements = .none) throws -> SignedReceipt {
        try signWithOutcome(copy: app, identity: identity, profiles: profiles,
                            renewalExpiry: renewalExpiry, now: now,
                            renameTo: renameTo,
                            enhancements: enhancements).receipt
    }

    /// Signs the disposable copy. `renameTo` is the explicit
    /// identifier the user confirmed renaming to (the
    /// identifier a random bundle-ID profile is bound to);
    /// it applies only when no usable profile already
    /// matches the main identifier as-is, so a package that
    /// can sign under its own identifier is never renamed,
    /// and wildcard material never renames at all. Every
    /// component is preflighted against its effective
    /// (possibly renamed) identifier before any Info.plist
    /// is touched: an extension without a usable profile
    /// for its renamed identifier fails by name
    /// (`SigningRenameError`) instead of being dropped or
    /// signed with the main profile installd would reject.
    public static func signWithOutcome(
        copy app: URL, identity: SigningIdentity, profiles: [SigningProfile],
        renewalExpiry: Date? = nil, now: Date = Date(),
        renameTo: String? = nil,
        enhancements: SigningEnhancements = .none) throws -> Outcome {
        let components = try inventory(app)
        // Enhancements are for other apps. LilaShift's own
        // package shape (self-renewal included) never takes
        // sign-time edits, and an invalid enhancement fails
        // before any profile work or plist rewrite.
        if !enhancements.isEmpty {
            guard components.first?.id != SigningPolicy.aurora else {
                throw SigningEnhancementError.notApplicableToSelf
            }
            try enhancements.validate()
        }
        guard identity.validUntil > now, let main = components.first else {
            throw SigningFailure.expired
        }
        func facts() -> [SigningPolicy.ProfileMatchFacts] {
            profiles.map {
                SigningPolicy.ProfileMatchFacts(
                    identifier: $0.identifier, expiration: $0.expiration,
                    containsCertificate: $0.certificates.contains(identity.certificate))
            }
        }
        func usableProfile(for id: String) -> SigningProfile? {
            profiles.filter {
                SigningPolicy.matches(pattern: $0.identifier, id: id)
                    && $0.certificates.contains(identity.certificate)
                    && $0.expiration > now
            }.max(by: { $0.expiration < $1.expiration })
        }
        var plan: SigningPolicy.RenamePlan?
        if let renameTo, renameTo != main.id,
           usableProfile(for: main.id) == nil {
            guard let rename = SigningPolicy.renamePlan(
                mainID: main.id, componentIDs: components.map(\.id),
                profileIdentifier: renameTo) else {
                throw SigningProfileError(
                    componentID: main.id,
                    diagnosis: SigningPolicy.diagnoseProfile(
                        componentID: main.id, profiles: facts(), now: now))
            }
            plan = rename
        }
        let effectiveIDs = components.map { plan?.componentIDs[$0.id] ?? $0.id }
        guard main.id == SigningPolicy.aurora || SigningPolicy.requiredIDs.isDisjoint(with: effectiveIDs)
        else { throw SigningFailure.invalidPackage }
        let variant = main.id == SigningPolicy.aurora
            ? (SigningPolicy.variant(componentIDs: Set(components.map(\.id))) ?? .full) : .full
        var authorizations: [Data] = []
        var selected: [SigningProfile] = []
        var missing: [SigningRenameError.Component] = []
        for (index, item) in components.enumerated() {
            let effectiveID = effectiveIDs[index]
            try Task.checkCancellation()
            let candidates = profiles.filter {
                SigningPolicy.matches(pattern: $0.identifier, id: effectiveID)
                    && $0.expiration > now && $0.certificates.contains(identity.certificate)
            }.sorted { $0.expiration > $1.expiration }
            if !candidates.isEmpty {
                let requests = try ComponentEntitlements.read(item.executableURL)
                var failure: Error = SigningFailure.profileMismatch
                for profile in candidates {
                    do {
                        let rights = try profile.rights(bundleID: effectiveID, variant: variant,
                            enhancements: index == 0 ? enhancements : .none, requested: requests)
                        authorizations.append(rights)
                        selected.append(profile)
                        break
                    } catch { failure = error }
                }
                guard selected.count + missing.count == index + 1 else { throw failure }
            } else if plan != nil, index > 0 {
                missing.append(SigningRenameError.Component(
                    originalID: item.id, renamedID: effectiveID))
            } else {
                throw SigningProfileError(
                    componentID: effectiveID,
                    diagnosis: SigningPolicy.diagnoseProfile(
                        componentID: effectiveID, profiles: facts(), now: now))
            }
        }
        if let plan, !missing.isEmpty {
            throw SigningRenameError(
                originalMainID: plan.originalMainID,
                renamedMainID: plan.renamedMainID,
                missingComponents: missing)
        }
        guard Set(selected.map(\.team)).count == 1, let minDate = selected.map(\.expiration).min() else {
            throw SigningProfileError(
                componentID: effectiveIDs.first ?? "",
                diagnosis: .teamMismatch(teams: Array(Set(selected.map(\.team))).sorted()))
        }
        let expiry = min(identity.validUntil, minDate)
        try SigningPolicy.checkValidity(
            kind: renewalExpiry == nil ? .firstInstall : .renewal,
            current: renewalExpiry, proposed: expiry, now: now)
        if let plan {
            // Rewrite every component's Info.plist before
            // signing so the signature, the embedded
            // profiles and the entitlements all describe the
            // renamed identifiers, then read the package
            // back: the inventory must show exactly the
            // renamed component set.
            for item in components {
                let plistURL = item.root.appendingPathComponent("Info.plist")
                guard let info = try PropertyListSerialization.propertyList(
                    from: Data(contentsOf: plistURL), format: nil) as? [String: Any]
                else { throw SigningFailure.invalidPackage }
                let rewritten = SigningPolicy.rewrittenInfoPlist(info, plan: plan)
                try PropertyListSerialization.data(
                    fromPropertyList: rewritten, format: .binary, options: 0)
                    .write(to: plistURL, options: .atomic)
            }
            let renamed = try inventory(app)
            guard renamed.first?.id == plan.renamedMainID,
                  Set(renamed.map(\.id)) == Set(effectiveIDs) else {
                throw SigningFailure.readbackFailed
            }
        }
        if !enhancements.isEmpty {
            // Memory grant is checked against the profile
            // that will actually sign the main component,
            // before the bundle is touched: no grant, no
            // signing, and the caller reports exactly that.
            if enhancements.increasedMemory,
               selected.first?.grantsIncreasedMemory != true {
                throw SigningEnhancementError.memoryLimitNotGranted
            }
            // 120 Hz / display name / icon / plist edits land
            // on the main bundle after any rename rewrite, so
            // the signature covers the enhanced package.
            try enhancements.apply(toAppAt: app)
        }
        let fm = FileManager.default
        let working = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: working, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: working) }
        let key = working.appendingPathComponent("identity.p12")
        #if os(iOS)
        try identity.archive.write(to: key, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try identity.archive.write(to: key, options: .atomic)
        #endif
        var paths: [String] = [], entitlements: [String] = []
        for (i, profile) in selected.enumerated() {
            let file = working.appendingPathComponent("\(i).mobileprovision")
            let rights = working.appendingPathComponent("\(i).plist")
            try profile.data.write(to: file)
            try authorizations[i].write(to: rights)
            paths.append(file.path)
            entitlements.append(rights.path)
        }
        guard LSSignBundle(app.path, key.path, identity.password, paths, entitlements) else {
            throw SigningFailure.signingFailed
        }
        for (index, item) in components.enumerated() {
            let profile = try Data(contentsOf: item.root.appendingPathComponent("embedded.mobileprovision"))
            let actual = try ComponentEntitlements.read(item.executableURL)
            guard let expected = try PropertyListSerialization.propertyList(
                    from: authorizations[index], format: nil) as? [String: Any],
                  NSDictionary(dictionary: expected).isEqual(to: actual),
                  profile == selected[index].data,
                  fm.fileExists(atPath: item.root.appendingPathComponent("_CodeSignature/CodeResources").path) else {
                throw SigningFailure.readbackFailed
            }
        }
        let result = try receipt(in: app, identity: identity)
        guard result.expiry == expiry,
              Set(result.identifiers.keys) == Set(effectiveIDs) else {
            throw SigningFailure.readbackFailed
        }
        return Outcome(receipt: result, rename: plan)
    }
}
