// SPDX-License-Identifier: GPL-3.0-only
//
//  HomeTokenCertStatus.swift
//  Blobswap sandbox-token state and the current signing
//  certificate state, both read for real, as a section inside
//  the home version card.
//
//  Group feedback (2026-12-21): users could not see token or
//  certificate state anywhere on Home, and token import was only
//  reachable from the liquid-glass page. Follow-up the same
//  evening: 状态加到主页版本卡片里，不另起一块 — so this is a
//  section of AuroraHomeView.homeStatusCard, not its own card,
//  keeping the first-screen 常用 entries in place. It taps
//  through to 签名体检, which now also hosts token import.
//
//  Truth rules: nothing here is guessed. Token state comes from
//  actually consuming the saved tokens; certificate state comes
//  from the entitlements embedded in the running binary plus the
//  installed package receipt expiry. Anything unreadable is
//  labelled 未读取到 instead of a friendly invention.

import Combine
import Foundation
import SwiftUI
import UIKit
import SigningEngine

/// Sandbox-token state as the version-card section reports it.
enum HomeTokenStatus: Equatable {
    /// No sandbox restriction (TrollStore-style install): no
    /// token is needed at all.
    case notNeeded
    /// Saved token(s) consumed successfully this process, and
    /// the /private/var/mobile/Library root — the one the Facet
    /// probe and most token-backed features actually need — is
    /// covered.
    case usable
    /// Token(s) are live, but /private/var/mobile/Library is not
    /// among the covered roots: the helper minted a partial set
    /// (Application/Media only), so Library-backed features stay
    /// unavailable even though a token exists. Not "usable", not
    /// broken — an intermediate state with its own remedy.
    case partial(coveredCount: Int)
    /// The signing itself reaches the sandbox-escape shim
    /// (bound-bundle or wildcard certificate): the shim grants
    /// on its own, so no blobswap token is involved at all.
    /// Shown as muted grey text — never a red dot, never the
    /// stale wording — because there is nothing to regenerate.
    case notNeededForSigning
    /// No token has ever been imported.
    case notImported
    /// A token is saved but the kernel rejects it now (stale
    /// token minted before the last reboot): regenerate.
    case stale
    /// Not read yet.
    case unchecked

    /// Pure verdict from observed facts, kept separate from the
    /// reader so it is unit-testable without a device.
    ///
    /// `libraryCovered` defaults to true only for callers that
    /// cannot observe root coverage (tests and previews); every
    /// production caller — the home card, 签名体检 and the
    /// capability annotation — passes the real
    /// `Hotd0g.hasTokenCoverage` result, because a
    /// token set without Library made the old any-path verdict
    /// declare "全部功能可正常使用" while every Facet tool was
    /// in fact gated off.
    /// `signingDirect` is true when the classified signing
    /// method lets the hotd0g shim grant by itself (wildcard,
    /// bound-bundle or free/dev signing, per
    /// `HomeSigningMethod`). Only a random-bundle certificate
    /// actually depends on a pasted token, so only it may
    /// report stale / not-imported.
    static func verdict(unsandboxed: Bool, savedCount: Int,
                        activeCount: Int,
                        libraryCovered: Bool = true,
                        signingDirect: Bool = false) -> HomeTokenStatus {
        if unsandboxed { return .notNeeded }
        if signingDirect { return .notNeededForSigning }
        if activeCount > 0 {
            return libraryCovered
                ? .usable
                : .partial(coveredCount: activeCount)
        }
        if savedCount == 0 { return .notImported }
        return .stale
    }

    var label: String {
        switch self {
        case .notNeeded:
            return LilaCopy.localized("无需令牌", "No token needed")
        case .notNeededForSigning:
            return LilaCopy.localized("当前签名无需令牌",
                                      "Current signing needs no token")
        case .usable:
            return LilaCopy.localized("已导入可用", "Imported, usable")
        case .partial(let coveredCount):
            // The count stays for diagnostics, but the label no
            // longer nags about the Library path: upgraders kept
            // meeting the old "covers N paths, missing Library —
            // go regenerate a Library token" prompt even though
            // the state needs no action from them (feedback #4).
            // Feature-level gating still reports the real reason
            // where a specific path is actually required.
            return LilaCopy.localized("已导入，覆盖 \(coveredCount) 个路径",
                                      "Imported, covers \(coveredCount) path(s)")
        case .notImported:
            return LilaCopy.localized("未导入", "Not imported")
        case .stale:
            return LilaCopy.localized("已失效，需重新生成", "Stale, regenerate")
        case .unchecked:
            return LilaCopy.localized("未检查", "Not checked")
        }
    }

