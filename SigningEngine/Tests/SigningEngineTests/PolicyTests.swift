// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import SigningEngine

final class PolicyTests: XCTestCase {
    private let team = "TEAM123456"
    private let bundle = SigningPolicy.aurora
    private let group = "com.apple.security.application-groups"
    private let network = "com.apple.developer.networking.networkextension"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func allowed(_ id: String) -> [String: Any] {
        ["application-identifier": team + "." + id, "com.apple.developer.team-identifier": team,
         group: ["group." + bundle, "group.other"], network: ["packet-tunnel-provider", "dns-proxy"],
         "keychain-access-groups": [team + ".*"], "unused": true]
    }

    func testOnlyExactBundleIdentifiers() {
        XCTAssertTrue(SigningPolicy.validID("app.test-X.42"))
        for id in ["", "../foo", "a/b", "a..b", ".a", "xyz.", "a*", "x\0y", "x\\y"] {
            XCTAssertFalse(SigningPolicy.validID(id))
        }
        XCTAssertNoThrow(try SigningPolicy.entitlements(allowed: allowed("*"), team: team, id: bundle))
        XCTAssertTrue(SigningPolicy.matches(pattern: "com.fafa.*", id: bundle))
        XCTAssertFalse(SigningPolicy.matches(pattern: "com.other.*", id: bundle))
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: allowed("com.other.app"), team: team, id: bundle))
    }
    func testGroupAndTunnelAreRequiredForAurora() throws {
        for id in SigningPolicy.requiredIDs {
            var source = allowed(id)
            let rights = try SigningPolicy.entitlements(allowed: source, team: team, id: id)
            XCTAssertEqual(rights[group] as? [String], ["group." + bundle])
            XCTAssertEqual(rights["keychain-access-groups"] as? [String], [team + "." + id])
            XCTAssertNil(rights["unused"])
            XCTAssertEqual(rights[network] as? [String],
                           id.hasSuffix(".ShareExtension") ? nil : ["packet-tunnel-provider"])
            source[group] = ["group.other"]
            XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: source, team: team, id: id))
        }
        var values = allowed(bundle)
        values[network] = ["dns-proxy"]
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: values, team: team, id: bundle))
    }
    func testEveryRequestedAndGrantedEntitlementSurvivesNormalization() throws {
        var source = allowed("com.example.*")
        source["application-identifier"] = team + ".com.example.*"
        source["keychain-access-groups"] = [team + ".*", team + ".shared", team + ".*"]
        source["aps-environment"] = "development"
        source["com.apple.developer.associated-domains"] = ["applinks:example.com"]
        let rights = try SigningPolicy.entitlements(
            allowed: source, team: team, id: "com.example.app",
            requested: ["application-identifier": "OLD.com.example.app",
                        "keychain-access-groups": ["OLD.com.example.app", team + ".shared", team + ".shared"],
                        "aps-environment": "production",
                        "com.apple.developer.associated-domains": ["applinks:example.com"]])
        XCTAssertEqual(rights["application-identifier"] as? String, team + ".com.example.app")
        XCTAssertEqual(rights["keychain-access-groups"] as? [String],
                       [team + ".com.example.app", team + ".shared"])
        XCTAssertEqual(rights["aps-environment"] as? String, "development")
        XCTAssertEqual(rights["com.apple.developer.associated-domains"] as? [String],
                       ["applinks:example.com"])
    }

    func testNoUnrequestedRightsOnOtherApps() throws {
        // Other apps keep only the App Groups the profile
        // actually grants (so a renamed app and its
        // extensions still share a container); system
        // groups and unrequested rights never leak across.
        var source = allowed("example.app")
        source[group] = ["group.example.app", "group.example.app",
                         "systemgroup.com.apple.mobilegestaltcache"]
        let rights = try SigningPolicy.entitlements(allowed: source, team: team, id: "example.app",
            requested: [group: ["group.example.app", "group.example.app"]])
        XCTAssertEqual(rights[group] as? [String], ["group.example.app"])
        XCTAssertNil(rights[network])
        XCTAssertNil(rights["unused"])
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: source, team: team, id: "example.app",
            requested: [group: ["systemgroup.com.apple.mobilegestaltcache"]]))
        source[group] = ["systemgroup.com.apple.mobilegestaltcache"]
        let stripped = try SigningPolicy.entitlements(allowed: source, team: team, id: "example.app")
        XCTAssertNil(stripped[group])
    }
    func testLegacyPrefixAndComponentIsolation() throws {
        var grants = allowed("*")
        grants["application-identifier"] = "LEGACY.*"
        grants["keychain-access-groups"] = ["LEGACY.*"]
        grants["com.example.future"] = ["enabled": true, "unused": true]
        let rights = try SigningPolicy.entitlements(allowed: grants, team: team, id: "example.app",
            requested: [network: ["dns-proxy"], "com.example.future": ["enabled": true]], prefix: "LEGACY")
        XCTAssertEqual(rights[network] as? [String], ["dns-proxy"])
        XCTAssertEqual(rights["com.example.future"] as? [String: Bool], ["enabled": true])
        XCTAssertEqual(rights["keychain-access-groups"] as? [String], ["LEGACY.example.app"])
        XCTAssertEqual(rights["com.apple.developer.team-identifier"] as? String, team)
        let ext = try SigningPolicy.entitlements(allowed: grants, team: team, id: "example.app.ext", prefix: "LEGACY")
        XCTAssertNil(ext[network])
        XCTAssertNil(ext[group])
        XCTAssertNil(ext["com.example.future"])
    }

    func testUnauthorizedRequestNamesComponentAndGrant() {
        let requests: [[String: Any]] = [[network: ["other"]], ["get-task-allow": true],
            [group: [SigningPolicy.sharedGroup]], ["keychain-access-groups": ["BAD.shared"]],
            ["unused": 1], ["com.apple.private.unknown": true]]
        for request in requests {
            XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: allowed("*"), team: team,
                id: "example.app.ext", requested: request)) {
                XCTAssertEqual(($0 as? ComponentAuthorizationError)?.component, "example.app.ext")
                XCTAssertEqual(($0 as? ComponentAuthorizationError)?.key, request.keys.first)
            }
        }
    }

    func testMalformedSliceRejected() {
        let cases: [[UInt8]] = [[], [0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 1], [0xcf, 0xfa, 0xed, 0xfe]]
        for bytes in cases {
            XCTAssertThrowsError(try ComponentEntitlements.decode(Data(bytes)))
        }
    }

    func testRestrictedKeysAndWrongTeamAreNotWildcardGrants() {
        var grants = allowed("*")
        grants["com.apple.developer.team-identifier"] = "OTHER"
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: grants, team: team, id: "example.app"))
        grants = allowed("*")
        grants["com.apple.developer.icloud-container-identifiers"] = ["iCloud.example.*"]
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: grants, team: team, id: "example.app",
            requested: ["com.apple.developer.icloud-container-identifiers": ["iCloud.other.app"]]))
        XCTAssertThrowsError(try SigningPolicy.entitlements(allowed: grants, team: team, id: "example.app",
            requested: ["keychain-access-groups": [team + "." + SigningPolicy.aurora]]))
    }

    func testReinstallingSameProfileIsNotRenewal() {
        let expiry = now.addingTimeInterval(60)
        XCTAssertThrowsError(try SigningPolicy.checkRenewal(current: expiry, proposed: expiry, now: now))
        XCTAssertThrowsError(try SigningPolicy.checkRenewal(current: expiry, proposed: now, now: now))
        XCTAssertNoThrow(try SigningPolicy.checkRenewal(current: expiry, proposed: expiry.addingTimeInterval(60), now: now))
    }
    func testReminderNeverStartsAfterExpiration() {
        XCTAssertNil(SigningPolicy.futureReminder(expiry: now, now: now))
        XCTAssertEqual(SigningPolicy.futureReminder(expiry: now.addingTimeInterval(2), now: now), now.addingTimeInterval(1))
        XCTAssertEqual(SigningPolicy.futureReminder(expiry: now.addingTimeInterval(5 * 86400), now: now), now.addingTimeInterval(2 * 86400))
        XCTAssertEqual(SigningPolicy.futureReminder(
            expiry: now.addingTimeInterval(5 * 86400), now: now, leadDays: 1),
            now.addingTimeInterval(4 * 86400))
        // Lead is clamped: 0 behaves as 1, 99 as 6 (never past).
        XCTAssertEqual(SigningPolicy.futureReminder(
            expiry: now.addingTimeInterval(5 * 86400), now: now, leadDays: 0),
            now.addingTimeInterval(4 * 86400))
        XCTAssertEqual(SigningPolicy.futureReminder(
            expiry: now.addingTimeInterval(5 * 86400), now: now, leadDays: 99),
            now.addingTimeInterval(1))
    }
    func testExpiredCertificateIsRefusedAtSaveTime() {
        XCTAssertThrowsError(try SigningPolicy.checkIdentityNotExpired(
            validUntil: now.addingTimeInterval(-1), now: now)) {
            XCTAssertEqual($0 as? SigningFailure, .expired)
        }
        XCTAssertThrowsError(try SigningPolicy.checkIdentityNotExpired(validUntil: now, now: now))
        XCTAssertNoThrow(try SigningPolicy.checkIdentityNotExpired(
            validUntil: now.addingTimeInterval(60), now: now))
    }
    func testProbeIDForWildcardProfiles() {
        XCTAssertEqual(SigningPolicy.probeID(pattern: "*"), "probe")
        XCTAssertEqual(SigningPolicy.probeID(pattern: "com.example.*"), "com.example.probe")
        XCTAssertEqual(SigningPolicy.probeID(pattern: bundle), bundle)
        XCTAssertTrue(SigningPolicy.validID(SigningPolicy.probeID(pattern: "com.example.*")))
    }
    func testSingleProvisionedDeviceOnlyWhenUnambiguous() {
        XCTAssertEqual(SigningPolicy.singleProvisionedDevice(
            [["00008150-000C0C5A14D2401C"], ["00008150-000c0c5a14d2401c"]]),
            "00008150-000C0C5A14D2401C")
        XCTAssertNil(SigningPolicy.singleProvisionedDevice([["a"], ["b"]]))
        XCTAssertNil(SigningPolicy.singleProvisionedDevice([[], []]))
        XCTAssertNil(SigningPolicy.singleProvisionedDevice([]))
    }
    func testProfileImportGateTeamAndDevice() {
        let udid = "01234567-89ABCDEF01234567"
        let mine = SigningPolicy.ProfileScope(
            team: team, devices: ["0123456789abcdef01234567"], provisionsAllDevices: false)
        let otherDevice = SigningPolicy.ProfileScope(
            team: team, devices: ["ffffffff-ffffffffffffffff"], provisionsAllDevices: false)
        let otherTeam = SigningPolicy.ProfileScope(
            team: "OTHERTEAM1", devices: [udid], provisionsAllDevices: false)
        let allDevices = SigningPolicy.ProfileScope(
            team: team, devices: [], provisionsAllDevices: true)
        XCTAssertEqual(SigningPolicy.checkProfiles([], deviceUDID: nil), .ok)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine, mine], deviceUDID: udid), .ok)
        // Dashed/bare and case differences still match.
        XCTAssertTrue(SigningPolicy.coversDevice(mine, deviceUDID: udid))
        XCTAssertEqual(SigningPolicy.checkProfiles([mine, otherTeam], deviceUDID: udid),
                       .teamMismatch)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine, otherDevice], deviceUDID: udid),
                       .deviceMismatch)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine], deviceUDID: nil), .deviceUnknown)
        XCTAssertEqual(SigningPolicy.checkProfiles([mine], deviceUDID: "not-a-udid"),
                       .deviceUnknown)
        // All-device profiles need no UDID.
        XCTAssertEqual(SigningPolicy.checkProfiles([allDevices], deviceUDID: nil), .ok)
        XCTAssertEqual(SigningPolicy.checkProfiles([allDevices, mine], deviceUDID: udid), .ok)
    }
    /// P1-01: renewal only proceeds when the cache is the
    /// recorded package and exactly that version is still
    /// installed. Uninstalled and externally upgraded apps
    /// pause instead of being reinstalled or overwritten.
    /// P1-03: first install and ordinary upgrade do not
    /// require extended validity; same-version renewal and
    /// self-renewal do. An already-expired proposal fails
    /// for every kind.
    func testInstallKindClassificationAndValidity() {
        let record = SigningPolicy.AppSnapshot(
            bundleID: "com.example.a", version: "1.0", build: "10")
        let same = record
        let newer = SigningPolicy.AppSnapshot(
            bundleID: "com.example.a", version: "2.0", build: "20")
        let other = SigningPolicy.AppSnapshot(
            bundleID: "com.example.b", version: "1.0", build: "10")
        XCTAssertEqual(SigningPolicy.installKind(
            isSelf: true, record: record, package: same), .selfRenewal)
        XCTAssertEqual(SigningPolicy.installKind(
            isSelf: false, record: nil, package: same), .firstInstall)
        XCTAssertEqual(SigningPolicy.installKind(
            isSelf: false, record: record, package: other), .firstInstall)
        XCTAssertEqual(SigningPolicy.installKind(
            isSelf: false, record: record, package: same), .renewal)
        XCTAssertEqual(SigningPolicy.installKind(
            isSelf: false, record: record, package: newer), .upgrade)

        let current = now.addingTimeInterval(3 * 86400)
        // Upgrade keeping the same expiry, or even ending
        // sooner but still in the future, is allowed.
        XCTAssertNoThrow(try SigningPolicy.checkValidity(
            kind: .upgrade, current: current, proposed: current, now: now))
        XCTAssertNoThrow(try SigningPolicy.checkValidity(
            kind: .upgrade, current: current,
            proposed: now.addingTimeInterval(86400), now: now))
        XCTAssertNoThrow(try SigningPolicy.checkValidity(
            kind: .firstInstall, current: nil, proposed: current, now: now))
        // Renewals must extend.
        XCTAssertThrowsError(try SigningPolicy.checkValidity(
            kind: .renewal, current: current, proposed: current, now: now)) {
            XCTAssertEqual($0 as? SigningFailure, .noExtension)
        }
        XCTAssertThrowsError(try SigningPolicy.checkValidity(
            kind: .selfRenewal, current: current,
            proposed: now.addingTimeInterval(86400), now: now))
        XCTAssertNoThrow(try SigningPolicy.checkValidity(
            kind: .renewal, current: current,
            proposed: current.addingTimeInterval(60), now: now))
        // Expired proposals fail for every kind.
        for kind: SigningPolicy.InstallKind in
            [.firstInstall, .upgrade, .renewal, .selfRenewal] {
            XCTAssertThrowsError(try SigningPolicy.checkValidity(
                kind: kind, current: current, proposed: now, now: now)) {
                XCTAssertEqual($0 as? SigningFailure, .expired)
            }
        }
    }

    func testRenewalGuardInstalledState() {
        let record = SigningPolicy.AppSnapshot(
            bundleID: "com.example.a", version: "1.0", build: "10")
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: record, cache: record), .proceed)
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: nil, cache: record), .notInstalled)
        let upgraded = SigningPolicy.AppSnapshot(
            bundleID: "com.example.a", version: "2.0", build: "20")
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: upgraded, cache: record),
            .installedVersionMismatch)
        let sameVersionNewBuild = SigningPolicy.AppSnapshot(
            bundleID: "com.example.a", version: "1.0", build: "11")
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: sameVersionNewBuild, cache: record),
            .installedVersionMismatch)
        let unknown = SigningPolicy.AppSnapshot(
            bundleID: "com.example.a", version: nil, build: nil)
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: unknown, cache: record),
            .installedUnverifiable)
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: record, cache: nil), .cacheMissing)
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: record, cache: upgraded), .cacheMismatch)
        let otherCache = SigningPolicy.AppSnapshot(
            bundleID: "com.example.b", version: "1.0", build: "10")
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: record, cache: otherCache), .cacheMismatch)
        // Cache problems are reported even when the app is
        // also gone: the record itself is inconsistent.
        XCTAssertEqual(SigningPolicy.renewalGuard(
            record: record, installed: nil, cache: nil), .cacheMissing)
    }

    func testReceiptRequiresEveryExtensionAndExactBuild() {
        let expected = SignedReceipt(identifiers: ["app": "hash", "share": "new"], expiry: now, team: team, version: "5.7.0", build: "57000001")
        let stale = SignedReceipt(identifiers: ["app": "hash"], expiry: now, team: team, version: "5.7.0", build: "57000001")
        XCTAssertFalse(expected.validates(stale, previous: now.addingTimeInterval(-1)))
        XCTAssertFalse(expected.validates(expected, previous: now))
        XCTAssertTrue(expected.validates(expected, previous: now.addingTimeInterval(-1)))
    }
}

