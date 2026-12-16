// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import ZSignBridge

public enum SigningFailure: String, Error, Equatable {
    case untrustedProfile, invalidIdentity, profileMismatch, missingCapability
    case invalidPackage, expired, duplicateBundle, signingFailed, readbackFailed, noExtension
}

public struct SigningIdentity: Sendable {
    public let certificate: Data
    public let validUntil: Date
    fileprivate let archive: Data
    fileprivate let password: String

    public init(archive: Data, password: String) throws {
        guard !password.utf8.contains(0), let identity = LSCertificate(archive, password),
              let der = identity["der"] as? Data, let end = identity["end"] as? Date else {
            throw SigningFailure.invalidIdentity
        }
        self.certificate = der
        self.validUntil = end
        self.archive = archive
        self.password = password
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
              application.hasPrefix(team + "."),
              let uuid = doc["UUID"] as? String, UUID(uuidString: uuid) != nil,
              let end = doc["ExpirationDate"] as? Date,
              let certs = doc["DeveloperCertificates"] as? [Data], !certs.isEmpty,
              ((doc["ProvisionedDevices"] as? [String])?.isEmpty == false ||
               (doc["ProvisionsAllDevices"] as? Bool) == true) else { throw SigningFailure.untrustedProfile }
        self.data = data
        self.identifier = String(application.dropFirst(team.count + 1))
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

    /// Real entitlement validation for import: the profile's
    /// allowlist must actually produce rights for its identifier
    /// (app group / packet-tunnel included for LilaShift ids),
    /// not merely parse. Wildcard profiles are probed with a
    /// concrete id under the pattern.
    /// `allowMissingTunnel` is for free-team LilaShift profiles:
    /// Apple never grants them packet-tunnel, and refusing them
    /// at import/login would block signing other apps too. The
    /// missing tunnel still fails clearly at self-renewal time.
    public func checkEntitlements(allowMissingTunnel: Bool = false) throws {
        _ = try rights(bundleID: SigningPolicy.probeID(pattern: identifier),
                       allowMissingTunnel: allowMissingTunnel)
    }

    func rights(bundleID: String, allowMissingTunnel: Bool = false) throws -> Data {
        let values = try PropertyListSerialization.propertyList(from: entitlementData, format: nil) as? [String: Any] ?? [:]
        let rights = try SigningPolicy.entitlements(allowed: values, team: team, id: bundleID,
                                                    allowMissingTunnel: allowMissingTunnel)
        return try PropertyListSerialization.data(fromPropertyList: rights, format: .xml, options: 0)
    }
}

public enum SigningPolicy {
    public static let aurora = "com.fafa.lilashift.aurora"
    public static let requiredIDs = Set([aurora, aurora + ".ShareExtension", aurora + ".PacketTunnel"])

    public static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 255 &&
        id.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.utf8.allSatisfy { byte in
                (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45
            }
        }
    }

    /// Wildcard profiles (`TEAM.*`, `TEAM.com.example.*`) are how
    /// enterprise material is issued; they must match by pattern, not
    /// exact equality, or import succeeds and signing always refuses.
    public static func matches(pattern: String, id: String) -> Bool {
        if pattern == id || pattern == "*" { return true }
        guard pattern.hasSuffix(".*") else { return false }
        return id.hasPrefix(String(pattern.dropLast(1)))
    }


    public static func probeID(pattern: String) -> String {
        if pattern == "*" { return "probe" }
        if pattern.hasSuffix(".*") { return String(pattern.dropLast(1)) + "probe" }
        return pattern
    }

    /// The team/device scope of one profile, separated from
    /// the signed profile itself so import checks are testable
    /// without Apple-signed fixtures.
    public struct ProfileScope: Sendable, Equatable {
        public let team: String
        public let devices: [String]
        public let provisionsAllDevices: Bool
        public init(team: String, devices: [String], provisionsAllDevices: Bool) {
            self.team = team
            self.devices = devices
            self.provisionsAllDevices = provisionsAllDevices
        }
    }

    public enum ProfileImportCheck: Sendable, Equatable {
        case ok, teamMismatch, deviceMismatch, deviceUnknown
    }

    /// UDIDs appear dashed or bare, upper or lower case,
    /// depending on the source; compare the hex digits only.
    public static func normalizedUDID(_ value: String) -> String {
        value.uppercased().filter { $0 != "-" }
    }

    public static func coversDevice(_ scope: ProfileScope, deviceUDID: String) -> Bool {
        scope.provisionsAllDevices
            || scope.devices.contains { normalizedUDID($0) == normalizedUDID(deviceUDID) }
    }

    /// Import-stage gate for a batch of profiles: one team
    /// across the whole batch, and every profile must cover
    /// this device (or provision all devices). Without a
    /// known UDID, only all-device profiles can pass; the
    /// caller must surface that instead of saving blind.
    public static func checkProfiles(_ scopes: [ProfileScope],
                                     deviceUDID: String?) -> ProfileImportCheck {
        guard let first = scopes.first else { return .ok }
        guard scopes.allSatisfy({ $0.team == first.team }) else { return .teamMismatch }
        let scoped = scopes.filter { !$0.provisionsAllDevices }
        if scoped.isEmpty { return .ok }
        guard let deviceUDID, DeveloperTeam.isValidDeviceUDID(deviceUDID) else {
            return .deviceUnknown
        }
        guard scoped.allSatisfy({ coversDevice($0, deviceUDID: deviceUDID) }) else {
            return .deviceMismatch
        }
        return .ok
    }

