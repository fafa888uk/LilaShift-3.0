// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import ZSignBridge

public enum SigningFailure: String, Error, Equatable {
    case untrustedProfile, invalidIdentity, profileMismatch, missingCapability
    case invalidPackage, expired, duplicateBundle, signingFailed, readbackFailed, noExtension
}

/// The phase of the signing execution chain a failure came
/// from. Observation only: a stage is attached to an error
/// as it leaves a guard so the next failure names the guard,
/// the component it was judging and the original diagnosis,
/// instead of surfacing as one of several near-identical
/// mismatch sentences. Attaching a stage never changes
/// whether a guard throws, what it throws, or in which order
/// the guards run.
public enum SigningStage: String, Sendable, Equatable {
    case materialSelection
    case entitlementGeneration
    case bridgeSigning
    case indexReadback
    case receiptReadback
    case deviceGate
    case workerVerification
    case renamePlan

    public var chineseName: String {
        switch self {
        case .materialSelection: return "材料选材"
        case .entitlementGeneration: return "权利生成"
        case .bridgeSigning: return "桥接签名"
        case .indexReadback: return "索引回读"
        case .receiptReadback: return "回执回读"
        case .deviceGate: return "执行前设备门"
        case .workerVerification: return "Worker 后验"
        case .renamePlan: return "改名计划"
        }
    }

    public var englishName: String {
        switch self {
        case .materialSelection: return "Material selection"
        case .entitlementGeneration: return "Entitlement generation"
        case .bridgeSigning: return "Bridge signing"
        case .indexReadback: return "Index readback"
        case .receiptReadback: return "Receipt readback"
        case .deviceGate: return "Pre-execution device gate"
        case .workerVerification: return "Worker verification"
        case .renamePlan: return "Rename plan"
        }
    }
}

/// A chain failure carrying its stage, the component it was
/// guarding (nil when the guard judges the whole package or
/// the material set rather than one component) and the
/// original error untouched. Consumers that switch on the
/// original error types unwrap this first; the wrapped
/// error's identity and wording are unchanged.
public struct SigningStageError: Error {
    public let stage: SigningStage
    public let componentID: String?
    public let underlying: Error
    public init(stage: SigningStage, componentID: String?, underlying: Error) {
        self.stage = stage
        self.componentID = componentID
        self.underlying = underlying
    }
}

/// Runs one chain step and attaches the step's stage (and
/// the component in context) to whatever it throws. An error
/// that already carries a stage keeps the innermost one, so
/// a guard's own tag is never overwritten by an outer step.
public func signingStageTagged<T>(_ stage: SigningStage, _ componentID: String?,
                                  _ body: () throws -> T) throws -> T {
    do { return try body() }
    catch let staged as SigningStageError { throw staged }
    catch { throw SigningStageError(stage: stage, componentID: componentID, underlying: error) }
}

/// No saved profile can sign this component, with the
/// component identifier and the classified reason, so the
/// interface can name both identifiers instead of reporting
/// a bare mismatch the user cannot act on.
public struct SigningProfileError: Error, Equatable, Sendable {
    public let componentID: String
    public let diagnosis: SigningPolicy.ProfileMatchDiagnosis
    public init(componentID: String, diagnosis: SigningPolicy.ProfileMatchDiagnosis) {
        self.componentID = componentID
        self.diagnosis = diagnosis
    }
}

/// Renaming to the profile-bound identifier cannot finish
/// because one or more extensions have no usable profile
/// for their renamed identifier. iOS requires every
/// extension to carry a profile matching its own
/// identifier, and an explicit main-app profile cannot be
/// derived into extension profiles, so signing fails
/// naming each extension instead of silently dropping it
/// or embedding a profile installd would reject.
public struct SigningRenameError: Error, Equatable, Sendable {
    public struct Component: Equatable, Sendable {
        public let originalID: String
        public let renamedID: String
        public init(originalID: String, renamedID: String) {
            self.originalID = originalID
            self.renamedID = renamedID
        }
    }
    public let originalMainID: String
    public let renamedMainID: String
    public let missingComponents: [Component]
    public init(originalMainID: String, renamedMainID: String,
                missingComponents: [Component]) {
        self.originalMainID = originalMainID
        self.renamedMainID = renamedMainID
        self.missingComponents = missingComponents
    }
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

    /// Rights for one component. `singleProfileDerivation`
    /// is the single-profile mode: this profile signs the
    /// whole package (the zsign shape) and the component's
    /// identifier is not the one the profile was issued for,
    /// so the pattern match is waived and the identifiers
    /// are derived onto the component instead. Only the
    /// caller that anchored the package on this profile may
    /// pass it, and never for LilaShift's own components.
    func rights(bundleID: String, allowMissingTunnel: Bool = false,
                variant: SigningPolicy.BuildVariant = .full,
                enhancements: SigningEnhancements = .none,
                singleProfileDerivation: Bool = false) throws -> Data {
        let values = try PropertyListSerialization.propertyList(from: entitlementData, format: nil) as? [String: Any] ?? [:]
        let rights = try SigningPolicy.entitlements(allowed: values, team: team, id: bundleID,
                                                    allowMissingTunnel: allowMissingTunnel,
                                                    variant: variant,
                                                    enhancements: enhancements,
                                                    singleProfileDerivation: singleProfileDerivation)
        return try PropertyListSerialization.data(fromPropertyList: rights, format: .xml, options: 0)
    }
}

public enum SigningPolicy {
    public static let aurora = "com.fafa.lilashift.aurora"
    public static let shareID = aurora + ".ShareExtension"
    public static let tunnelID = aurora + ".PacketTunnel"
    public static let widgetsID = aurora + ".Widgets"
    public static let sharedGroup = "group." + aurora