final class FreeFullVariantTests: XCTestCase {
    private let team = "TEAM123456"
    private let bundle = SigningPolicy.aurora
    private let group = "com.apple.security.application-groups"
    private let network = "com.apple.developer.networking.networkextension"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func allowed(_ id: String, groups: [String]? = nil,
                         tunnel: Bool = true) -> [String: Any] {
        var values: [String: Any] = [
            "application-identifier": team + "." + id,
            "com.apple.developer.team-identifier": team,
            group: groups ?? ["group." + bundle],
        ]
        if tunnel { values[network] = ["packet-tunnel-provider"] }
        return values
    }

    func testVariantComponentSets() {
        XCTAssertEqual(SigningPolicy.componentIDs(variant: .free),
                       [bundle, bundle + ".ShareExtension"])
        XCTAssertEqual(SigningPolicy.componentIDs(variant: .full),
                       [bundle, bundle + ".ShareExtension", bundle + ".PacketTunnel"])
        XCTAssertEqual(SigningPolicy.variant(
            componentIDs: SigningPolicy.componentIDs(variant: .free)), .free)
        XCTAssertEqual(SigningPolicy.variant(
            componentIDs: SigningPolicy.componentIDs(variant: .full)), .full)
        // Neither shape: fail closed, never guess.
        XCTAssertNil(SigningPolicy.variant(componentIDs: [bundle]))
        XCTAssertNil(SigningPolicy.variant(
            componentIDs: [bundle, bundle + ".PacketTunnel"]))
        XCTAssertNil(SigningPolicy.variant(
            componentIDs: [bundle, bundle + ".ShareExtension", "com.example.extra"]))
        XCTAssertFalse(SigningPolicy.BuildVariant.free.includesTunnel)
        XCTAssertTrue(SigningPolicy.BuildVariant.full.includesTunnel)
    }