    /// The ONE token-health table every layer reads: the home
    /// card's dot, the capability annotation's token signal
    /// (`FeatureCapabilitySignals.hotd0gTokenUsable`) and the
    /// gate mapping (`CapabilityGate.mapToken`) all derive
    /// from this verdict and must not re-derive their own —
    /// `.partial` in particular is neutral here (a live token
    /// whose set does not cover the Library root), so no layer
    /// may present it as an import-the-token prerequisite.
    var isHealthy: Bool? {
        switch self {
        case .notNeeded, .usable: return true
        case .notImported, .stale: return false
        // Neutral: no red dot for a state that needs no action.
        case .notNeededForSigning, .partial, .unchecked: return nil
        }
    }

    /// True when the value text renders muted grey instead of
    /// the standard ink: the direct-signing case, where the
    /// token row is informational only.
    var displaysMuted: Bool {
        self == .notNeededForSigning
    }
}

/// How the running build is signed, classified from the embedded
/// entitlements only. Free vs paid development signing cannot be
/// told apart from entitlements alone, so the short-expiry
/// get-task-allow case is labelled 免费/开发签 with the evidence
/// (7-day class expiry) rather than asserted as certainly free.
enum HomeSigningMethod: Equatable {
    case wildcard
    case randomBundle
    case boundBundle
    case freeOrDev
    case unread

    var label: String {
        switch self {
        case .wildcard:
            return LilaCopy.localized("通配证书", "Wildcard certificate")
        case .randomBundle:
            return LilaCopy.localized("随机包名证书", "Random-bundle certificate")
        case .boundBundle:
            return LilaCopy.localized("绑定包名证书", "Bound-bundle certificate")
        case .freeOrDev:
            return LilaCopy.localized("免费/开发签", "Free/dev signing")
        case .unread:
            return LilaCopy.localized("签名方式未读取到", "Signing method unread")
        }
    }

    /// True when this signing lets the hotd0g shim grant access
    /// by itself, with no blobswap token in the loop: a wildcard
    /// profile matches any bundle id, a bound-bundle profile
    /// matches this app exactly, and free/dev signing registers
    /// an app id that matches this app under the user's own
    /// development identity — in all three the helper service
    /// accepts the connection directly. A random-bundle
    /// certificate, whose profile app id does not match the
    /// installed bundle id, is the only case that must go
    /// through a pasted token.
    var grantsWithoutToken: Bool {
        self == .wildcard || self == .boundBundle || self == .freeOrDev
    }
}

/// Which real expiry the home card is showing. The installed
/// package receipt is preferred; when an externally signed
/// (random-bundle) install leaves no readable receipt, the
/// saved signing material's expiry is shown instead and
/// labelled as saved material, never as the package expiry.
enum HomeExpirySource: Equatable {
    case installedPackage
    case savedCertificate
    case savedProfile

    /// Pure fallback chain, unit-testable without a device.
    static func resolve(installed: Date?, savedCertificate: Date?,
                        savedProfile: Date?) -> (date: Date, source: HomeExpirySource)? {
        if let installed { return (installed, .installedPackage) }
        switch (savedCertificate, savedProfile) {
        case let (cert?, profile?):
            return cert <= profile ? (cert, .savedCertificate)
                                   : (profile, .savedProfile)
        case let (cert?, nil): return (cert, .savedCertificate)
        case let (nil, profile?): return (profile, .savedProfile)
        case (nil, nil): return nil
        }
    }
}

/// Evidence for the running install. Never infer device access from a
/// certificate, or a working VPN from a main-app entitlement alone.
enum HomeGrant: Equatable, Sendable {
    case effective, declared, notDeclared, missing, unread, notBundled

    static func assess(effective: Bool?, signed: Bool?, signatureRead: Bool) -> Self {
        if let effective { return effective ? .effective : .missing }
        if let signed { return signed ? .declared : .notDeclared }
        return signatureRead ? .notDeclared : .unread
    }

    var absent: Bool { self == .missing || self == .notDeclared }