    static func entitlements(allowed: [String: Any], team: String, id: String,
                             allowMissingTunnel: Bool = false) throws -> [String: Any] {
        let app = team + "." + id
        guard validID(id),
              let pattern = allowed["application-identifier"] as? String,
              pattern.hasPrefix(team + "."),
              matches(pattern: String(pattern.dropFirst(team.count + 1)), id: id),
              allowed["com.apple.developer.team-identifier"] as? String == team else {
            throw SigningFailure.profileMismatch
        }
        let wildcard = pattern.hasSuffix(".*") || pattern == team + ".*"
        var rights: [String: Any] = ["application-identifier": app, "com.apple.developer.team-identifier": team]
        if let allow = allowed["get-task-allow"] as? Bool { rights["get-task-allow"] = allow }
        let keyGroups = allowed["keychain-access-groups"] as? [String] ?? []
        if keyGroups.contains(app) || keyGroups.contains(team + ".*") { rights["keychain-access-groups"] = [app] }
        if requiredIDs.contains(id) {
            let groupKey = "com.apple.security.application-groups"
            let groups = allowed[groupKey] as? [String] ?? []
            let shared = "group." + aurora
            // Wildcard enterprise profiles never carry app-group or
            // tunnel entitlements. Refusing them makes Facet unusable
            // (the helper rejects other-app identifiers); accepting
            // them signs without those capabilities instead.
            guard groups.contains(shared) || wildcard else { throw SigningFailure.missingCapability }
            var selected = groups.contains(shared) ? [shared] : []
            if id != aurora + ".ShareExtension" {
                let tunnelKey = "com.apple.developer.networking.networkextension"
                let hasTunnel = (allowed[tunnelKey] as? [String])?.contains("packet-tunnel-provider") == true
                guard hasTunnel || wildcard || allowMissingTunnel else { throw SigningFailure.missingCapability }
                if hasTunnel { rights[tunnelKey] = ["packet-tunnel-provider"] }
                let optional = "systemgroup.com.apple.mobilegestaltcache"
                if groups.contains(optional) { selected.append(optional) }
            }
            if !selected.isEmpty { rights[groupKey] = selected }
        }
        return rights
    }

    /// The one device every profile agrees on, if any: lets an
    /// imported profile supply the UDID when pairing has not.
    /// Ambiguous (multi-device) sets return nil, never a guess.
    public static func singleProvisionedDevice(_ groups: [[String]]) -> String? {
        var seen: [String: String] = [:]
        for device in groups.flatMap({ $0 }) {
            let key = normalizedUDID(device)
            if seen[key] == nil { seen[key] = device }
        }
        return seen.count == 1 ? seen.values.first : nil
    }

    /// Reminder moment `leadDays` before expiry (clamped to
    /// 1...6: free-team profiles live 7 days), never in the past
    /// and never after expiry.
    public static func futureReminder(expiry: Date, now: Date, leadDays: Int = 3) -> Date? {
        guard expiry > now.addingTimeInterval(1) else { return nil }
        let lead = TimeInterval(min(6, max(1, leadDays))) * 86400
        return max(now.addingTimeInterval(1), expiry.addingTimeInterval(-lead))
    }

    /// An expired certificate must be refused when material is
    /// saved, not discovered later at renewal time.
    public static func checkIdentityNotExpired(validUntil: Date, now: Date = Date()) throws {
        guard validUntil > now else { throw SigningFailure.expired }
    }

    public static func checkRenewal(current: Date, proposed: Date, now: Date) throws {
        guard proposed > now else { throw SigningFailure.expired }
        guard proposed > current else { throw SigningFailure.noExtension }
    }
}

public struct SignedReceipt: Codable, Equatable, Sendable {
    public let identifiers: [String: String]
    public let expiry: Date
    public let team: String
    public let version: String
    public let build: String

    public func validates(_ installed: SignedReceipt, previous: Date) -> Bool {
        self == installed && installed.expiry > previous
    }
}

public enum BundleSigner {
    private struct Component {
        let root: URL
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
        if main.id == SigningPolicy.aurora && ids != SigningPolicy.requiredIDs { throw SigningFailure.invalidPackage }
        return result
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

    /// The caller owns a private disposable copy, never the live application.
    public static func sign(copy app: URL, identity: SigningIdentity, profiles: [SigningProfile],
                            currentExpiry: Date? = nil, now: Date = Date()) throws -> SignedReceipt {
        let components = try inventory(app)
        let selected = try components.map { item -> SigningProfile in
            let matches = profiles.filter { SigningPolicy.matches(pattern: $0.identifier, id: item.id) && $0.certificates.contains(identity.certificate) }
            guard let profile = matches.max(by: { $0.expiration < $1.expiration }) else { throw SigningFailure.profileMismatch }
            guard profile.expiration > now, identity.validUntil > now else { throw SigningFailure.expired }
            return profile
        }
        guard Set(selected.map(\.team)).count == 1, let minDate = selected.map(\.expiration).min() else {
            throw SigningFailure.profileMismatch
        }
        let expiry = min(identity.validUntil, minDate)
        if let currentExpiry { try SigningPolicy.checkRenewal(current: currentExpiry, proposed: expiry, now: now) }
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
            try profile.rights(bundleID: components[i].id).write(to: rights)
            paths.append(file.path)
            entitlements.append(rights.path)
        }
        guard LSSignBundle(app.path, key.path, identity.password, paths, entitlements) else {
            throw SigningFailure.signingFailed
        }
        for (index, item) in components.enumerated() {
            let profile = try Data(contentsOf: item.root.appendingPathComponent("embedded.mobileprovision"))
            guard profile == selected[index].data,
                  fm.fileExists(atPath: item.root.appendingPathComponent("_CodeSignature/CodeResources").path) else {
                throw SigningFailure.readbackFailed
            }
        }
        let result = try receipt(in: app, identity: identity)
        guard result.expiry == expiry else { throw SigningFailure.readbackFailed }
        return result
    }
}