    func testFreeEntitlementsNeverRequestTunnel() throws {
        // Even a paid profile granting packet-tunnel must not
        // put the Network Extension on a Free main app.
        let rights = try SigningPolicy.entitlements(
            allowed: allowed(bundle), team: team, id: bundle, variant: .free)
        XCTAssertNil(rights[network])
        XCTAssertEqual(rights[group] as? [String], ["group." + bundle])
        // Free team profile: no tunnel grant, group granted.
        let freeRights = try SigningPolicy.entitlements(
            allowed: allowed(bundle, tunnel: false), team: team, id: bundle,
            variant: .free)
        XCTAssertNil(freeRights[network])
        // No group grant either: signs without it (share inbox
        // degrades), instead of blocking renewal.
        let bare = try SigningPolicy.entitlements(
            allowed: allowed(bundle, groups: [], tunnel: false),
            team: team, id: bundle, variant: .free)
        XCTAssertNil(bare[group])
        // A tunnel component under Free rules is a contradiction.
        XCTAssertThrowsError(try SigningPolicy.entitlements(
            allowed: allowed(bundle + ".PacketTunnel"), team: team,
            id: bundle + ".PacketTunnel", variant: .free))
    }

    func testFullEntitlementsStayStrict() throws {
        XCTAssertThrowsError(try SigningPolicy.entitlements(
            allowed: allowed(bundle, tunnel: false), team: team, id: bundle,
            variant: .full))
        XCTAssertThrowsError(try SigningPolicy.entitlements(
            allowed: allowed(bundle, groups: []), team: team, id: bundle,
            variant: .full))
        // Import-time allowance does not fabricate the grant.
        let imported = try SigningPolicy.entitlements(
            allowed: allowed(bundle, tunnel: false), team: team, id: bundle,
            allowMissingTunnel: true, variant: .full)
        XCTAssertNil(imported[network])
    }

