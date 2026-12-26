// SPDX-License-Identifier: GPL-3.0-only
import Foundation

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

public enum IdentityImportError: String, Error, Sendable {
    case password, key, start, parse
}

public struct ComponentAuthorizationError: Error, Sendable {
    public let component: String
    public let key: String
}

public enum SigningPolicy {
    public static let aurora = "com.fafa.lilashift.aurora"
    public static let shareID = aurora + ".ShareExtension"
    public static let tunnelID = aurora + ".PacketTunnel"
    public static let sharedGroup = "group." + aurora

    /// One source tree, two packages. Free embeds no Packet
    /// Tunnel extension and never requests the Network
    /// Extension entitlement, so a free personal team can sign
    /// and renew it. Full embeds the tunnel and keeps every
    /// capability check. The variant is read from the package
    /// itself (its component set), never assumed, so the same
    /// binary renews correctly in either shape and a Free
    /// install is never blocked by a missing tunnel grant.
    public enum BuildVariant: String, Codable, Sendable, Equatable, CaseIterable {
        case free, full

        public var includesTunnel: Bool { self == .full }
        public var componentIDs: Set<String> { SigningPolicy.componentIDs(variant: self) }
    }

    public static func componentIDs(variant: BuildVariant) -> Set<String> {
        variant == .full ? [aurora, shareID, tunnelID] : [aurora, shareID]
    }

