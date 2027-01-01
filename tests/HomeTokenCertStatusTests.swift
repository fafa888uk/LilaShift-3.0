// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// Token/certificate status in the home version card
/// (2026-12-21 group feedback): the verdict and classification
/// are pure functions
/// of observed facts — saved/active token counts and the
/// embedded entitlements — so they are tested without a device.
/// Unreadable state must stay 未读取到, never a guess.
final class HomeTokenCertStatusTests: XCTestCase {

    private var savedLanguage: String?

    override func setUp() {
        super.setUp()
        // Label assertions check the Simplified Chinese copy;
        // CI runners default to English, so pin zh-Hans (same
        // pattern as BeautifyCenterTests / HealthCenterTests).
        savedLanguage = UserDefaults.standard.string(forKey: LilaLanguage.storageKey)
        UserDefaults.standard.set("zh-Hans", forKey: LilaLanguage.storageKey)
    }

    override func tearDown() {
        if let savedLanguage {
            UserDefaults.standard.set(savedLanguage, forKey: LilaLanguage.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: LilaLanguage.storageKey)
        }
        super.tearDown()
    }

    // MARK: Token verdict

    func testTokenVerdictUnsandboxedNeedsNoToken() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: true, savedCount: 0,
                                    activeCount: 0),
            .notNeeded)
    }

    func testTokenVerdictActiveIsUsable() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 2,
                                    activeCount: 1),
            .usable)
    }

    func testTokenVerdictActiveWithLibraryCoverageIsUsable() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 2,
                                    activeCount: 2, libraryCovered: true),
            .usable)
    }

    func testTokenVerdictActiveWithoutLibraryCoverageIsPartial() {
        // The 60000001 device case: Application + Media tokens
        // consumed fine, but no /private/var/mobile/Library root.
        // The old any-path verdict said .usable and 签名体检
        // declared every feature available while the Facet probe
        // kept failing on exactly that missing root.
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 2,
                                    activeCount: 2, libraryCovered: false),
            .partial(coveredCount: 2))
    }

    func testTokenVerdictPartialIsNeitherHealthyNorBroken() {
        let status = HomeTokenStatus.partial(coveredCount: 2)
        XCTAssertNil(status.isHealthy)
        // The label deliberately no longer names the Library path:
        // the state needs no action from the user (feedback #4),
        // so it states the neutral coverage fact instead of
        // prompting a pointless token regeneration.
        XCTAssertEqual(status.label, "已导入，覆盖 2 个路径")
    }

    func testTokenVerdictNothingSavedIsNotImported() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 0,
                                    activeCount: 0),
            .notImported)
    }

    func testTokenVerdictSavedButRejectedIsStale() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 1,
                                    activeCount: 0),
            .stale)
    }

    // MARK: Direct-signing tier (60000006)

    func testTokenVerdictDirectSigningIgnoresStaleToken() {
        // Direct-tier signing (wildcard, bound-bundle, free/dev):
        // the shim grants by itself, so a saved-but-rejected token
        // must not surface as stale.
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 1,
                                    activeCount: 0, signingDirect: true),
            .notNeededForSigning)
    }

    func testTokenVerdictDirectSigningIgnoresMissingToken() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 0,
                                    activeCount: 0, signingDirect: true),
            .notNeededForSigning)
    }

    func testTokenVerdictRandomBundleStillReportsStale() {
        XCTAssertEqual(
            HomeTokenStatus.verdict(unsandboxed: false, savedCount: 1,
                                    activeCount: 0, signingDirect: false),
            .stale)
    }

    func testNotNeededForSigningIsNeutralAndMuted() {
        let status = HomeTokenStatus.notNeededForSigning
        XCTAssertNil(status.isHealthy)
        XCTAssertTrue(status.displaysMuted)
        XCTAssertTrue(status.label.contains("无需令牌"))
        XCTAssertFalse(HomeTokenStatus.stale.displaysMuted)
    }

    func testGrantsWithoutTokenClassification() {
        XCTAssertTrue(HomeSigningMethod.wildcard.grantsWithoutToken)
        XCTAssertTrue(HomeSigningMethod.boundBundle.grantsWithoutToken)
        XCTAssertFalse(HomeSigningMethod.randomBundle.grantsWithoutToken)
        XCTAssertTrue(HomeSigningMethod.freeOrDev.grantsWithoutToken)
        XCTAssertFalse(HomeSigningMethod.unread.grantsWithoutToken)
    }

    // MARK: Verdict callsite chain (classify -> signingDirect)

    /// The chain every verdict callsite must follow: classify
    /// the installed entitlements, feed `method.grantsWithoutToken`
    /// into the verdict as `signingDirect`. A bound-bundle
    /// signing (the profile's app id IS this app's bundle id)
    /// with no token anywhere must come out as
    /// notNeededForSigning — the tier the 系统调整 banner and
    /// the signing check both misreported as notImported while
    /// their callsites dropped the flag.
    func testBoundBundleWithoutTokenVerdictIsNotNeededForSigning() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.example.app"),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .boundBundle)
        let status = HomeTokenStatus.verdict(
            unsandboxed: false, savedCount: 0, activeCount: 0,
            signingDirect: snap.method.grantsWithoutToken)
        XCTAssertEqual(status, .notNeededForSigning)
        XCTAssertTrue(status.label.contains("无需令牌"))
        XCTAssertNil(status.isHealthy)
    }

    func testWildcardWithoutTokenVerdictIsNotNeededForSigning() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.*"),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .wildcard)
        let status = HomeTokenStatus.verdict(
            unsandboxed: false, savedCount: 0, activeCount: 0,
            signingDirect: snap.method.grantsWithoutToken)
        XCTAssertEqual(status, .notNeededForSigning)
        XCTAssertTrue(status.label.contains("无需令牌"))
    }

    /// The control case: a random-bundle signing really does
    /// depend on a pasted token, so the same no-token facts
    /// must still report notImported through the same chain.
    func testRandomBundleWithoutTokenVerdictStaysNotImported() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.3QEef.vBeLt"),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .randomBundle)
        let status = HomeTokenStatus.verdict(
            unsandboxed: false, savedCount: 0, activeCount: 0,
            signingDirect: snap.method.grantsWithoutToken)
        XCTAssertEqual(status, .notImported)
        XCTAssertEqual(status.isHealthy, false)
    }

    // MARK: Certificate classification

    private func entitlements(
        appID: String?, siri: Bool? = true,
        network: [String]? = ["packet-tunnel-provider"],
        healthKit: Bool? = true, getTaskAllow: Bool? = false
    ) -> [String: Any] {
        var dict: [String: Any] = [:]
        if let appID { dict["application-identifier"] = appID }
        if let siri { dict["com.apple.developer.siri"] = siri }
        if let network {
            dict["com.apple.developer.networking.networkextension"] = network
        }
        if let healthKit { dict["com.apple.developer.healthkit"] = healthKit }
        if let getTaskAllow { dict["get-task-allow"] = getTaskAllow }
        return dict
    }

    func testWildcardCertificate() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.*"),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .wildcard)
        XCTAssertEqual(snap.bundleMatches, true)
        XCTAssertEqual(snap.siri, true)
        XCTAssertEqual(snap.packetTunnel, true)
        XCTAssertEqual(snap.healthKit, true)
    }

    func testRandomBundleCertificateMismatch() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.3QEef.vBeLt",
                                       siri: true, network: [],
                                       healthKit: nil),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .randomBundle)
        XCTAssertEqual(snap.bundleMatches, false)
        XCTAssertEqual(snap.packetTunnel, false)
        // Entitlements were read and carry no HealthKit key:
        // a measured "not granted", never an unread nil.
        XCTAssertEqual(snap.healthKit, false)
    }

    func testHealthKitMissingKeyReadsAsNotGranted() {
        // Entitlements read successfully but the HealthKit
        // key is absent: classify reports a measured false,
        // so the Health Center resolves to "not granted"
        // instead of staying undetermined forever. Only a
        // wholly unread entitlements blob stays nil (see
        // testUnreadEntitlementsStayUnread).
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.example.app",
                                       healthKit: nil),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.healthKit, false)
    }

    func testBoundBundleCertificate() {
        let expiry = Date().addingTimeInterval(300 * 24 * 3600)
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.example.app"),
            bundleID: "com.example.app", expiry: expiry)
        XCTAssertEqual(snap.method, .boundBundle)
        XCTAssertEqual(snap.bundleMatches, true)
        XCTAssertEqual(snap.expiry, expiry)
    }

    func testFreeOrDevSigningShortExpiry() {
        let now = Date()
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.example.app",
                                       network: nil, healthKit: nil,
                                       getTaskAllow: true),
            bundleID: "com.example.app",
            expiry: now.addingTimeInterval(6 * 24 * 3600), now: now)
        XCTAssertEqual(snap.method, .freeOrDev)
        XCTAssertNil(snap.packetTunnel)
    }

    func testUnreadEntitlementsStayUnread() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: nil, bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .unread)
        XCTAssertNil(snap.bundleMatches)
        XCTAssertNil(snap.siri)
        XCTAssertNil(snap.packetTunnel)
        XCTAssertNil(snap.healthKit)
        XCTAssertTrue(snap.checked)
    }

    func testMissingAppIDStaysUnreadMethod() {
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: nil),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertEqual(snap.method, .unread)
        XCTAssertNil(snap.bundleMatches)
        XCTAssertEqual(snap.siri, true)
    }

    // MARK: Expiry fallback (random-bundle receipt unreadable)

    func testExpiryPrefersInstalledReceipt() {
        let installed = Date(timeIntervalSince1970: 1_000_000)
        let cert = Date(timeIntervalSince1970: 2_000_000)
        let resolved = HomeExpirySource.resolve(
            installed: installed, savedCertificate: cert, savedProfile: nil)
        XCTAssertEqual(resolved?.date, installed)
        XCTAssertEqual(resolved?.source, .installedPackage)
    }

    func testExpiryFallsBackToSavedCertificate() {
        let cert = Date(timeIntervalSince1970: 2_000_000)
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.3QEef.vBeLt"),
            bundleID: "com.example.app", expiry: nil,
            savedCertificateExpiry: cert)
        XCTAssertEqual(snap.method, .randomBundle)
        XCTAssertEqual(snap.bundleMatches, false)
        XCTAssertEqual(snap.expiry, cert)
        XCTAssertEqual(snap.expirySource, .savedCertificate)
    }

    func testExpiryFallsBackToEarliestSavedMaterial() {
        let cert = Date(timeIntervalSince1970: 3_000_000)
        let profile = Date(timeIntervalSince1970: 2_000_000)
        let resolved = HomeExpirySource.resolve(
            installed: nil, savedCertificate: cert, savedProfile: profile)
        XCTAssertEqual(resolved?.date, profile)
        XCTAssertEqual(resolved?.source, .savedProfile)
    }

    func testExpiryStaysUnreadWithoutAnySource() {
        XCTAssertNil(HomeExpirySource.resolve(
            installed: nil, savedCertificate: nil, savedProfile: nil))
        let snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements(appID: "TEAM123456.com.example.app"),
            bundleID: "com.example.app", expiry: nil)
        XCTAssertNil(snap.expiry)
        XCTAssertNil(snap.expirySource)
    }

    func testRuntimeEvidenceAndSignedDeclarationAreNotInterchangeable() {
        XCTAssertEqual(HomeGrant.assess(effective: nil, signed: nil, signatureRead: false), .unread)
        XCTAssertEqual(HomeGrant.assess(effective: nil, signed: true, signatureRead: true), .declared)
        XCTAssertEqual(HomeGrant.assess(effective: true, signed: nil, signatureRead: false), .effective)
        XCTAssertEqual(HomeGrant.assess(effective: false, signed: true, signatureRead: true), .missing)
        XCTAssertEqual(HomeGrant.assess(effective: nil, signed: nil, signatureRead: true), .notDeclared)
        XCTAssertEqual(HomeGrant.assess(effective: nil, signed: false, signatureRead: true), .notDeclared)
        XCTAssertNotEqual(HomeGrant.notDeclared.label, HomeGrant.missing.label)
    }

    func testFullAndFreeAndLegacyTunnelEvidence() {
        let grant = [HomeInstalledGrants.tunnelKey: ["packet-tunnel-provider"]]
        XCTAssertEqual(HomeInstalledGrants.tunnelGrant(embedded: true, entitlements: grant), .declared)
        XCTAssertEqual(HomeInstalledGrants.tunnelGrant(embedded: false, entitlements: grant), .notBundled)
        XCTAssertEqual(HomeInstalledGrants.tunnelGrant(embedded: true, entitlements: nil), .unread)
        XCTAssertEqual(HomeInstalledGrants.tunnelGrant(embedded: true, entitlements: [:]), .notDeclared)
        XCTAssertEqual(HomeInstalledGrants.tunnelGrant(embedded: true, entitlements: [
            HomeInstalledGrants.tunnelKey: ["app-proxy-provider"]
        ]), .notDeclared)
    }

    func testMismatchOutranksUnrelatedPermissionAndFreeOmitsVPNRequirement() {
        var grants = HomeInstalledGrants(siri: .missing, health: .unread, mainVPN: .missing,
                                         tunnel: .notBundled, sharedGroup: .effective, shareLink: .matched)
        XCTAssertEqual(grants.summary(matches: false), LilaCopy.localized("包名不一致", "Bundle ID mismatch"))
        XCTAssertEqual(grants.summary(matches: true), LilaCopy.localized("不含隧道", "No tunnel"))
        grants.siri = .notDeclared
        grants.tunnel = .declared
        XCTAssertEqual(grants.summary(matches: true), LilaCopy.localized("VPN 权限不全", "VPN entitlement missing"))
    }

    func testOnlyRealAppGroupsCountAndNamesMustIntersectAfterResigning() {
        let system = "systemgroup.com.apple.mobilegestaltcache"
        let key = HomeInstalledGrants.groupsKey
        let host = HomeInstalledGrants.appGroups([system, "group.", "group.example", "group.example"])
        XCTAssertEqual(host, Set(["group.example"]))
        XCTAssertTrue(HomeInstalledGrants.appGroups([system]).isEmpty)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: host, embedded: false, signature: nil), .notBundled)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: host, embedded: true, signature: nil), .unread)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: nil, embedded: true, signature: [:]), .unread)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: host, embedded: true, signature: [:]), .mismatch)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: host, embedded: true,
                                                     signature: [key: [system, "group.example2"]]), .mismatch)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: host, embedded: true,
                                                     signature: [key: ["group.other", "group.example"]]), .matched)
    }

    func testFullFreeAndLegacyExtensionGroupDiagnostics() {
        var grants = HomeInstalledGrants(siri: .notDeclared, mainVPN: .effective, tunnel: .declared,
                                         sharedGroup: .declared, shareLink: .matched,
                                         tunnelLink: .matched, widgetLink: .matched)
        let full = LilaCopy.localized("VPN 与共享组已声明", "VPN & groups declared")
        let mismatch = LilaCopy.localized("共享组不匹配", "App Group mismatch")
        XCTAssertEqual(grants.summary(matches: true), full)
        grants.widgetLink = .mismatch
        XCTAssertEqual(grants.summary(matches: true), LilaCopy.localized("小组件共享组不匹配", "Widget App Group mismatch"))
        grants.shareLink = .mismatch
        XCTAssertEqual(grants.summary(matches: true), mismatch)
        grants.shareLink = .matched
        grants.widgetLink = .notBundled // Legacy Full
        XCTAssertEqual(grants.summary(matches: true), full)
        grants.tunnelLink = .mismatch
        XCTAssertEqual(grants.summary(matches: true), mismatch)
        grants.tunnelLink = .unread
        XCTAssertEqual(grants.summary(matches: true), LilaCopy.localized("部分未读取", "Some checks unavailable"))
        grants.tunnelLink = .notBundled
        grants.tunnel = .notBundled
        grants.mainVPN = .notDeclared
        for widget in [HomeGroupLink.matched, .notBundled] { // Free and legacy Free
            grants.widgetLink = widget
            grants.shareLink = .matched
            XCTAssertEqual(grants.summary(matches: true), LilaCopy.localized("不含隧道", "No tunnel"))
            grants.shareLink = .mismatch
            XCTAssertEqual(grants.summary(matches: true), mismatch)
        }
    }

    func testAnUnrelatedCommonGroupCannotProveWidgetOrTunnelSupport() {
        let key = HomeInstalledGrants.groupsKey
        let both: Set<String> = ["group.host", "group.unrelated"]
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: both, embedded: true,
            signature: [key: ["group.unrelated"]], eligible: ["group.host"]), .unsupported)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: both, embedded: true,
            signature: [key: ["group.host"]], eligible: ["group.host"]), .matched)
        XCTAssertEqual(HomeInstalledGrants.groupLink(host: both, embedded: true,
            signature: [key: ["group.unknown"]], eligible: ["group.host"]), .mismatch)
    }

    func testFullCountsEachAccessibleGroupOnceEvenWhenAllExtensionsShareIt() {
        var grants = HomeInstalledGrants(shareLink: .matched, tunnelLink: .matched, widgetLink: .matched)
        grants.recordReachableGroups(share: ["group.a", "group.b"],
                                     tunnel: ["group.b", "group.c"], widget: ["group.b"])
        XCTAssertEqual(grants.distinctContainerCount, 3)
        XCTAssertEqual(grants.shareContainerCount, 2)
        XCTAssertEqual(grants.tunnelContainerCount, 2)
        XCTAssertEqual(grants.widgetContainerCount, 1)
        XCTAssertTrue(grants.routeLabel(grants.shareLink, count: grants.shareContainerCount).hasSuffix(" · 2"))
        // A later check may no longer be able to confirm access.
        grants.shareLink = .unread
        grants.tunnelLink = .unsupported
        grants.widgetLink = .unread
        grants.recordReachableGroups(share: [], tunnel: [], widget: [])
        XCTAssertNil(grants.distinctContainerCount)
        XCTAssertEqual(grants.shareContainerCount, 0)
        XCTAssertEqual(grants.routeLabel(.unsupported, count: 0), HomeGroupLink.unsupported.label)
    }

    func testFreeAndLegacyGroupCountsIgnoreMissingRolesAndDistinguishZeroFromUnknown() {
        for widget in [HomeGroupLink.notBundled, .mismatch] {
            var grants = HomeInstalledGrants(shareLink: .matched, tunnelLink: .notBundled, widgetLink: widget)
            grants.recordReachableGroups(share: ["group.a"], tunnel: ["group.stale"], widget: ["group.other"])
            XCTAssertEqual(grants.distinctContainerCount, 1)
            XCTAssertEqual(grants.tunnelContainerCount, 0)
            XCTAssertEqual(grants.widgetContainerCount, 0)
            grants.shareLink = .mismatch
            grants.recordReachableGroups(share: [], tunnel: [], widget: [])
            XCTAssertEqual(grants.distinctContainerCount, 0)
            XCTAssertEqual(grants.routeLabel(.mismatch, count: 0), HomeGroupLink.mismatch.label + " · 0")
            grants.shareLink = .unread
            grants.recordReachableGroups(share: [], tunnel: [], widget: [])
            XCTAssertNil(grants.distinctContainerCount)
            XCTAssertEqual(grants.routeLabel(.unread, count: 0), HomeGroupLink.unread.label)
        }
    }

    func testUncertainSignatureEvidenceOnlyRetriesUnreadChecks() {
        var grants = HomeInstalledGrants(siri: .notDeclared, health: .declared,
            mainVPN: .effective, tunnel: .declared, sharedGroup: .effective,
            shareLink: .matched, tunnelLink: .matched, widgetLink: .notBundled)
        XCTAssertFalse(grants.hasUnreadEvidence)
        grants.widgetLink = .unread
        XCTAssertTrue(grants.hasUnreadEvidence)
        grants.widgetLink = .mismatch
        XCTAssertFalse(grants.hasUnreadEvidence)
        grants.mainVPN = .unread
        XCTAssertTrue(grants.hasUnreadEvidence)
        XCTAssertTrue(HomeInstalledGrants.appGroups(["group.*", "group.demo.*"]).isEmpty)
    }

    func testPrefixWildcardCannotClaimAnUnrelatedBundle() {
        let wildcard = entitlements(appID: "TEAM123456.com.example.*")
        let good = HomeTokenCertSnapshot.classify(entitlements: wildcard, bundleID: "com.example.app", expiry: nil)
        let wrong = HomeTokenCertSnapshot.classify(entitlements: wildcard, bundleID: "com.example2.app", expiry: nil)
        XCTAssertEqual(good.bundleMatches, true)
        XCTAssertEqual(wrong.bundleMatches, false)
    }
}