    /// One source tree, two packages. Free embeds no Packet
    /// Tunnel extension and never requests the Network
    /// Extension entitlement, so a free personal team can sign
    /// and renew it. Full embeds the tunnel and keeps every
    /// capability check. Both shapes embed the share extension
    /// and the widgets extension (Control Center controls);
    /// the widgets extension is a plain App Group component
    /// like the share extension — no Network Extension, no
    /// system group. The variant is read from the package
    /// itself (its component set), never assumed, so the same
    /// binary renews correctly in either shape and a Free
    /// install is never blocked by a missing tunnel grant.
    public enum BuildVariant: String, Codable, Sendable, Equatable, CaseIterable {
        case free, full

        public var includesTunnel: Bool { self == .full }
        public var componentIDs: Set<String> { SigningPolicy.componentIDs(variant: self) }
    }

    public static func componentIDs(variant: BuildVariant) -> Set<String> {
        variant == .full ? [aurora, shareID, widgetsID, tunnelID] : [aurora, shareID, widgetsID]
    }

    /// The variant a component set describes, or nil when the
    /// set is neither shape (missing share extension, tunnel
    /// without share, unknown extra component). Callers must
    /// fail closed on nil instead of guessing.
    ///
    /// Packages built before the Widgets extension existed carry
    /// one of the two legacy shapes (no Widgets component). Those
    /// still describe their variant, so an already-signed copy of
    /// LilaShift keeps renewing and inspecting under the new
    /// engine instead of failing closed; only packages produced
    /// now must contain Widgets, which `componentIDs(variant:)`
    /// and the packaging verifiers keep enforcing.
    public static func variant(componentIDs ids: Set<String>) -> BuildVariant? {
        if let current = BuildVariant.allCases.first(where: { $0.componentIDs == ids }) {
            return current
        }
        if ids == [aurora, shareID] { return .free }
        if ids == [aurora, shareID, tunnelID] { return .full }
        return nil
    }

    /// Full-package component set. Kept for callers that
    /// genuinely mean the complete package; variant-aware
    /// code uses `componentIDs(variant:)` instead.
    public static let requiredIDs = componentIDs(variant: .full)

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

    /// Whether the profile embedded in one component is the
    /// profile that was allowed to sign it. The ordinary shape
    /// is a profile whose identifier matches the component's
    /// own identifier. Single-profile derivation is the one
    /// exception: the main component's profile is embedded
    /// verbatim into every extension, so an extension also
    /// accepts a profile matching the main identifier, as long
    /// as the extension is a sub-identifier of the main
    /// component (the shape the package inventory enforces).
    /// A profile bound to any other identifier — a sibling
    /// extension's, or an unrelated app's — stays foreign.
    public static func embeddedProfileCovers(
        profileIdentifier: String, componentID: String, mainID: String
    ) -> Bool {
        if matches(pattern: profileIdentifier, id: componentID) { return true }
        return componentID.hasPrefix(mainID + ".")
            && matches(pattern: profileIdentifier, id: mainID)
    }


    /// The facts about one saved profile that decide whether
    /// it can sign a given component, separated from the
    /// Apple-signed profile itself so the diagnosis below is
    /// testable without signed fixtures.
    public struct ProfileMatchFacts: Sendable, Equatable {
        public let identifier: String
        public let expiration: Date
        public let containsCertificate: Bool
        public init(identifier: String, expiration: Date, containsCertificate: Bool) {
            self.identifier = identifier
            self.expiration = expiration
            self.containsCertificate = containsCertificate
        }
    }

    /// Why no saved profile can sign a component. The cases
    /// are kept apart because the way out differs: a random
    /// bundle-ID certificate (its profile is bound to some
    /// other identifier) can never sign this package as-is,
    /// while a matching profile that lacks the certificate
    /// means the wrong certificate was imported.
    public enum ProfileMatchDiagnosis: Sendable, Equatable {
        case ok
        case noProfiles
        /// Profiles containing the certificate exist, but
        /// none is bound to this identifier (random
        /// bundle-ID material signing another app).
        case identifierMismatch(available: [String])
        /// A profile is bound to this identifier, but the
        /// imported certificate is not inside it.
        case certificateMismatch(matching: [String])
        /// Neither the identifier nor the certificate lines
        /// up with any saved profile.
        case identifierAndCertificateMismatch(available: [String])
        /// A matching profile containing the certificate
        /// exists but has expired.
        case expired(matching: [String])
        /// Usable profiles span more than one team.
        case teamMismatch(teams: [String])
    }

    public static func diagnoseProfile(
        componentID: String, profiles: [ProfileMatchFacts], now: Date
    ) -> ProfileMatchDiagnosis {
        guard !profiles.isEmpty else { return .noProfiles }
        let matching = profiles.filter { matches(pattern: $0.identifier, id: componentID) }
        let usable = matching.filter { $0.containsCertificate && $0.expiration > now }
        if !usable.isEmpty { return .ok }
        if matching.contains(where: { $0.containsCertificate }) {
            return .expired(matching: Array(Set(matching.map(\.identifier))).sorted())
        }
        if !matching.isEmpty {
            return .certificateMismatch(matching: Array(Set(matching.map(\.identifier))).sorted())
        }
        let withCertificate = profiles.filter(\.containsCertificate)
        let available = Array(Set(profiles.map(\.identifier))).sorted()
        return withCertificate.isEmpty
            ? .identifierAndCertificateMismatch(available: available)
            : .identifierMismatch(
                available: Array(Set(withCertificate.map(\.identifier))).sorted())
    }

    /// A profile identifier bound to exactly one bundle
    /// identifier (random bundle-ID material), as opposed
    /// to a wildcard pattern that already covers many.
    public static func isExplicitIdentifier(_ pattern: String) -> Bool {
        pattern != "*" && !pattern.hasSuffix(".*") && validID(pattern)
    }