    var label: String {
        switch self {
        case .effective: return LilaCopy.localized("系统已授予", "Granted by system")
        case .declared: return LilaCopy.localized("签名已声明", "Declared in signature")
        case .notDeclared: return LilaCopy.localized("签名未声明", "Not declared in signature")
        case .missing: return LilaCopy.localized("系统未授予", "Not granted by system")
        case .unread: return LilaCopy.localized("未读取到", "Unknown")
        case .notBundled: return LilaCopy.localized("未包含扩展", "Extension not bundled")
        }
    }
}

/// Compare each embedded signature to the host. A matching group name is
/// evidence about declarations, not proof that a container can be opened.
enum HomeGroupLink: Equatable, Sendable {
    case matched, mismatch, unsupported, unread, notBundled

    var label: String {
        switch self {
        case .matched: return LilaCopy.localized("组名匹配", "Group ID matches")
        case .mismatch: return LilaCopy.localized("无共同组", "No common group")
        case .unsupported: return LilaCopy.localized("本机未确认可用容器", "Container access unconfirmed")
        case .unread: return LilaCopy.localized("未读取到", "Unknown")
        case .notBundled: return LilaCopy.localized("未包含扩展", "Extension not bundled")
        }
    }
}

struct HomeInstalledGrants: Equatable, Sendable {
    var siri: HomeGrant = .unread
    var health: HomeGrant = .unread
    var mainVPN: HomeGrant = .unread
    var tunnel: HomeGrant = .unread
    var sharedGroup: HomeGrant = .unread
    var shareLink: HomeGroupLink = .unread
    var tunnelLink: HomeGroupLink = .notBundled
    var widgetLink: HomeGroupLink = .notBundled
    var shareContainerCount = 0
    var tunnelContainerCount = 0
    var widgetContainerCount = 0
    private(set) var distinctContainerCount: Int? = nil

    // One physical group can serve multiple extensions. Only keep counts
    // in the UI snapshot, never the group identifiers or container paths.
    mutating func recordReachableGroups(share: Set<String>, tunnel: Set<String>, widget: Set<String>) {
        let sharing: Set<String> = shareLink == .matched ? share : []
        let vpn: Set<String> = tunnelLink == .matched ? tunnel : []
        let widgets: Set<String> = widgetLink == .matched ? widget : []
        shareContainerCount = sharing.count
        tunnelContainerCount = vpn.count
        widgetContainerCount = widgets.count
        let confirmed = sharing.union(vpn).union(widgets).count
        let noPair = [shareLink, tunnelLink, widgetLink].allSatisfy {
            $0 == .mismatch || $0 == .notBundled
        }
        // A failed probe is not evidence that the installed set is empty.
        distinctContainerCount = confirmed > 0 || noPair ? confirmed : nil
    }

    static let groupsKey = "com.apple.security.application-groups"

    func routeLabel(_ link: HomeGroupLink, count: Int) -> String {
        if link == .mismatch { return link.label + " · 0" }
        guard link == .matched, count > 0 else { return link.label }
        return LilaCopy.localized("本机可达", "Reachable here") + " · \(count)"
    }

    static func appGroups(_ values: [String]) -> Set<String> {
        InstalledGroupPlan.validGroups(values)
    }

    static func groupLink(host: Set<String>?, embedded: Bool,
                          signature: [String: Any]?, eligible: Set<String>? = nil) -> HomeGroupLink {
        guard embedded else { return .notBundled }
        guard let host, let signature else { return .unread }
        let groups = appGroups(signature[groupsKey] as? [String] ?? [])
        let common = host.intersection(groups)
        if common.isEmpty { return .mismatch }
        if let eligible, common.isDisjoint(with: eligible) { return .unsupported }
        return .matched
    }

    // Retry incomplete readings on foreground, not when a feature really is absent.
    var hasUnreadEvidence: Bool {
        [siri, health, mainVPN, tunnel, sharedGroup].contains(.unread) ||
        [shareLink, tunnelLink, widgetLink].contains(.unread)
    }

    static let tunnelKey = "com.apple.developer.networking.networkextension"

    static func tunnelGrant(embedded: Bool, entitlements: [String: Any]?) -> HomeGrant {
        guard embedded else { return .notBundled }
        let types = entitlements?[tunnelKey] as? [String]
        return .assess(effective: nil, signed: types?.contains("packet-tunnel-provider"),
                       signatureRead: entitlements != nil)
    }