    func testWildcardGrantsNothingByItself() throws {
        // Wildcard enterprise profile: matches the identifier
        // but carries no group or tunnel grant, and the signed
        // rights must not invent either.
        var values = allowed("*", groups: [], tunnel: false)
        values["application-identifier"] = team + ".*"
        XCTAssertThrowsError(try SigningPolicy.entitlements(
            allowed: values, team: team, id: bundle, variant: .full))
        let rights = try SigningPolicy.entitlements(
            allowed: values, team: team, id: bundle, variant: .free)
        XCTAssertNil(rights[network])
        XCTAssertNil(rights[group])
    }

    func testReminderScheduleStages() {
        let expiry = now.addingTimeInterval(8 * 86400)
        let stages = SigningPolicy.reminderSchedule(expiry: expiry, now: now)
        XCTAssertEqual(stages.map(\.kind), [.first, .threeDays, .urgent, .sixHours])
        XCTAssertEqual(stages.map(\.leadDays), [7, 3, 1, 0])
        XCTAssertEqual(stages[0].date, expiry.addingTimeInterval(-7 * 86400))
        XCTAssertEqual(stages[1].date, expiry.addingTimeInterval(-3 * 86400))
        XCTAssertEqual(stages[3].date, expiry.addingTimeInterval(-6 * 3600))
        XCTAssertEqual(stages[2].date, expiry.addingTimeInterval(-86400))
        // First reminder may move earlier, never later than 3.
        XCTAssertEqual(SigningPolicy.reminderSchedule(
            expiry: expiry, now: now, firstLeadDays: 5).first?.leadDays, 5)
        XCTAssertEqual(SigningPolicy.reminderSchedule(
            expiry: expiry, now: now, firstLeadDays: 1).first?.leadDays, 3)
        // Inside the last day: one urgent reminder, not three.
        let late = SigningPolicy.reminderSchedule(
            expiry: now.addingTimeInterval(3600), now: now)
        XCTAssertEqual(late.map(\.kind), [.sixHours])
        XCTAssertLessThan(late[0].date, now.addingTimeInterval(3600))
        // Already expired: nothing.
        XCTAssertTrue(SigningPolicy.reminderSchedule(expiry: now, now: now).isEmpty)
        // Two days out: 24-hour and 6-hour alerts remain.
        XCTAssertEqual(SigningPolicy.reminderSchedule(
            expiry: now.addingTimeInterval(2.5 * 86400), now: now).map(\.kind),
            [.urgent, .sixHours])
    }