    /// The variant a component set describes, or nil when the
    /// set is neither shape (missing share extension, tunnel
    /// without share, unknown extra component). Callers must
    /// fail closed on nil instead of guessing.
    public static func variant(componentIDs ids: Set<String>) -> BuildVariant? {
        BuildVariant.allCases.first { $0.componentIDs == ids }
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

    /// Explicit clone intent from the multi-open (app clone)
    /// flow: the user confirmed a clone plan whose target is
    /// `targetBundleID`. This marker is the ONLY way a rename
    /// may proceed when a saved profile already covers the
    /// original identifier — the full-wildcard (`*`) case,
    /// where the profile covers every identifier and a plain
    /// confirmed rename would otherwise be silently dropped
    /// and the clone installed under the original identifier.
    /// Without this marker the historical rename guard stands
    /// exactly as before; the marker never widens
    /// entitlements (see `effectiveBundleID`).
    public struct CloneIntent: Sendable, Equatable {
        /// The clone plan's target bundle identifier.
        public let targetBundleID: String
        /// The user explicitly confirmed the clone plan.
        public let userConfirmed: Bool
        public init(targetBundleID: String, userConfirmed: Bool) {
            self.targetBundleID = targetBundleID
            self.userConfirmed = userConfirmed
        }
    }

    /// Decide the effective identifier a manual import is
    /// signed under.
    ///
    /// - No clone intent: the historical rule, unchanged — a
    ///   confirmed rename applies only when no usable saved
    ///   profile covers the original identifier (a usable
    ///   profile matches the identifier, contains the
    ///   certificate and is unexpired).
    /// - Confirmed clone intent: the rename to the intent's
    ///   target also applies when a profile (typically a
    ///   full wildcard) covers the original identifier, but
    ///   only when the target is a valid identifier that a
    ///   usable saved profile itself authorizes. An
    ///   unconfirmed intent, a target that disagrees with
    ///   `renameTarget`, or a target no usable profile covers
    ///   changes nothing.
    ///
    /// Entitlements are deliberately untouched by this
    /// decision: whatever identifier wins, each component
    /// still receives only requested ∩ granted capabilities,
    /// so a clone installed under a wildcard profile does NOT
    /// gain advanced capabilities the profile never listed.
    public static func effectiveBundleID(originalID: String,
                                         renameTarget: String?,
                                         cloneIntent: CloneIntent?,
                                         profiles: [ProfileMatchFacts],
                                         now: Date) -> (id: String, renamed: Bool) {
        func usable(_ id: String) -> Bool {
            profiles.contains {
                matches(pattern: $0.identifier, id: id)
                    && $0.containsCertificate && $0.expiration > now
            }
        }
        guard let target = renameTarget, target != originalID else {
            return (originalID, false)
        }
        // A present clone intent is authoritative for this
        // decision: when it fails validation there is no
        // fall-through to the ordinary rename rule, or the
        // marker would not be a gate at all.
        if let intent = cloneIntent {
            guard intent.userConfirmed, intent.targetBundleID == target,
                  validID(target), usable(target) else { return (originalID, false) }
            return (target, true)
        }
        if !usable(originalID) { return (target, true) }
        return (originalID, false)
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
            guard validID(renamed), !requiredIDs.contains(renamed) else { return nil }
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
    public static func isValidDeviceUDID(_ value: String) -> Bool {
        value.range(of: #"^([a-fA-F0-9]{40}|[a-fA-F0-9]{8}-[a-fA-F0-9]{16})$"#,
                    options: .regularExpression) != nil
    }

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
        guard let deviceUDID, isValidDeviceUDID(deviceUDID) else {
            return .deviceUnknown
        }
        guard scoped.allSatisfy({ coversDevice($0, deviceUDID: deviceUDID) }) else {
            return .deviceMismatch
        }
        return .ok
    }

    static func entitlements(allowed: [String: Any], team: String, id: String,
                             allowMissingTunnel: Bool = false,
                             variant: BuildVariant = .full,
                             enhancements: SigningEnhancements = .none,
                             requested: [String: Any] = [:], prefix: String? = nil) throws -> [String: Any] {
        let prefix = prefix ?? team
        let app = prefix + "." + id
        let appKey = "application-identifier"
        let teamKey = "com.apple.developer.team-identifier"
        guard validID(id), !prefix.isEmpty, !team.isEmpty,
              let pattern = allowed[appKey] as? String, pattern.hasPrefix(prefix + "."),
              matches(pattern: String(pattern.dropFirst(prefix.count + 1)), id: id),
              allowed[teamKey] as? String == team else { throw SigningFailure.profileMismatch }

        let keychain = "keychain-access-groups"
        let group = "com.apple.security.application-groups"
        let network = "com.apple.developer.networking.networkextension"
        var rights: [String: Any] = [appKey: app, teamKey: team]
        var needs = requested
        needs.removeValue(forKey: appKey)
        needs.removeValue(forKey: teamKey)
        func denied(_ key: String) -> ComponentAuthorizationError {
            ComponentAuthorizationError(component: id, key: key)
        }
        if requiredIDs.contains(id) {
            guard variant.includesTunnel || id != tunnelID else { throw denied(network) }
            let groups = allowed[group] as? [String] ?? []
            guard groups.contains(sharedGroup) || variant == .free else { throw denied(group) }
            var selected = groups.contains(sharedGroup) ? [sharedGroup] : []
            let optional = "systemgroup.com.apple.mobilegestaltcache"
            if id == aurora, (requested[group] as? [String])?.contains(optional) == true,
               groups.contains(optional) { selected.append(optional) }
            needs[group] = selected.isEmpty ? nil : selected
            needs.removeValue(forKey: network)
            if variant.includesTunnel && id != shareID && !allowMissingTunnel {
                needs[network] = ["packet-tunnel-provider"]
            }
        } else if let requestedGroups = needs[group] {
            guard let groups = requestedGroups as? [String],
                  groups.allSatisfy({ $0.hasPrefix("group.") && $0 != sharedGroup }) else {
                throw denied(group)
            }
        }
        // Default keychain identity follows the new application identifier.
        // Shared access groups are never guessed or copied from a wildcard.
        if let input = needs[keychain] {
            guard let values = input as? [String] else { throw denied(keychain) }
            let oldApp = requested[appKey] as? String
            let mapped = values.map { $0 == oldApp ? app : $0 }
            if !requiredIDs.contains(id), mapped.contains(where: { value in
                requiredIDs.contains { value.hasSuffix("." + $0) }
            }) { throw denied(keychain) }
            needs[keychain] = mapped
        } else if EntitlementMatch.permits(app, grant: allowed[keychain], key: keychain) {
            needs[keychain] = [app]
        }
        for key in needs.keys.sorted() {
            guard let value = needs[key] else { continue }
            if key == "get-task-allow", EntitlementMatch.isFalse(value) { continue }
            if key == "aps-environment", let source = value as? String,
               let environment = allowed[key] as? String,
               ["development", "production"].contains(source),
               ["development", "production"].contains(environment) {
                rights[key] = environment
                continue
            }
            guard EntitlementMatch.permits(value, grant: allowed[key], key: key) else {
                throw denied(key)
            }
            if let strings = value as? [String] {
                var seen = Set<String>()
                rights[key] = strings.filter { seen.insert($0).inserted }
            } else {
                rights[key] = value
            }
        }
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
    /// Alert times are independent from the 48-hour background attempt window.
    public struct ReminderStage: Sendable, Equatable {
        public enum Kind: String, Sendable, Equatable {
            case first, threeDays, urgent, sixHours
        }
        public let kind: Kind
        public let leadDays: Int
        public let date: Date
    }

    public static func reminderSchedule(expiry: Date, now: Date,
                                        firstLeadDays: Int = 7) -> [ReminderStage] {
        guard expiry > now.addingTimeInterval(1) else { return [] }
        // The first reminder may be moved earlier, never
        // later than the 3-day policy point.
        let first = min(7, max(3, firstLeadDays))
        var stages: [(ReminderStage.Kind, Int)] = [(.first, first * 24)]
        if first > 3 { stages.append((.threeDays, 72)) }
        stages += [(.urgent, 24), (.sixHours, 6)]
        var result: [ReminderStage] = []
        for (kind, hours) in stages {
            let date = expiry.addingTimeInterval(-TimeInterval(hours) * 3600)
            if date > now {
                result.append(ReminderStage(kind: kind, leadDays: hours / 24, date: date))
            }
        }
        if result.isEmpty {
            // Inside the last day: one urgent reminder now,
            // never after expiry.
            result.append(ReminderStage(kind: .sixHours, leadDays: 0,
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
                                    firstLeadDays: Int = 7) -> ReminderPlan {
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