    static func read(_ signature: [String: Any]?) -> Self {
        func boolGrant(_ key: String) -> HomeGrant {
            .assess(effective: GXEntitlementsReader.effectiveEntitlementValue(forKey: key) as? Bool,
                    signed: signature?[key] as? Bool, signatureRead: signature != nil)
        }
        let effectiveVPN = GXEntitlementsReader.effectiveEntitlementValue(forKey: tunnelKey) as? [String]
        let effectiveGroups = (GXEntitlementsReader.effectiveEntitlementValue(forKey: groupsKey) as? [String]).map(appGroups)
        let signedGroups = signature.map { appGroups($0[groupsKey] as? [String] ?? []) }
        let host = effectiveGroups ?? signedGroups
        // Re-signing can change a bundle's filename. Identify each embedded
        // extension by its public extension point, never by a profile's label.
        let pluginRoot = Bundle.main.builtInPlugInsURL
        let plugins = pluginRoot.flatMap {
            try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)
        }
        let pointByName = [
            "LilaShiftPacketTunnel.appex": "com.apple.networkextension.packet-tunnel",
            "GestaltXShare.appex": "com.apple.share-services",
            "LilaShiftWidgets.appex": "com.apple.widgetkit-extension"
        ]
        func component(_ name: String) -> (present: Bool, signature: [String: Any]?) {
            guard let point = pointByName[name] else { return (true, nil) }
            guard let plugins else {
                let unread = pluginRoot.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                return (unread, nil)
            }
            let candidates = plugins.filter { url in
                guard url.pathExtension == "appex",
                      let ext = Bundle(url: url)?.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
                else { return false }
                return ext["NSExtensionPointIdentifier"] as? String == point
            }
            if let expected = plugins.first(where: { $0.lastPathComponent == name }),
               !candidates.contains(expected) { return (true, nil) }
            guard candidates.count == 1, let url = candidates.first else {
                // Ambiguous matches are unread, not evidence of a grant.
                return (!candidates.isEmpty, nil)
            }
            guard let executable = Bundle(url: url)?.executableURL,
                  let bytes = try? Data(contentsOf: executable, options: .mappedIfSafe) else { return (true, nil) }
            return (true, GXEntitlementsReader.entitlements(inMachOData: bytes) as? [String: Any])
        }
        let provider = component("LilaShiftPacketTunnel.appex")
        let share = component("GestaltXShare.appex")
        let widget = component("LilaShiftWidgets.appex")
        let shareRoutes = InstalledAppGroups.ids(for: .share)
        let tunnelRoutes = InstalledAppGroups.ids(for: .tunnel)
        let widgetRoutes = InstalledAppGroups.ids(for: .widget)
        var result = Self(
            siri: boolGrant("com.apple.developer.siri"),
            health: boolGrant("com.apple.developer.healthkit"),
            mainVPN: .assess(effective: effectiveVPN?.contains("packet-tunnel-provider"),
                             signed: (signature?[tunnelKey] as? [String])?.contains("packet-tunnel-provider"),
                             signatureRead: signature != nil),
            tunnel: tunnelGrant(embedded: provider.present, entitlements: provider.signature),
            sharedGroup: .assess(effective: effectiveGroups.map { !$0.isEmpty },
                                 signed: signedGroups.map { !$0.isEmpty }, signatureRead: signature != nil),
            shareLink: groupLink(host: host, embedded: share.present, signature: share.signature,
                                 eligible: shareRoutes),
            tunnelLink: groupLink(host: host, embedded: provider.present, signature: provider.signature,
                                  eligible: tunnelRoutes),
            widgetLink: groupLink(host: host, embedded: widget.present, signature: widget.signature,
                                  eligible: widgetRoutes))
        result.recordReachableGroups(share: shareRoutes, tunnel: tunnelRoutes, widget: widgetRoutes)
        return result
    }

    func summary(matches: Bool?) -> String {
        if matches == false { return LilaCopy.localized("包名不一致", "Bundle ID mismatch") }
        // Siri is an independent entitlement, not a diagnosis of a failed read.
        if tunnel != .notBundled && (mainVPN.absent || tunnel.absent) {
            return LilaCopy.localized("VPN 权限不全", "VPN entitlement missing")
        }
        if sharedGroup.absent { return LilaCopy.localized("缺少共享组", "Missing App Group") }
        if shareLink == .notBundled { return LilaCopy.localized("缺少分享扩展", "Share extension missing") }
        let links = [shareLink, tunnelLink, widgetLink]
        if widgetLink == .mismatch && shareLink == .matched &&
            (tunnel == .notBundled || tunnelLink == .matched) {
            return LilaCopy.localized("小组件共享组不匹配", "Widget App Group mismatch")
        }
        if links.contains(.unsupported) {
            return LilaCopy.localized("扩展共享容器待确认", "Check extension containers")
        }
        if links.contains(.mismatch) {
            return LilaCopy.localized("共享组不匹配", "App Group mismatch")
        }
        if matches == nil || sharedGroup == .unread || links.contains(.unread) ||
            (tunnel != .notBundled && (mainVPN == .unread || tunnel == .unread)) {
            return LilaCopy.localized("部分未读取", "Some checks unavailable")
        }
        return tunnel == .notBundled
            ? LilaCopy.localized("不含隧道", "No tunnel")
            : LilaCopy.localized("VPN 与共享组已声明", "VPN & groups declared")
    }
}