    /// P1-04: an expired record produces its own notice
    /// and never blocks reminders or scheduling for other
    /// apps; every app is planned independently.
    func testReminderPlanExpiredDoesNotBlockFuture() {
        let expired = SigningPolicy.ReminderCandidate(
            id: "com.example.old", label: "old",
            expiry: now.addingTimeInterval(-86400), suspended: false)
        let future = SigningPolicy.ReminderCandidate(
            id: "com.example.new", label: "new",
            expiry: now.addingTimeInterval(8 * 86400), suspended: false)
        let sooner = SigningPolicy.ReminderCandidate(
            id: "com.example.soon", label: "soon",
            expiry: now.addingTimeInterval(4 * 86400), suspended: false)
        let suspended = SigningPolicy.ReminderCandidate(
            id: "com.example.off", label: "off",
            expiry: now.addingTimeInterval(-3600), suspended: true)

        let plan = SigningPolicy.reminderPlan(
            candidates: [expired, future, sooner, suspended], now: now)
        XCTAssertEqual(plan.expired.map(\.candidateID), ["com.example.old"])
        XCTAssertEqual(Set(plan.scheduled.map(\.candidateID)),
                       ["com.example.new", "com.example.soon"])
        XCTAssertEqual(plan.scheduled.filter { $0.candidateID == "com.example.new" }
            .map(\.kind), [.first, .threeDays, .urgent, .sixHours])
        // Something already expired: wake now, not at the
        // next future attempt window.
        XCTAssertEqual(plan.nextWake, now)

        // Without the expired entry, wake at the earliest
        // attempt window (2 days before the sooner expiry).
        let futureOnly = SigningPolicy.reminderPlan(
            candidates: [future, sooner], now: now)
        XCTAssertTrue(futureOnly.expired.isEmpty)
        XCTAssertEqual(futureOnly.nextWake, now.addingTimeInterval(2 * 86400))

        // All expired: notices only, wake now.
        let allExpired = SigningPolicy.reminderPlan(
            candidates: [expired], now: now)
        XCTAssertEqual(allExpired.expired.count, 1)
        XCTAssertTrue(allExpired.scheduled.isEmpty)
        XCTAssertEqual(allExpired.nextWake, now)

        // Nothing to remind about is a valid empty plan,
        // not an error.
        let empty = SigningPolicy.reminderPlan(candidates: [], now: now)
        XCTAssertTrue(empty.scheduled.isEmpty)
        XCTAssertTrue(empty.expired.isEmpty)
        XCTAssertNil(empty.nextWake)
        let onlySuspended = SigningPolicy.reminderPlan(
            candidates: [suspended], now: now)
        XCTAssertTrue(onlySuspended.expired.isEmpty)
        XCTAssertNil(onlySuspended.nextWake)
    }

    func testRemainingDays() {
        XCTAssertEqual(SigningPolicy.remainingDays(
            expiry: now.addingTimeInterval(7 * 86400), now: now), 7)
        XCTAssertEqual(SigningPolicy.remainingDays(
            expiry: now.addingTimeInterval(3600), now: now), 1)
        XCTAssertEqual(SigningPolicy.remainingDays(
            expiry: now.addingTimeInterval(-3600), now: now), 0)
    }

    func testCapabilityCombination() {
        func facts(variant: SigningPolicy.BuildVariant,
                   mainTunnel: Bool = true, tunnelTunnel: Bool = true,
                   mainGroup: Bool = true, shareGroup: Bool = true,
                   grantsSatisfied: Bool = true)
            -> SigningPolicy.CapabilityFacts {
            SigningPolicy.CapabilityFacts(
                variant: variant, identityValid: true, hasUsableProfile: true,
                coversInstalledComponents: true,
                mainGrantsPacketTunnel: mainTunnel,
                tunnelGrantsPacketTunnel: tunnelTunnel,
                mainGrantsSharedGroup: mainGroup,
                shareGrantsSharedGroup: shareGroup, coversDevice: true,
                componentGrantsSatisfied: grantsSatisfied)
        }
        // Free: no system VPN even if a profile grants it.
        XCTAssertFalse(SigningPolicy.capabilities(facts(variant: .free)).systemVPN)
        XCTAssertTrue(SigningPolicy.capabilities(facts(variant: .free)).selfRenewal)
        // Full: VPN needs the grant on both components.
        XCTAssertTrue(SigningPolicy.capabilities(facts(variant: .full)).systemVPN)
        XCTAssertFalse(SigningPolicy.capabilities(
            facts(variant: .full, tunnelTunnel: false)).systemVPN)
        XCTAssertFalse(SigningPolicy.capabilities(
            facts(variant: .full, mainTunnel: false)).systemVPN)
        // Share needs the group on both sides.
        XCTAssertFalse(SigningPolicy.capabilities(
            facts(variant: .free, shareGroup: false)).shareExtension)
        XCTAssertTrue(SigningPolicy.capabilities(
            facts(variant: .free, shareGroup: false)).appGroups)
    }