    /// Renaming one package to the identifier its explicit
    /// profile is bound to: the main identifier becomes the
    /// profile identifier and every extension keeps its
    /// original suffix under the new main identifier
    /// (`com.zhosix.glass.Widget` renamed to a profile bound
    /// to `com.random9x.app` becomes
    /// `com.random9x.app.Widget`), which is the shape iOS
    /// requires of embedded components.
    public struct RenamePlan: Sendable, Equatable {
        public let originalMainID: String
        public let renamedMainID: String
        /// Original component identifier -> renamed one,
        /// including the main app itself.
        public let componentIDs: [String: String]
        public init(originalMainID: String, renamedMainID: String,
                    componentIDs: [String: String]) {
            self.originalMainID = originalMainID
            self.renamedMainID = renamedMainID
            self.componentIDs = componentIDs
        }
        public func renamedID(for originalID: String) -> String? {
            componentIDs[originalID]
        }
    }

    /// The rename a package needs to sign under an explicit
    /// profile bound to another identifier, or nil when no
    /// rename applies or is allowed: wildcard profiles
    /// never rename, a profile already bound to the main
    /// identifier needs none, LilaShift itself is never
    /// renamed, the target must not collide with a
    /// LilaShift component, and every component must sit
    /// under the original main identifier with a renamed
    /// identifier that stays valid.
    public static func renamePlan(mainID: String, componentIDs: [String],
                                  profileIdentifier: String) -> RenamePlan? {
        guard isExplicitIdentifier(profileIdentifier),
              profileIdentifier != mainID,
              validID(mainID), mainID != aurora,
              !requiredIDs.contains(profileIdentifier),
              componentIDs.contains(mainID),
              Set(componentIDs).count == componentIDs.count else { return nil }
        var mapping: [String: String] = [:]
        for id in componentIDs {
            let renamed: String
            if id == mainID {
                renamed = profileIdentifier
            } else if id.hasPrefix(mainID + ".") {
                renamed = profileIdentifier + String(id.dropFirst(mainID.count))
            } else {
                return nil
            }
            guard validID(renamed) else { return nil }
            mapping[id] = renamed
        }
        guard Set(mapping.values).count == mapping.count else { return nil }
        return RenamePlan(originalMainID: mainID,
                          renamedMainID: profileIdentifier,
                          componentIDs: mapping)
    }

    /// Explicit identifiers this package could be renamed
    /// to with the saved material: unexpired profiles
    /// containing the certificate, bound to an identifier
    /// other than the package's own. Empty when a usable
    /// profile already matches the package as-is (no rename
    /// needed) and when only wildcard, expired or
    /// certificate-less profiles exist (rename cannot help).
    public static func renameCandidates(
        mainID: String, profiles: [ProfileMatchFacts], now: Date
    ) -> [String] {
        let usable = profiles.filter {
            $0.containsCertificate && $0.expiration > now
        }
        guard !usable.contains(where: {
            matches(pattern: $0.identifier, id: mainID)
        }) else { return [] }
        let explicit = Set(usable.map(\.identifier).filter {
            isExplicitIdentifier($0) && $0 != mainID
                && !requiredIDs.contains($0) && mainID != aurora
        })
        // A profile bound under another candidate is that
        // candidate's extension profile, not a main-app
        // rename target.
        return explicit.filter { candidate in
            !explicit.contains { candidate.hasPrefix($0 + ".") }
        }.sorted()
    }