/// One real reading of token + certificate state.
struct HomeTokenCertSnapshot: Equatable {
    var token: HomeTokenStatus = .unchecked
    var grants = HomeInstalledGrants()
    var method: HomeSigningMethod = .unread
    /// Signed application-identifier bundle part vs this app.
    var bundleMatches: Bool?
    var siri: Bool?
    var packetTunnel: Bool?
    var healthKit: Bool?
    /// Displayed expiry: installed receipt when readable,
    /// otherwise the saved certificate/profile expiry.
    var expiry: Date?
    var expirySource: HomeExpirySource?
    /// True once a reading has landed (vs the initial placeholder).
    var checked = false

    /// Classify certificate state from embedded entitlements.
    /// Pure: unit tests feed dictionaries directly.
    static func classify(entitlements: [String: Any]?,
                         bundleID: String,
                         expiry: Date?,
                         savedCertificateExpiry: Date? = nil,
                         savedProfileExpiry: Date? = nil,
                         now: Date = Date()) -> HomeTokenCertSnapshot {
        var snap = HomeTokenCertSnapshot()
        if let resolved = HomeExpirySource.resolve(
            installed: expiry, savedCertificate: savedCertificateExpiry,
            savedProfile: savedProfileExpiry) {
            snap.expiry = resolved.date
            snap.expirySource = resolved.source
        }
        snap.checked = true
        guard let entitlements else { return snap }

        snap.siri = entitlements["com.apple.developer.siri"] as? Bool
        if let network = entitlements[
            "com.apple.developer.networking.networkextension"] as? [String] {
            snap.packetTunnel = network.contains("packet-tunnel-provider")
        } else if entitlements[
            "com.apple.developer.networking.networkextension"] != nil {
            snap.packetTunnel = false
        }
        // Entitlements were read (the unread case returned
        // above): a missing HealthKit key is a measured
        // "not granted", not an unread — the same distinction
        // BeautifyCenter's classification already makes, so a
        // certificate without HealthKit resolves to a verdict
        // instead of staying undetermined forever.
        snap.healthKit = entitlements["com.apple.developer.healthkit"] as? Bool ?? false

        let appID = entitlements["application-identifier"] as? String
        let signedBundle = appID.flatMap { value -> String? in
            guard let dot = value.firstIndex(of: ".") else { return nil }
            return String(value[value.index(after: dot)...])
        }
        guard let signedBundle else { return snap }
        if signedBundle.contains("*") {
            let prefix = String(signedBundle.dropLast())
            let matches = !bundleID.isEmpty && (signedBundle == "*" ||
                (signedBundle.hasSuffix(".*") && !prefix.contains("*") &&
                 bundleID.hasPrefix(prefix) && bundleID.count > prefix.count))
            snap.method = matches ? .wildcard : .randomBundle
            snap.bundleMatches = matches
            return snap
        }
        snap.bundleMatches = signedBundle == bundleID
        if signedBundle != bundleID {
            snap.method = .randomBundle
            return snap
        }
        let getTaskAllow = entitlements["get-task-allow"] as? Bool ?? false
        // Free Personal Team receipts live about 7 days; a
        // get-task-allow build whose receipt dies within that
        // class is free/dev signing, not a paid bound cert.
        if getTaskAllow, let expiry,
           expiry.timeIntervalSince(now) <= 8 * 24 * 3600 {
            snap.method = .freeOrDev
        } else if getTaskAllow, expiry == nil {
            snap.method = .freeOrDev
        } else {
            snap.method = .boundBundle
        }
        return snap
    }
}