    /// P1-05 four-way matrix: package shape (from the
    /// component list) crossed with team type (which only
    /// changes the grants actually issued). Capability
    /// answers follow shape + grants, never team type.
    func testFreeFullCrossTeamMatrix() {
        func facts(variant: SigningPolicy.BuildVariant,
                   tunnelGrant: Bool, grantsSatisfied: Bool)
            -> SigningPolicy.CapabilityFacts {
            SigningPolicy.CapabilityFacts(
                variant: variant, identityValid: true, hasUsableProfile: true,
                coversInstalledComponents: true,
                mainGrantsPacketTunnel: tunnelGrant,
                tunnelGrantsPacketTunnel: tunnelGrant,
                mainGrantsSharedGroup: true,
                shareGrantsSharedGroup: true, coversDevice: true,
                componentGrantsSatisfied: grantsSatisfied)
        }
        // Free package + free team (no tunnel grant exists
        // or is needed): renews, no system VPN.
        var result = SigningPolicy.capabilities(
            facts(variant: .free, tunnelGrant: false, grantsSatisfied: true))
        XCTAssertTrue(result.appSigning)
        XCTAssertTrue(result.selfRenewal)
        XCTAssertFalse(result.systemVPN)
        // Free package + paid team (tunnel grant exists but
        // there is no tunnel component): still renews, and
        // the grant does not invent a VPN.
        result = SigningPolicy.capabilities(
            facts(variant: .free, tunnelGrant: true, grantsSatisfied: true))
        XCTAssertTrue(result.selfRenewal)
        XCTAssertFalse(result.systemVPN)
        // Full package + free team (no tunnel grant, strict
        // component check fails): other apps sign, self
        // renewal and VPN do not.
        result = SigningPolicy.capabilities(
            facts(variant: .full, tunnelGrant: false, grantsSatisfied: false))
        XCTAssertTrue(result.appSigning)
        XCTAssertFalse(result.selfRenewal)
        XCTAssertFalse(result.systemVPN)
        // Full package + paid team (grant on both
        // components): everything works.
        result = SigningPolicy.capabilities(
            facts(variant: .full, tunnelGrant: true, grantsSatisfied: true))
        XCTAssertTrue(result.selfRenewal)
        XCTAssertTrue(result.systemVPN)
        // Wildcard Full material: signable and renewable,
        // but no VPN grant is invented.
        result = SigningPolicy.capabilities(
            facts(variant: .full, tunnelGrant: false, grantsSatisfied: true))
        XCTAssertTrue(result.selfRenewal)
        XCTAssertFalse(result.systemVPN)
    }