    /// One component's Info.plist rewritten for a rename.
    /// Identifier references that must follow the bundle
    /// identifier are rewritten (the component's own
    /// identifier, the watch companion identifier, URL type
    /// names, background-task and user-activity identifiers
    /// derived from the bundle identifier, and string values
    /// inside NSExtension). URL schemes are deliberately
    /// left alone: they are not tied to the profile, and
    /// keeping the original scheme preserves deep-link and
    /// OAuth callbacks that address the app by it.
    public static func rewrittenInfoPlist(
        _ info: [String: Any], plan: RenamePlan
    ) -> [String: Any] {
        func renamed(_ value: String) -> String? {
            if let mapped = plan.componentIDs[value] { return mapped }
            if value.hasPrefix(plan.originalMainID + ".") {
                return plan.renamedMainID
                    + String(value.dropFirst(plan.originalMainID.count))
            }
            return nil
        }
        func rewriteValue(_ value: Any) -> Any {
            switch value {
            case let text as String:
                return renamed(text) ?? text
            case let list as [Any]:
                return list.map(rewriteValue)
            case let dict as [String: Any]:
                return dict.mapValues(rewriteValue)
            default:
                return value
            }
        }
        var result = info
        for key in ["CFBundleIdentifier", "WKCompanionAppBundleIdentifier"] {
            if let value = result[key] as? String, let new = renamed(value) {
                result[key] = new
            }
        }
        if let types = result["CFBundleURLTypes"] as? [[String: Any]] {
            result["CFBundleURLTypes"] = types.map { type in
                var type = type
                if let name = type["CFBundleURLName"] as? String,
                   let new = renamed(name) {
                    type["CFBundleURLName"] = new
                }
                return type
            }
        }
        for key in ["BGTaskSchedulerPermittedIdentifiers",
                    "NSUserActivityTypes"] {
            if let values = result[key] as? [String] {
                result[key] = values.map { renamed($0) ?? $0 }
            }
        }
        if let extensionInfo = result["NSExtension"] {
            result["NSExtension"] = rewriteValue(extensionInfo)
        }
        return result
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

    /// Keychain groups of a profile rewritten for one
    /// component, under the passthrough rule used for
    /// third-party packages: a group survives only when it
    /// belongs to this team and to this package. The team's
    /// wildcard group stays as-is; the main app's group is
    /// derived to the component's own group (extensions do
    /// not share the main app's keychain group unless the
    /// profile grants the wildcard); a group naming the
    /// component itself is kept verbatim. Groups of another
    /// team or of an unrelated identifier are dropped — the
    /// one deliberate narrowing of the passthrough, since
    /// carrying them over would hand this package another
    /// app's keychain.
    static func rewrittenKeychainGroups(allowed: [String: Any], team: String,
                                        id: String) -> [String] {
        let app = team + "." + id
        var result: [String] = []
        for group in allowed["keychain-access-groups"] as? [String] ?? [] {
            let rewritten: String?
            if group == team + ".*" || group == app {
                rewritten = group
            } else if group.hasPrefix(team + ".") {
                let groupID = String(group.dropFirst(team.count + 1))
                rewritten = id.hasPrefix(groupID + ".") ? app : nil
            } else {
                rewritten = nil
            }
            if let rewritten, !result.contains(rewritten) { result.append(rewritten) }
        }
        return result
    }

    static func entitlements(allowed: [String: Any], team: String, id: String,
                             allowMissingTunnel: Bool = false,
                             variant: BuildVariant = .full,
                             enhancements: SigningEnhancements = .none,
                             singleProfileDerivation: Bool = false) throws -> [String: Any] {
        let app = team + "." + id
        guard validID(id),
              let pattern = allowed["application-identifier"] as? String,
              pattern.hasPrefix(team + "."),
              singleProfileDerivation
                || matches(pattern: String(pattern.dropFirst(team.count + 1)), id: id),
              allowed["com.apple.developer.team-identifier"] as? String == team else {
            throw SigningFailure.profileMismatch
        }
        let wildcard = pattern.hasSuffix(".*") || pattern == team + ".*"
        var rights: [String: Any] = ["application-identifier": app, "com.apple.developer.team-identifier": team]
        if let allow = allowed["get-task-allow"] as? Bool { rights["get-task-allow"] = allow }
        let keyGroups = allowed["keychain-access-groups"] as? [String] ?? []
        if keyGroups.contains(app) || keyGroups.contains(team + ".*") { rights["keychain-access-groups"] = [app] }
        if requiredIDs.contains(id) {
            // A tunnel component only exists in a Full package;
            // signing one under Free rules would strip the very
            // entitlement it needs, so refuse the combination.
            guard variant.includesTunnel || id != tunnelID else {
                throw SigningFailure.missingCapability
            }
            let groupKey = "com.apple.security.application-groups"
            let groups = allowed[groupKey] as? [String] ?? []
            // Wildcard enterprise profiles never carry app-group or
            // tunnel entitlements. Refusing them makes Facet unusable
            // (the helper rejects other-app identifiers); accepting
            // them signs without those capabilities instead. A Free
            // package likewise signs with the App Group only when
            // the profile actually grants it: the share extension
            // then degrades to the file picker instead of blocking
            // login, signing and renewal. Full keeps the strict
            // requirement.
            guard groups.contains(sharedGroup) || wildcard || variant == .free else {
                throw SigningFailure.missingCapability
            }
            var selected = groups.contains(sharedGroup) ? [sharedGroup] : []
            // Only the main app and the tunnel carry the Network
            // Extension entitlement and the MobileGestalt system
            // group. The share and widgets extensions are plain
            // App Group components: stamping packet-tunnel
            // rights onto them would break their install, so
            // they take the share path (shared group only).
            // This optional capability is for the host Wi-Fi sharing UI only.
            // Never require it for signing or propagate it to another IPA.
            let wifi = "com.apple.developer.networking.wifi-info"
            if id == aurora, allowed[wifi] as? Bool == true { rights[wifi] = true }
            if id == aurora || id == tunnelID {
                if variant.includesTunnel {
                    let tunnelKey = "com.apple.developer.networking.networkextension"
                    let hasTunnel = (allowed[tunnelKey] as? [String])?.contains("packet-tunnel-provider") == true
                    guard hasTunnel || wildcard || allowMissingTunnel else { throw SigningFailure.missingCapability }
                    if hasTunnel { rights[tunnelKey] = ["packet-tunnel-provider"] }
                }
                // Free never requests the Network Extension, even
                // when a paid profile happens to grant it: the
                // package has no tunnel to authorize.
                let optional = "systemgroup.com.apple.mobilegestaltcache"
                if groups.contains(optional) { selected.append(optional) }
            }
            if !selected.isEmpty { rights[groupKey] = selected }
        } else {
            // Third-party components take the profile's
            // grants as issued. Every entitlement key the
            // profile carries passes through verbatim
            // (aps-environment, associated-domains, iCloud
            // containers, HealthKit and any future key),
            // because Apple granted them for this App ID when
            // the profile was signed; dropping keys the
            // signer does not recognise silently breaks push,
            // handoff and similar features in a package that
            // installs fine. Only the keys that must name
            // this component are rewritten: the application
            // identifier and team identifier above, and the
            // keychain groups here. Two deliberate narrowings
            // remain: keychain groups of another team or an
            // unrelated identifier are dropped by the rewrite
            // (they would hand this package another app's
            // keychain), and application-groups keeps only
            // the group.* entries the profile grants — system
            // groups are LilaShift/system material grants,
            // not rights to hand to a third-party package.
            let managedKeys: Set<String> = [
                "application-identifier",
                "com.apple.developer.team-identifier",
                "get-task-allow",
                "keychain-access-groups",
                "com.apple.security.application-groups",
                // The Wi-Fi info key is a host-only capability
                // of LilaShift itself (see the requiredIDs
                // branch): established policy is to never
                // propagate it to another IPA, so it stays out
                // of the passthrough as a named narrowing.
                "com.apple.developer.networking.wifi-info",
                // The two kernel memory keys are decided solely
                // by the enhancement gate below (inject when
                // requested and granted, throw when requested
                // without the grant). Left in the passthrough
                // they would leak in whenever the profile grants
                // them, even when nobody requested the
                // enhancement — an unrequested entitlement in
                // the signed output.
                SigningEnhancements.increasedMemoryKey,
                SigningEnhancements.extendedVirtualAddressingKey,
            ]
            for (key, value) in allowed where !managedKeys.contains(key) {
                rights[key] = value
            }
            let keychain = rewrittenKeychainGroups(allowed: allowed, team: team, id: id)
            if keychain.isEmpty { rights.removeValue(forKey: "keychain-access-groups") }
            else { rights["keychain-access-groups"] = keychain }
            let groupKey = "com.apple.security.application-groups"
            let granted = (allowed[groupKey] as? [String] ?? [])
                .filter { $0.hasPrefix("group.") }
            var seen: Set<String> = []
            let groups = granted.filter { seen.insert($0).inserted }
            if !groups.isEmpty { rights[groupKey] = groups }
        }
        // Sign-time increased memory: injected only when the
        // profile actually grants it. Requesting it without
        // the grant is an explicit failure, never a silent
        // skip and never an ungranted entitlement installd
        // would reject after signing. Extended virtual
        // addressing rides along only when granted; it is a
        // companion, not a requirement. The caller passes
        // enhancements for the main component only, so
        // extensions never receive the memory rights.
        if enhancements.increasedMemory {
            guard allowed[SigningEnhancements.increasedMemoryKey] as? Bool == true else {
                throw SigningEnhancementError.memoryLimitNotGranted
            }
            rights[SigningEnhancements.increasedMemoryKey] = true
            if allowed[SigningEnhancements.extendedVirtualAddressingKey] as? Bool == true {
                rights[SigningEnhancements.extendedVirtualAddressingKey] = true
            }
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
    /// One staged expiry reminder. The renewal centre policy
    /// is fixed: first reminder 3 days out, an automatic
    /// renewal attempt window opening 2 days out, and an
    /// important reminder 1 day out. Stages already in the
    /// past collapse to "now" only for the most urgent stage
    /// still ahead of expiry, so a late install does not fire
    /// three notifications at once.
    public struct ReminderStage: Sendable, Equatable {
        public enum Kind: String, Sendable, Equatable {
            case first, attempt, urgent
        }
        public let kind: Kind
        public let leadDays: Int
        public let date: Date
    }

    public static func reminderSchedule(expiry: Date, now: Date,
                                        firstLeadDays: Int = 3) -> [ReminderStage] {
        guard expiry > now.addingTimeInterval(1) else { return [] }
        // The first reminder may be moved earlier, never
        // later than the 3-day policy point.
        let first = min(6, max(3, firstLeadDays))
        let stages: [(ReminderStage.Kind, Int)] = [(.first, first), (.attempt, 2), (.urgent, 1)]
        var result: [ReminderStage] = []
        for (kind, lead) in stages {
            let date = expiry.addingTimeInterval(-TimeInterval(lead) * 86400)
            if date > now {
                result.append(ReminderStage(kind: kind, leadDays: lead, date: date))
            }
        }
        if result.isEmpty {
            // Inside the last day: one urgent reminder now,
            // never after expiry.
            result.append(ReminderStage(kind: .urgent, leadDays: 1,
                                        date: now.addingTimeInterval(1)))
        }
        return result
    }

    /// One expiry that may need reminders: LilaShift itself
    /// or one recorded app. Suspended records are excluded
    /// from reminders and scheduling until resumed.
    public struct ReminderCandidate: Sendable, Equatable {
        public let id: String
        public let label: String
        public let expiry: Date
        public let suspended: Bool
        public init(id: String, label: String, expiry: Date, suspended: Bool) {
            self.id = id
            self.label = label
            self.expiry = expiry
            self.suspended = suspended
        }
    }

    public struct ScheduledReminder: Sendable, Equatable {
        public let candidateID: String
        public let label: String
        public let kind: ReminderStage.Kind
        public let leadDays: Int
        public let date: Date
        public let expiry: Date
    }

    public struct ExpiredNotice: Sendable, Equatable {
        public let candidateID: String
        public let label: String
        public let expiry: Date
    }

    /// The full reminder plan across every candidate.
    /// Expired entries produce a one-time expired notice
    /// and never block future reminders for other apps;
    /// each future entry gets its own staged reminders.
    /// `nextWake` is when background renewal should next
    /// be attempted (the earliest attempt window, or now
    /// when something is already due or expired).
    public struct ReminderPlan: Sendable, Equatable {
        public let scheduled: [ScheduledReminder]
        public let expired: [ExpiredNotice]
        public let nextWake: Date?
    }

    public static func reminderPlan(candidates: [ReminderCandidate],
                                    now: Date,
                                    firstLeadDays: Int = 3) -> ReminderPlan {
        var scheduled: [ScheduledReminder] = []
        var expired: [ExpiredNotice] = []
        var wake: Date?
        for candidate in candidates where !candidate.suspended {
            if candidate.expiry <= now {
                expired.append(ExpiredNotice(candidateID: candidate.id,
                                             label: candidate.label,
                                             expiry: candidate.expiry))
                wake = now
                continue
            }
            for stage in reminderSchedule(expiry: candidate.expiry, now: now,
                                          firstLeadDays: firstLeadDays) {
                scheduled.append(ScheduledReminder(
                    candidateID: candidate.id, label: candidate.label,
                    kind: stage.kind, leadDays: stage.leadDays,
                    date: stage.date, expiry: candidate.expiry))
            }
            let attempt = candidate.expiry.addingTimeInterval(-2 * 86400)
            wake = min(wake ?? attempt, attempt)
        }
        if let current = wake, current < now { wake = now }
        return ReminderPlan(scheduled: scheduled, expired: expired, nextWake: wake)
    }

    /// Whole days remaining until expiry, rounded up so
    /// "expires tomorrow morning" still reads as 1 day, and
    /// never negative.
    public static func remainingDays(expiry: Date, now: Date) -> Int {
        max(0, Int(ceil(expiry.timeIntervalSince(now) / 86400)))
    }

    /// Measured capability facts for one signing material set,
    /// combined into the six answers the capability page
    /// shows. Every input is a real measurement (parsed
    /// profile grants, certificate validity, device coverage);
    /// a wildcard profile match alone grants nothing here.
    public struct CapabilityFacts: Sendable, Equatable {
        public var variant: BuildVariant
        public var identityValid: Bool
        /// A saved profile matches the certificate, is
        /// unexpired and covers this device.
        public var hasUsableProfile: Bool
        /// Saved profiles cover every component of the
        /// installed variant and would extend its expiry.
        public var coversInstalledComponents: Bool
        public var mainGrantsPacketTunnel: Bool
        public var tunnelGrantsPacketTunnel: Bool
        public var mainGrantsSharedGroup: Bool
        public var shareGrantsSharedGroup: Bool
        public var coversDevice: Bool
        /// Every component profile passes the same
        /// entitlement check signing itself applies for
        /// this package shape (strict for Full, no tunnel
        /// requested for Free, wildcard signable without
        /// grants). Team type is not an input: only the
        /// grants actually issued matter.
        public var componentGrantsSatisfied: Bool

        public init(variant: BuildVariant, identityValid: Bool, hasUsableProfile: Bool,
                    coversInstalledComponents: Bool, mainGrantsPacketTunnel: Bool,
                    tunnelGrantsPacketTunnel: Bool, mainGrantsSharedGroup: Bool,
                    shareGrantsSharedGroup: Bool, coversDevice: Bool,
                    componentGrantsSatisfied: Bool) {
            self.variant = variant
            self.identityValid = identityValid
            self.hasUsableProfile = hasUsableProfile
            self.coversInstalledComponents = coversInstalledComponents
            self.mainGrantsPacketTunnel = mainGrantsPacketTunnel
            self.tunnelGrantsPacketTunnel = tunnelGrantsPacketTunnel
            self.mainGrantsSharedGroup = mainGrantsSharedGroup
            self.shareGrantsSharedGroup = shareGrantsSharedGroup
            self.coversDevice = coversDevice
            self.componentGrantsSatisfied = componentGrantsSatisfied
        }
    }

    public struct Capabilities: Sendable, Equatable {
        public let appSigning: Bool
        public let selfRenewal: Bool
        public let systemVPN: Bool
        public let shareExtension: Bool
        public let appGroups: Bool
        public let deviceAuthorized: Bool
    }

    public static func capabilities(_ facts: CapabilityFacts) -> Capabilities {
        Capabilities(
            appSigning: facts.identityValid && facts.hasUsableProfile && facts.coversDevice,
            selfRenewal: facts.identityValid && facts.coversInstalledComponents
                && facts.coversDevice && facts.componentGrantsSatisfied,
            // Free has no tunnel to authorize, whatever the
            // profile grants; Full needs the grant on both the
            // main app and the tunnel extension.
            systemVPN: facts.variant.includesTunnel
                && facts.mainGrantsPacketTunnel && facts.tunnelGrantsPacketTunnel,
            shareExtension: facts.mainGrantsSharedGroup && facts.shareGrantsSharedGroup,
            appGroups: facts.mainGrantsSharedGroup,
            deviceAuthorized: facts.coversDevice)
    }

    /// Snapshot of an app as found somewhere: actually
    /// installed on the device, or inside a cached package.
    /// Version/build are optional because a device lookup
    /// can omit them; unknown is never treated as matching.
    public struct AppSnapshot: Sendable, Equatable {
        public let bundleID: String
        public let version: String?
        public let build: String?
        public init(bundleID: String, version: String?, build: String?) {
            self.bundleID = bundleID
            self.version = version
            self.build = build
        }
    }

    /// Why a renewal must pause instead of reinstalling.
    /// Renewal re-signs the recorded package; it must never
    /// resurrect an uninstalled app or overwrite a version
    /// installed outside LilaShift with the older cache.
    public enum RenewalGuard: Sendable, Equatable {
        case proceed
        case notInstalled
        case installedVersionMismatch
        case installedUnverifiable
        case cacheMissing
        case cacheMismatch
    }

    /// Decides whether renewing the recorded package is
    /// safe: the cache must be the recorded package, and
    /// the device must still have exactly that version
    /// installed. A lookup failure is the caller's error
    /// path, never a suspension reason: channel-down must
    /// not be mistaken for uninstalled.
    public static func renewalGuard(
        record: AppSnapshot, installed: AppSnapshot?, cache: AppSnapshot?
    ) -> RenewalGuard {
        guard let cache else { return .cacheMissing }
        guard cache.bundleID == record.bundleID,
              cache.version == record.version,
              cache.build == record.build else { return .cacheMismatch }
        guard let installed, installed.bundleID == record.bundleID else {
            return .notInstalled
        }
        guard let version = installed.version, let build = installed.build else {
            return .installedUnverifiable
        }
        guard version == record.version, build == record.build else {
            return .installedVersionMismatch
        }
        return .proceed
    }

    public static func checkIdentityNotExpired(validUntil: Date, now: Date = Date()) throws {
        guard validUntil > now else { throw SigningFailure.expired }
    }

    public static func checkRenewal(current: Date, proposed: Date, now: Date) throws {
        guard proposed > now else { throw SigningFailure.expired }
        guard proposed > current else { throw SigningFailure.noExtension }
    }

    /// What one signing job is doing, decided from the
    /// recorded package versus the package being signed.
    /// Only renewals must extend validity: a first install
    /// or an ordinary upgrade to a different version must
    /// not fail merely because the new profiles end at the
    /// same time as the old record.
    public enum InstallKind: Sendable, Equatable {
        case firstInstall
        case upgrade
        case renewal
        case selfRenewal

        public var requiresExtension: Bool {
            self == .renewal || self == .selfRenewal
        }
    }

    public static func installKind(isSelf: Bool, record: AppSnapshot?,
                                   package: AppSnapshot) -> InstallKind {
        if isSelf { return .selfRenewal }
        guard let record, record.bundleID == package.bundleID else {
            return .firstInstall
        }
        if record.version == package.version, record.build == package.build {
            return .renewal
        }
        return .upgrade
    }

    /// Validity gate per install kind. The proposed expiry
    /// must always be in the future; extension beyond the
    /// current expiry is required only for renewals.
    public static func checkValidity(kind: InstallKind, current: Date?,
                                     proposed: Date, now: Date) throws {
        guard proposed > now else { throw SigningFailure.expired }
        if kind.requiresExtension, let current, proposed <= current {
            throw SigningFailure.noExtension
        }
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
        // LilaShift itself must be exactly one of the two
        // package shapes; anything else (share missing,
        // tunnel without share, unknown extra) fails closed.
        if main.id == SigningPolicy.aurora,
           SigningPolicy.variant(componentIDs: ids) == nil {
            throw SigningFailure.invalidPackage
        }
        return result
    }

    /// Read only the IDs already validated by the signer's own inventory.
    /// In particular, do not silently skip unreadable, foreign or duplicate
    /// extensions, and never truncate the list for a user-facing preflight.
    public static func componentIdentifiers(in app: URL) throws -> [String] {
        let all = try inventory(app)
        guard let main = all.first else { throw SigningFailure.invalidPackage }
        return [main.id] + all.dropFirst().map(\.id).sorted()
    }

    /// The variant of the package at `app`, read from its
    /// embedded components. Other apps return nil.
    public static func variant(in app: URL) throws -> SigningPolicy.BuildVariant? {
        guard let ids = try installedComponentIDs(in: app) else { return nil }
        return SigningPolicy.variant(componentIDs: ids)
    }

    /// Preserve the exact shape when inspecting existing installations.
    /// A legacy app is not missing a widget that was never shipped in it.
    public static func installedComponentIDs(in app: URL) throws -> Set<String>? {
        let components = try inventory(app)
        guard components.first?.id == SigningPolicy.aurora else { return nil }
        let ids = Set(components.map(\.id))
        guard SigningPolicy.variant(componentIDs: ids) != nil else { return nil }
        return ids
    }

    public static func embeddedProfiles(in app: URL) throws -> [SigningProfile] {
        let components = try inventory(app)
        guard let main = components.first else { throw SigningFailure.invalidPackage }
        return try components.map { item in
            let profile = try SigningProfile(data: Data(contentsOf: item.root.appendingPathComponent("embedded.mobileprovision")))
            guard SigningPolicy.embeddedProfileCovers(
                profileIdentifier: profile.identifier, componentID: item.id, mainID: main.id)
            else { throw SigningFailure.profileMismatch }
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
    /// is touched. A third-party extension with no usable
    /// profile of its own is signed under the main
    /// component's profile (single-profile mode, rights
    /// derived for its own identifier) instead of failing
    /// the package; only LilaShift's own components keep
    /// the fail-by-name behaviour (`SigningRenameError`),
    /// because their capability gates must stay exact.
    public static func signWithOutcome(
        copy app: URL, identity: SigningIdentity, profiles: [SigningProfile],
        renewalExpiry: Date? = nil, now: Date = Date(),
        renameTo: String? = nil,
        enhancements: SigningEnhancements = .none) throws -> Outcome {
        let components = try signingStageTagged(.materialSelection, nil) { try inventory(app) }
        // Enhancements are for other apps. LilaShift's own
        // package shape (self-renewal included) never takes
        // sign-time edits, and an invalid enhancement fails
        // before any profile work or plist rewrite.
        if !enhancements.isEmpty {
            guard components.first?.id != SigningPolicy.aurora else {
                throw SigningStageError(
                    stage: .materialSelection, componentID: components.first?.id,
                    underlying: SigningEnhancementError.notApplicableToSelf)
            }
            try signingStageTagged(.materialSelection, components.first?.id) {
                try enhancements.validate()
            }
        }
        guard identity.validUntil > now, let main = components.first else {
            throw SigningStageError(
                stage: .materialSelection, componentID: components.first?.id,
                underlying: SigningFailure.expired)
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
                throw SigningStageError(
                    stage: .renamePlan, componentID: main.id,
                    underlying: SigningProfileError(
                        componentID: main.id,
                        diagnosis: SigningPolicy.diagnoseProfile(
                            componentID: main.id, profiles: facts(), now: now)))
            }
            plan = rename
        }
        let effectiveIDs = components.map { plan?.componentIDs[$0.id] ?? $0.id }
        var selected: [SigningProfile] = []
        var derived: [Bool] = []
        var missing: [SigningRenameError.Component] = []
        for (index, item) in components.enumerated() {
            let effectiveID = effectiveIDs[index]
            if let profile = usableProfile(for: effectiveID) {
                selected.append(profile)
                derived.append(false)
            } else if index > 0, let anchor = selected.first,
                      !SigningPolicy.requiredIDs.contains(effectiveID),
                      !profiles.contains(where: {
                          SigningPolicy.matches(pattern: $0.identifier, id: effectiveID)
                      }) {
                // Single-profile mode, the shape zsign and
                // the tools built on it sign with: the one
                // profile that signs the main component signs
                // the whole package. An explicit profile is
                // issued for the main identifier only, so an
                // extension normally has no profile whose
                // identifier even covers it; requiring one
                // made every package with extensions
                // unsignable from a single profile. The
                // extension is signed with the anchor profile
                // and rights derived from it for the
                // extension's own identifier (marked in
                // `derived`). This only fires when no profile
                // covers the extension at all: an extension
                // with a covering profile that is expired or
                // lacks the certificate keeps the failure
                // below — broken material for that component,
                // not a missing profile. Material that does
                // carry per-component profiles keeps the exact
                // multi-profile path. LilaShift's own
                // components never take it: their capability
                // gates stay exact.
                selected.append(anchor)
                derived.append(true)
            } else if plan != nil, index > 0 {
                missing.append(SigningRenameError.Component(
                    originalID: item.id, renamedID: effectiveID))
            } else {
                throw SigningStageError(
                    stage: .materialSelection, componentID: effectiveID,
                    underlying: SigningProfileError(
                        componentID: effectiveID,
                        diagnosis: SigningPolicy.diagnoseProfile(
                            componentID: effectiveID, profiles: facts(), now: now)))
            }
        }
        if let plan, !missing.isEmpty {
            throw SigningStageError(
                stage: .renamePlan, componentID: plan.renamedMainID,
                underlying: SigningRenameError(
                    originalMainID: plan.originalMainID,
                    renamedMainID: plan.renamedMainID,
                    missingComponents: missing))
        }
        guard Set(selected.map(\.team)).count == 1, let minDate = selected.map(\.expiration).min() else {
            throw SigningStageError(
                stage: .materialSelection, componentID: effectiveIDs.first,
                underlying: SigningProfileError(
                    componentID: effectiveIDs.first ?? "",
                    diagnosis: .teamMismatch(teams: Array(Set(selected.map(\.team))).sorted())))
        }
        let expiry = min(identity.validUntil, minDate)
        try signingStageTagged(.materialSelection, main.id) {
            try SigningPolicy.checkValidity(
                kind: renewalExpiry == nil ? .firstInstall : .renewal,
                current: renewalExpiry, proposed: expiry, now: now)
        }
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
                else {
                    throw SigningStageError(
                        stage: .renamePlan, componentID: plan.renamedMainID,
                        underlying: SigningFailure.invalidPackage)
                }
                let rewritten = SigningPolicy.rewrittenInfoPlist(info, plan: plan)
                try PropertyListSerialization.data(
                    fromPropertyList: rewritten, format: .binary, options: 0)
                    .write(to: plistURL, options: .atomic)
            }
            let renamed = try signingStageTagged(.renamePlan, plan.renamedMainID) {
                try inventory(app)
            }
            guard renamed.first?.id == plan.renamedMainID,
                  Set(renamed.map(\.id)) == Set(effectiveIDs) else {
                throw SigningStageError(
                    stage: .renamePlan, componentID: plan.renamedMainID,
                    underlying: SigningFailure.readbackFailed)
            }
        }
        if !enhancements.isEmpty {
            // Memory grant is checked against the profile
            // that will actually sign the main component,
            // before the bundle is touched: no grant, no
            // signing, and the caller reports exactly that.
            if enhancements.increasedMemory,
               selected.first?.grantsIncreasedMemory != true {
                throw SigningStageError(
                    stage: .entitlementGeneration, componentID: effectiveIDs.first,
                    underlying: SigningEnhancementError.memoryLimitNotGranted)
            }
            // 120 Hz / display name / icon / plist edits land
            // on the main bundle after any rename rewrite, so
            // the signature covers the enhanced package.
            try signingStageTagged(.entitlementGeneration, effectiveIDs.first) {
                try enhancements.apply(toAppAt: app)
            }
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
        // Entitlements follow the package shape being signed:
        // a Free copy renews without any Network Extension
        // grant, a Full copy still requires it (wildcard
        // profiles sign without it and report no VPN).
        let variant = components.first?.id == SigningPolicy.aurora
            ? (SigningPolicy.variant(componentIDs: Set(components.map(\.id))) ?? .full)
            : .full
        var paths: [String] = [], entitlements: [String] = []
        for (i, profile) in selected.enumerated() {
            let file = working.appendingPathComponent("\(i).mobileprovision")
            let rights = working.appendingPathComponent("\(i).plist")
            try profile.data.write(to: file)
            // Entitlements are generated for the effective
            // identifier, so a renamed package gets the
            // profile-bound application-identifier and the
            // App Groups that profile grants. Components
            // under single-profile derivation get their
            // rights derived from the anchor profile.
            try signingStageTagged(.entitlementGeneration, effectiveIDs[i]) {
                try profile.rights(bundleID: effectiveIDs[i], variant: variant,
                                   enhancements: i == 0 ? enhancements : .none,
                                   singleProfileDerivation: derived[i])
            }
                .write(to: rights)
            paths.append(file.path)
            entitlements.append(rights.path)
        }
        // The bridge expands each asset's match key to the
        // component it signs (the effective identifier), so
        // the vendored matcher's exact comparison hits for
        // wildcard and single-profile assets too; without
        // the expansion a wildcard asset's application
        // identifier ("TEAM.*") never equals any component
        // and its extensions are stamped with the main
        // asset's rights and no profile.
        // The readback below pairs components with selected
        // profiles and generated rights strictly by index.
        // That pairing is sound only because the selection
        // loop above appends exactly one entry per component
        // (or throws); assert the invariant here instead of
        // letting a future selection change silently pair a
        // component with another component's profile.
        guard selected.count == components.count,
              derived.count == components.count,
              effectiveIDs.count == components.count,
              paths.count == components.count,
              entitlements.count == components.count else {
            throw SigningStageError(
                stage: .indexReadback, componentID: nil,
                underlying: SigningFailure.readbackFailed)
        }
        guard LSSignBundle(app.path, key.path, identity.password, paths, entitlements, effectiveIDs) else {
            throw SigningStageError(
                stage: .bridgeSigning, componentID: nil,
                underlying: SigningFailure.signingFailed)
        }
        for (index, item) in components.enumerated() {
            try signingStageTagged(.indexReadback, item.id) {
                let profile = try Data(contentsOf: item.root.appendingPathComponent("embedded.mobileprovision"))
                guard profile == selected[index].data,
                      fm.fileExists(atPath: item.root.appendingPathComponent("_CodeSignature/CodeResources").path) else {
                    throw SigningFailure.readbackFailed
                }
            }
        }
        let result = try signingStageTagged(.receiptReadback, effectiveIDs.first) {
            try receipt(in: app, identity: identity)
        }
        guard result.expiry == expiry,
              Set(result.identifiers.keys) == Set(effectiveIDs) else {
            throw SigningStageError(
                stage: .receiptReadback, componentID: effectiveIDs.first,
                underlying: SigningFailure.readbackFailed)
        }
        return Outcome(receipt: result, rename: plan)
    }
}
