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
    /// `libraryCovered` defaults to true so callers that cannot
    /// observe root coverage (the capability annotation) keep
    /// their previous semantics; the home card and 签名体检 pass
    /// the real `Hotd0g.hasTokenCoverage` result, because a
    /// token set without Library made the old any-path verdict
    /// declare "全部功能可正常使用" while every Facet tool was
    /// in fact gated off.
    static func verdict(unsandboxed: Bool, savedCount: Int,
                        activeCount: Int,
                        libraryCovered: Bool = true) -> HomeTokenStatus {
        if unsandboxed { return .notNeeded }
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
        case .usable:
            return LilaCopy.localized("已导入可用", "Imported, usable")
        case .partial(let coveredCount):
            return LilaCopy.localized("已导入，覆盖 \(coveredCount) 个路径，缺 Library",
                                      "Imported, covers \(coveredCount) path(s), missing Library")
        case .notImported:
            return LilaCopy.localized("未导入", "Not imported")
        case .stale:
            return LilaCopy.localized("已失效，需重新生成", "Stale, regenerate")
        case .unchecked:
            return LilaCopy.localized("未检查", "Not checked")
        }
    }

    var isHealthy: Bool? {
        switch self {
        case .notNeeded, .usable: return true
        case .notImported, .stale: return false
        case .partial, .unchecked: return nil
        }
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

/// One real reading of token + certificate state.
struct HomeTokenCertSnapshot: Equatable {
    var token: HomeTokenStatus = .unchecked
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
        snap.healthKit = entitlements["com.apple.developer.healthkit"] as? Bool

        let appID = entitlements["application-identifier"] as? String
        let signedBundle = appID.flatMap { value -> String? in
            guard let dot = value.firstIndex(of: ".") else { return nil }
            return String(value[value.index(after: dot)...])
        }
        guard let signedBundle else { return snap }
        if signedBundle.contains("*") {
            snap.method = .wildcard
            snap.bundleMatches = true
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
        refreshTask?.cancel()
        refreshTask = nil
    }

    func refresh() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            let overview = try? await SigningWorker().overview()
            let snap = await Task.detached(priority: .userInitiated) {
                Self.read(expiry: overview?.installed?.expiry,
                          savedCertificateExpiry: overview?.certificateExpiry,
                          savedProfileExpiry: overview?.earliestProfileExpiry)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.refreshTask = nil
            if self.snapshot != snap { self.snapshot = snap }
        }
    }

    private nonisolated static func read(expiry: Date?,
                                         savedCertificateExpiry: Date?,
                                         savedProfileExpiry: Date?) -> HomeTokenCertSnapshot {
        // Token: actually consume the saved tokens (the same
        // re-consume the Facet probe performs on launch) so
        // "usable" means the kernel accepted them this process,
        // and a saved-but-rejected token reports stale instead
        // of pretending. This is not the Facet grant probe; no
        // system path is touched.
        if !Hotd0g.isUnsandboxed, Hotd0g.activeTokenPaths.isEmpty,
           !Hotd0g.savedTokenStrings.isEmpty {
            Hotd0g.consumeSavedTokens()
        }
        let token = HomeTokenStatus.verdict(
            unsandboxed: Hotd0g.isUnsandboxed,
            savedCount: Hotd0g.savedTokenStrings.count,
            activeCount: Hotd0g.activeTokenPaths.count,
            libraryCovered: Hotd0g.hasTokenCoverage(
                for: "/private/var/mobile/Library"))

        var entitlements: [String: Any]?
        if let executable = Bundle.main.executableURL,
           let data = try? Data(contentsOf: executable) {
            entitlements = GXEntitlementsReader.entitlements(inMachOData: data)
                as? [String: Any]
        }
        var snap = HomeTokenCertSnapshot.classify(
            entitlements: entitlements,
            bundleID: Bundle.main.bundleIdentifier ?? "",
            expiry: expiry,
            savedCertificateExpiry: savedCertificateExpiry,
            savedProfileExpiry: savedProfileExpiry)
        snap.token = token
        return snap
    }
}

/// The token/certificate section of the home version card — no
/// card chrome of its own. Tapping opens 签名体检 (which hosts
/// token import), so both states are one tap from their fix.
struct HomeTokenCertStatusSection: View {
    /// Snapshot hosts render a fixed placeholder and never read.
    let placeholder: Bool

    @StateObject private var model = HomeTokenCertStatusModel()
    @Environment(\.scenePhase) private var scenePhase

    private var snapshot: HomeTokenCertSnapshot {
        placeholder ? HomeTokenCertSnapshot() : model.snapshot
    }

    var body: some View {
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
                        healthy: snapshot.token.isHealthy)
                    stateColumn(
                        title: LilaCopy.localized("证书", "Certificate"),
                        value: certificateText,
                        healthy: certificateHealthy)
                }
                permissionChips
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("aurora-token-cert-status")
        .accessibilityLabel(accessibilityText)
        .onAppear { if !placeholder { model.start() } }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { _, phase in
            // Returning from the helper app after copying a token:
            // re-read so an auto-import (or a stale token) shows
            // immediately instead of on the next cold launch.
            if phase == .active, !placeholder { model.refresh() }
        }
    }

    private func stateColumn(title: String, value: String,
                             healthy: Bool?) -> some View {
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
                .foregroundStyle(LilaColors.ink)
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
        if let expiry = snapshot.expiry, expiry < Date() { return false }
        return true
    }

    private var permissionChips: some View {
        HStack(spacing: LilaSpacing.small) {
            chip("Siri", snapshot.siri)
            chip("packet-tunnel", snapshot.packetTunnel)
            chip("HealthKit", snapshot.healthKit)
            Spacer(minLength: 0)
        }
        .font(.caption)
    }

    private func chip(_ name: String, _ present: Bool?) -> some View {
        let symbol = present == nil ? "minus.circle"
            : (present! ? "checkmark.circle.fill" : "xmark.circle.fill")
        let text = present == nil
            ? name + LilaCopy.localized(" 未读取到", " unread")
            : name + (present!
                ? LilaCopy.localized(" 有", " yes")
                : LilaCopy.localized(" 无", " no"))
        return Label(text, systemImage: symbol)
            .foregroundStyle(present == nil ? LilaColors.muted
                : (present! ? LilaColors.success : LilaColors.error))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var accessibilityText: String {
        LilaCopy.localized("令牌与证书状态：令牌", "Token and certificate status: token ")
            + snapshot.token.label
            + LilaCopy.localized("，证书", ", certificate ")
            + certificateText
    }
}