    /// A random bundle-ID certificate signing another app
    /// must classify as an identifier mismatch naming the
    /// bound identifier, never as a generic failure: that
    /// is the 57000009 imported-IPA case (profile bound to
    /// a random id, package com.zhosix.glass).
    func testProfileDiagnosisClassifiesEveryMismatch() {
        func facts(_ id: String, cert: Bool = true, expired: Bool = false)
            -> SigningPolicy.ProfileMatchFacts {
            SigningPolicy.ProfileMatchFacts(
                identifier: id,
                expiration: now.addingTimeInterval(expired ? -60 : 86400),
                containsCertificate: cert)
        }
        let glass = "com.zhosix.glass"
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(componentID: glass, profiles: [], now: now),
            .noProfiles)
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass, profiles: [facts(glass)], now: now),
            .ok)
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass, profiles: [facts("com.zhosix.*")], now: now),
            .ok)
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass, profiles: [facts("*")], now: now),
            .ok)
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass, profiles: [facts("com.random9x.app")], now: now),
            .identifierMismatch(available: ["com.random9x.app"]))
        // Extension components diagnose against their own id.
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass + ".Widget",
                profiles: [facts(glass)], now: now),
            .identifierMismatch(available: [glass]))
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass, profiles: [facts(glass, cert: false)], now: now),
            .certificateMismatch(matching: [glass]))
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass,
                profiles: [facts("com.random9x.app", cert: false)], now: now),
            .identifierAndCertificateMismatch(available: ["com.random9x.app"]))
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass, profiles: [facts(glass, expired: true)], now: now),
            .expired(matching: [glass]))
        // An expired match does not mask a usable wildcard.
        XCTAssertEqual(
            SigningPolicy.diagnoseProfile(
                componentID: glass,
                profiles: [facts(glass, expired: true), facts("com.zhosix.*")],
                now: now),
            .ok)
    }

    /// Random bundle-ID material signing another app: the
    /// package renames to the bound identifier, extensions
    /// keep their suffix, and wildcard or already-matching
    /// profiles never rename.
    func testRenamePlanRewritesMainAndExtensionSuffixes() {
        let glass = "com.zhosix.glass"
        let components = [glass, glass + ".Widget", glass + ".ShareExtension"]
        let plan = SigningPolicy.renamePlan(
            mainID: glass, componentIDs: components,
            profileIdentifier: "com.random9x.app")
        XCTAssertEqual(plan?.originalMainID, glass)
        XCTAssertEqual(plan?.renamedMainID, "com.random9x.app")
        XCTAssertEqual(plan?.componentIDs, [
            glass: "com.random9x.app",
            glass + ".Widget": "com.random9x.app.Widget",
            glass + ".ShareExtension": "com.random9x.app.ShareExtension",
        ])
        XCTAssertEqual(plan?.renamedID(for: glass + ".Widget"),
                       "com.random9x.app.Widget")
        // No extensions: the main identifier alone renames.
        XCTAssertEqual(
            SigningPolicy.renamePlan(mainID: glass, componentIDs: [glass],
                                     profileIdentifier: "com.random9x.app")?
                .componentIDs,
            [glass: "com.random9x.app"])
    }

    func testRenamePlanRefusesWildcardMatchingAndUnsafeTargets() {
        let glass = "com.zhosix.glass"
        for target in ["*", "com.random9x.*", glass, "not a bundle id",
                       SigningPolicy.aurora, SigningPolicy.shareID] {
            XCTAssertNil(
                SigningPolicy.renamePlan(
                    mainID: glass, componentIDs: [glass, glass + ".Widget"],
                    profileIdentifier: target),
                target)
        }
        // LilaShift itself is never renamed, a component
        // outside the main identifier cannot be mapped, and
        // a renamed identifier that stops being valid fails.
        XCTAssertNil(SigningPolicy.renamePlan(
            mainID: SigningPolicy.aurora,
            componentIDs: [SigningPolicy.aurora],
            profileIdentifier: "com.random9x.app"))
        XCTAssertNil(SigningPolicy.renamePlan(
            mainID: glass, componentIDs: [glass, "com.other.Widget"],
            profileIdentifier: "com.random9x.app"))
        XCTAssertNil(SigningPolicy.renamePlan(
            mainID: glass,
            componentIDs: [glass, glass + "." + String(repeating: "a", count: 250)],
            profileIdentifier: "com.random9x.app"))
    }

    func testRenameCandidatesOnlyUsableExplicitProfiles() {
        func facts(_ id: String, cert: Bool = true, expired: Bool = false)
            -> SigningPolicy.ProfileMatchFacts {
            SigningPolicy.ProfileMatchFacts(
                identifier: id,
                expiration: now.addingTimeInterval(expired ? -60 : 86400),
                containsCertificate: cert)
        }
        let glass = "com.zhosix.glass"
        XCTAssertEqual(
            SigningPolicy.renameCandidates(
                mainID: glass,
                profiles: [facts("com.random9x.app"), facts("com.random9x.app"),
                           // Extension profile of the candidate:
                           // not itself a main-app rename target.
                           facts("com.random9x.app.Widget"),
                           facts("com.other.app", cert: false),
                           facts("com.expired.app", expired: true),
                           facts("com.wild.*"), facts("*", expired: true)],
                now: now),
            ["com.random9x.app"])
        // A live universal wildcard covers the original id even when
        // unrelated explicit profiles and their extensions are present.
        XCTAssertEqual(
            SigningPolicy.renameCandidates(
                mainID: glass,
                profiles: [facts("com.random9x.app"), facts("com.random9x.app"),
                           facts("com.random9x.app.Widget"),
                           facts("com.other.app", cert: false),
                           facts("com.expired.app", expired: true),
                           facts("com.wild.*"), facts("*")],
                now: now),
            [])
        // A usable matching or wildcard profile signs as-is:
        // no rename is offered.
        XCTAssertEqual(
            SigningPolicy.renameCandidates(
                mainID: glass, profiles: [facts(glass), facts("com.random9x.app")],
                now: now),
            [])
        XCTAssertEqual(
            SigningPolicy.renameCandidates(
                mainID: glass, profiles: [facts("com.zhosix.*")], now: now),
            [])
        XCTAssertEqual(
            SigningPolicy.renameCandidates(mainID: glass, profiles: [], now: now),
            [])
    }

    func testRewrittenInfoPlistFollowsRenameButKeepsURLSchemes() throws {
        let glass = "com.zhosix.glass"
        let plan = try XCTUnwrap(SigningPolicy.renamePlan(
            mainID: glass, componentIDs: [glass, glass + ".Widget"],
            profileIdentifier: "com.random9x.app"))
        let info: [String: Any] = [
            "CFBundleIdentifier": glass + ".Widget",
            "WKCompanionAppBundleIdentifier": glass,
            "CFBundleURLTypes": [[
                "CFBundleURLName": glass,
                "CFBundleURLSchemes": [glass, "glassapp"],
            ]],
            "BGTaskSchedulerPermittedIdentifiers": [glass + ".refresh"],
            "NSUserActivityTypes": [glass + ".viewing", "com.other.activity"],
            "NSExtension": [
                "NSExtensionPointIdentifier": "com.apple.widgetkit-extension",
                "NSExtensionAttributes": ["host": glass],
            ],
            "CFBundleDisplayName": "Glass",
        ]
        let rewritten = SigningPolicy.rewrittenInfoPlist(info, plan: plan)
        XCTAssertEqual(rewritten["CFBundleIdentifier"] as? String,
                       "com.random9x.app.Widget")
        XCTAssertEqual(rewritten["WKCompanionAppBundleIdentifier"] as? String,
                       "com.random9x.app")
        let urlTypes = try XCTUnwrap(
            rewritten["CFBundleURLTypes"] as? [[String: Any]])
        XCTAssertEqual(urlTypes.first?["CFBundleURLName"] as? String,
                       "com.random9x.app")
        // Schemes stay: deep links and OAuth callbacks
        // address the app by its original scheme.
        XCTAssertEqual(urlTypes.first?["CFBundleURLSchemes"] as? [String],
                       [glass, "glassapp"])
        XCTAssertEqual(
            rewritten["BGTaskSchedulerPermittedIdentifiers"] as? [String],
            ["com.random9x.app.refresh"])
        XCTAssertEqual(rewritten["NSUserActivityTypes"] as? [String],
                       ["com.random9x.app.viewing", "com.other.activity"])
        let extensionInfo = try XCTUnwrap(
            rewritten["NSExtension"] as? [String: Any])
        XCTAssertEqual(extensionInfo["NSExtensionPointIdentifier"] as? String,
                       "com.apple.widgetkit-extension")
        XCTAssertEqual(
            (extensionInfo["NSExtensionAttributes"] as? [String: Any])?["host"]
                as? String,
            "com.random9x.app")
        XCTAssertEqual(rewritten["CFBundleDisplayName"] as? String, "Glass")
    }

}