/// Reads token + certificate state off the main actor and keeps
/// the section current: refresh on appear, on return to
/// foreground, and whenever UserDefaults changes — token import
/// (manual or the clipboard auto-import) persists tokens there,
/// so the section updates the moment an import lands, wherever
/// it happened.
@MainActor
final class HomeTokenCertStatusModel: ObservableObject {
    @Published private(set) var snapshot = HomeTokenCertSnapshot()
    private var refreshTask: Task<Void, Never>?
    private var defaultsObserver: NSObjectProtocol?
    private var needsRefresh = false
    private var cachedSigningFacts: FixedSigningFacts?
    private var signatureRevision: UInt = 0

    func start() {
        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        refresh()
    }

    func stop() {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        needsRefresh = false
        refreshTask?.cancel()
        refreshTask = nil
    }

    /// A manual check retries even an earlier failed executable read. An
    /// older background pass must not overwrite a newer explicit request.
    func recheckSignature() async {
        InstalledAppGroups.invalidate()
        signatureRevision &+= 1
        cachedSigningFacts = nil
        refresh()
        await refreshTask?.value
    }

    func refreshOnForeground() {
        if let facts = cachedSigningFacts,
           !facts.signatureRead || facts.grants.hasUnreadEvidence ||
           [facts.grants.shareLink, facts.grants.tunnelLink, facts.grants.widgetLink].contains(.unsupported) {
            InstalledAppGroups.invalidate()
            signatureRevision &+= 1
            cachedSigningFacts = nil
        }
        refresh()
    }

    func refresh() {
        guard refreshTask == nil else { needsRefresh = true; return }
        refreshTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            repeat {
                self.needsRefresh = false
                let revision = self.signatureRevision
                let prior = self.cachedSigningFacts
                let center = SigningCenter.shared
                let overview = center.overviewStale ? nil : center.overview
                let (snap, facts) = await Task.detached(priority: .userInitiated) {
                    let facts = prior ?? Self.readSigningFacts()
                    let snap = Self.read(fixed: facts, expiry: overview?.installed?.expiry,
                                         savedCertificateExpiry: overview?.certificateExpiry,
                                         savedProfileExpiry: overview?.earliestProfileExpiry)
                    return (snap, facts)
                }.value
                guard !Task.isCancelled else { return }
                if revision == self.signatureRevision {
                    self.cachedSigningFacts = facts
                    if self.snapshot != snap { self.snapshot = snap }
                }
            } while self.needsRefresh
            self.refreshTask = nil
        }
    }

    // Reuse typed fields for ordinary defaults/overview notifications, not
    // the mapped executables, imported credentials or profile dictionaries.
    private struct FixedSigningFacts: Sendable {
        let applicationID: String?
        let development: Bool?
        let signatureRead: Bool
        let siri: Bool?
        let network: [String]?
        let health: Bool?
        let grants: HomeInstalledGrants

        var signature: [String: Any]? {
            guard signatureRead else { return nil }
            var values: [String: Any] = [:]
            if let applicationID { values["application-identifier"] = applicationID }
            if let development { values["get-task-allow"] = development }
            if let siri { values["com.apple.developer.siri"] = siri }
            if let network { values[HomeInstalledGrants.tunnelKey] = network }
            if let health { values["com.apple.developer.healthkit"] = health }
            return values
        }
    }

    private nonisolated static func readSigningFacts() -> FixedSigningFacts {
        var values: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable, options: .mappedIfSafe) {
            values = GXEntitlementsReader.entitlements(inMachOData: data) as? [String: Any]
        }
        return FixedSigningFacts(
            applicationID: values?["application-identifier"] as? String,
            development: values?["get-task-allow"] as? Bool,
            signatureRead: values != nil,
            siri: values?["com.apple.developer.siri"] as? Bool,
            network: values?[HomeInstalledGrants.tunnelKey] as? [String],
            health: values?["com.apple.developer.healthkit"] as? Bool,
            grants: HomeInstalledGrants.read(values))
    }

    private nonisolated static func read(fixed: FixedSigningFacts,
                                         expiry: Date?,
                                         savedCertificateExpiry: Date?,
                                         savedProfileExpiry: Date?) -> HomeTokenCertSnapshot {
        // Certificate first: the token verdict is tiered by the
        // signing method (a direct signing never reports a token
        // problem), so classification must land before the token
        // state is judged.
        var snap = HomeTokenCertSnapshot.classify(
            entitlements: fixed.signature,
            bundleID: Bundle.main.bundleIdentifier ?? "",
            expiry: expiry,
            savedCertificateExpiry: savedCertificateExpiry,
            savedProfileExpiry: savedProfileExpiry)

        snap.grants = fixed.grants
        // Token: actually consume the saved tokens (the same
        // re-consume the Facet probe performs on launch) so
        // "usable" means the kernel accepted them this process,
        // and a saved-but-rejected token reports stale instead
        // of pretending. This is not the Facet grant probe; no
        // system path is touched.
        if !Hotd0g.isUnsandboxed, Hotd0g.activeTokenPaths.isEmpty,
           !Hotd0g.savedTokenStrings.isEmpty {
            Hotd0g.consumeSavedTokens()
            if Hotd0g.activeTokenPaths.isEmpty {
                // One forced retry: the first pass may have raced
                // a transient refusal, and a stale verdict shown
                // on Home sends the user to regenerate a token
                // that might actually still work. consumeSavedTokens
                // no longer latches the signature on an all-failed
                // pass, and `force` bypasses the latch if an
                // earlier partial pass set it — either way this
                // recheck gets exactly one genuine second attempt.
                Hotd0g.consumeSavedTokens(force: true)
            }
        }
        snap.token = HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: Hotd0g.activeTokenPaths.count,
            libraryCovered: Hotd0g.hasTokenCoverage(
                for: "/private/var/mobile/Library"),
            signingDirect: snap.method.grantsWithoutToken)
        return snap
    }
}