extension PolicyTests {
    private func cloneFacts(_ identifier: String, expired: Bool = false,
                            containsCertificate: Bool = true) -> SigningPolicy.ProfileMatchFacts {
        SigningPolicy.ProfileMatchFacts(
            identifier: identifier,
            expiration: Date().addingTimeInterval(expired ? -3600 : 3600),
            containsCertificate: containsCertificate)
    }

    /// ① Full-wildcard profile, rename requested, NO clone
    /// intent: the historical guard stands — the original
    /// identifier is usable as-is, so the rename is dropped
    /// exactly as before this change.
    func testWildcardRenameWithoutCloneIntentStaysOriginal() {
        let decision = SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: nil, profiles: [cloneFacts("*")], now: Date())
        XCTAssertEqual(decision.id, "com.example.app")
        XCTAssertFalse(decision.renamed)
    }

    /// ② Full-wildcard profile plus a confirmed clone intent
    /// whose target the wildcard itself authorizes: the
    /// rename now applies per the clone plan.
    func testWildcardRenameWithConfirmedCloneIntentApplies() {
        let intent = SigningPolicy.CloneIntent(
            targetBundleID: "com.example.app.clone1", userConfirmed: true)
        let decision = SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: intent, profiles: [cloneFacts("*")], now: Date())
        XCTAssertEqual(decision.id, "com.example.app.clone1")
        XCTAssertTrue(decision.renamed)
    }

    /// The marker is not a blanket rename pass: an
    /// unconfirmed intent, an intent whose target disagrees
    /// with the rename target, an invalid target, or a target
    /// no usable profile authorizes all change nothing.
    func testCloneIntentRequiresConfirmationAndAuthorizedTarget() {
        let wildcard = [cloneFacts("*")]
        let unconfirmed = SigningPolicy.CloneIntent(
            targetBundleID: "com.example.app.clone1", userConfirmed: false)
        XCTAssertFalse(SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: unconfirmed, profiles: wildcard, now: Date()).renamed)
        let mismatched = SigningPolicy.CloneIntent(
            targetBundleID: "com.example.app.other", userConfirmed: true)
        XCTAssertFalse(SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: mismatched, profiles: wildcard, now: Date()).renamed)
        let invalid = SigningPolicy.CloneIntent(
            targetBundleID: "not a bundle id", userConfirmed: true)
        XCTAssertFalse(SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "not a bundle id",
            cloneIntent: invalid, profiles: wildcard, now: Date()).renamed)
        // Intent target authorized by nothing usable (profile
        // bound to another identifier only): no rename.
        let intent = SigningPolicy.CloneIntent(
            targetBundleID: "com.example.app.clone1", userConfirmed: true)
        let boundElsewhere = [cloneFacts("com.other.bound")]
        XCTAssertFalse(SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: intent, profiles: boundElsewhere, now: Date()).renamed)
        // Expired or certificate-less wildcard does not
        // authorize the clone target either.
        XCTAssertFalse(SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: intent, profiles: [cloneFacts("*", expired: true)], now: Date()).renamed)
        XCTAssertFalse(SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.example.app.clone1",
            cloneIntent: intent, profiles: [cloneFacts("*", containsCertificate: false)],
            now: Date()).renamed)
    }

    /// ③ Ordinary signing regression: without any clone
    /// intent the pre-existing rename behaviour is unchanged
    /// in both directions.
    func testOrdinaryRenameRuleUnchangedWithoutCloneIntent() {
        // Original identifier not covered (profile bound to
        // the rename target): rename applies, as before.
        let uncovered = SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.bound.id",
            cloneIntent: nil, profiles: [cloneFacts("com.bound.id")], now: Date())
        XCTAssertEqual(uncovered.id, "com.bound.id")
        XCTAssertTrue(uncovered.renamed)
        // Original identifier covered by an explicit profile:
        // no rename, as before.
        let covered = SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: "com.bound.id",
            cloneIntent: nil, profiles: [cloneFacts("com.example.app")], now: Date())
        XCTAssertEqual(covered.id, "com.example.app")
        XCTAssertFalse(covered.renamed)
        // No rename requested at all: identity decision.
        let plain = SigningPolicy.effectiveBundleID(
            originalID: "com.example.app", renameTarget: nil,
            cloneIntent: nil, profiles: [cloneFacts("*")], now: Date())
        XCTAssertEqual(plain.id, "com.example.app")
        XCTAssertFalse(plain.renamed)
    }
}