/// Clipboard handoff to the token helper app.
///
/// The helper (bundle id com.fafa.lilashift.tokenhelper) registers
/// NO custom URL scheme — its generated Info.plist carries no
/// CFBundleURLTypes — and a re-sign renames its bundle id anyway,
/// so there is no stable handle to deep-link into. The honest
/// fallback is the clipboard: tapping 去重新生成 copies this
/// marker (deliberately not token-shaped, so the clipboard
/// auto-import verdict ignores it) and shows the steps. The user
/// opens the helper by hand, mints and copies a fresh token, and
/// switching back to LilaShift auto-imports it.
enum TokenHelperHandoff {
    static let regenerateMarker = "LilaShiftTokenHelper:regenerate"
}

/// The token/certificate section of the home version card — no
/// card chrome of its own. Tapping opens 签名体检 (which hosts
/// token import), so both states are one tap from their fix.
struct HomeTokenCertStatusSection: View {
    /// Snapshot hosts render a fixed placeholder and never read.
    let placeholder: Bool

    @ObservedObject var model: HomeTokenCertStatusModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showRegenerateGuide = false
    @State private var clipboardHint: String?

    private var snapshot: HomeTokenCertSnapshot {
        placeholder ? HomeTokenCertSnapshot() : model.snapshot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.small) {
            NavigationLink(value: AuroraCatalogRoute(featureID: "page.signingHealth")) {
                VStack(alignment: .leading, spacing: LilaSpacing.small) {
                    HStack(spacing: LilaSpacing.small) {
                        Label(LilaCopy.localized("令牌与证书", "Token & Certificate"),
                              systemImage: "key.horizontal")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(LilaColors.ink)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                            .accessibilityHidden(true)
                    }
                    HStack(alignment: .top, spacing: LilaSpacing.medium) {
                        stateColumn(
                            title: LilaCopy.localized("令牌", "Token"),
                            value: snapshot.token.label,
                            healthy: snapshot.token.isHealthy,
                            mutedValue: snapshot.token.displaysMuted)
                        stateColumn(
                            title: LilaCopy.localized("证书", "Certificate"),
                            value: certificateText,
                            healthy: certificateHealthy)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aurora-token-cert-status")
            .accessibilityLabel(accessibilityText)
            if showsRegenerateGuide {
                regenerateGuide
            }
            if let clipboardHint {
                Text(clipboardHint)
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning from the helper app after copying a token:
            // re-read so an auto-import (or a stale token) shows
            // immediately instead of on the next cold launch.
            if phase == .active, !placeholder {
                checkClipboardForToken()
                model.refreshOnForeground()
            }
        }
        .alert(
            LilaCopy.localized("去令牌助手重新生成", "Regenerate in the token helper"),
            isPresented: $showRegenerateGuide
        ) {
            Button(LilaCopy.localized("好，去打开助手", "OK, open the helper")) { }
        } message: {
            Text(LilaCopy.localized(
                "令牌助手没有可直达的入口，请手动打开桌面上的「紫序令牌助手」：重新生成令牌，点「复制全部令牌」，再切回紫序即可自动导入。重启后令牌失效是常态，不是故障。",
                "The token helper cannot be deep-linked; open “紫序令牌助手” from the home screen yourself: generate a fresh token, tap copy-all, then switch back to LilaShift and it imports automatically. Tokens dying at reboot is normal, not a failure."))
        }
    }

    /// Random-bundle signing + a stale token is the one case
    /// where the user must leave for the helper app. Bound /
    /// wildcard signings never see this (their token row reads
    /// 当前签名无需令牌), and neither does a healthy token.
    private var showsRegenerateGuide: Bool {
        !placeholder && snapshot.checked
            && snapshot.method == .randomBundle
            && snapshot.token == .stale
    }

    private var regenerateGuide: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            Text(LilaCopy.localized(
                "重启后令牌失效是常态，不是故障，重新生成即可。",
                "Tokens expiring at reboot is normal, not a failure — just regenerate."))
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                // No URL scheme exists on the helper (see
                // TokenHelperHandoff), so this copies the marker
                // and shows the manual steps instead of faking a
                // direct jump.
                UIPasteboard.general.string =
                    TokenHelperHandoff.regenerateMarker
                showRegenerateGuide = true
            } label: {
                Label(LilaCopy.localized("去重新生成", "Regenerate"),
                      systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("aurora-token-regenerate")
        }
    }

    /// Foreground clipboard check (60000006 item 9b): the
    /// recognition/import machinery already lives in
    /// FacetModuleModel.autoImportTokenFromClipboard — it is
    /// changeCount-gated (reads at most once per clipboard
    /// change) and its verdict only fires on tokens that differ
    /// from the saved set, so returning to Home never nags.
    /// Until now only the Facet gate and the import sheet ran
    /// it; Home is where the user actually lands after copying
    /// in the helper, so run it here too and surface the result
    /// as one quiet line (imported count, or the failure reason).
    private func checkClipboardForToken() {
        switch FacetModuleModel.shared.autoImportTokenFromClipboard() {
        case .silent:
            break
        case .imported(let count):
            clipboardHint = LilaCopy.localized(
                "已自动识别并导入 \(count) 个新令牌。",
                "Auto-detected and imported \(count) new token(s).")
        case .failed(let message):
            clipboardHint = message
        }
    }

    private func stateColumn(title: String, value: String,
                             healthy: Bool?,
                             mutedValue: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: LilaSpacing.xSmall) {
                Circle()
                    .fill(dotColor(healthy))
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(LilaColors.muted)
            }
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(mutedValue ? LilaColors.muted
                                             : LilaColors.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dotColor(_ healthy: Bool?) -> Color {
        switch healthy {
        case true: return LilaColors.success
        case false: return LilaColors.error
        case nil: return LilaColors.muted
        }
    }

    private var certificateText: String {
        guard snapshot.checked else {
            return LilaCopy.localized("未检查", "Not checked")
        }
        var parts = [snapshot.method.label]
        if let matches = snapshot.bundleMatches {
            parts.append(matches
                ? LilaCopy.localized("包名一致", "Bundle ID matches")
                : LilaCopy.localized("包名不一致", "Bundle ID mismatch"))
        }
        if let expiry = snapshot.expiry {
            let prefix: String
            switch snapshot.expirySource {
            case .savedCertificate:
                prefix = LilaCopy.localized("已保存证书到期 ", "Saved certificate expires ")
            case .savedProfile:
                prefix = LilaCopy.localized("已保存描述文件到期 ", "Saved profile expires ")
            case .installedPackage, nil:
                prefix = LilaCopy.localized("到期 ", "Expires ")
            }
            parts.append(prefix
                + expiry.formatted(date: .abbreviated, time: .omitted))
        } else {
            parts.append(LilaCopy.localized("到期未读取到", "Expiry unread"))
        }
        return parts.joined(separator: " · ")
    }

    private var certificateHealthy: Bool? {
        guard snapshot.checked, snapshot.method != .unread else { return nil }
        if snapshot.bundleMatches == false { return false }
        guard snapshot.expirySource == .installedPackage, let expiry = snapshot.expiry else { return nil }
        return expiry > Date()
    }

    private var accessibilityText: String {
        LilaCopy.localized("令牌与证书状态：令牌", "Token and certificate status: token ")
            + snapshot.token.label
            + LilaCopy.localized("，证书", ", certificate ")
            + certificateText
    }
}
