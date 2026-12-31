// SPDX-License-Identifier: GPL-3.0-only
//
//  PermissionOverview.swift
//  权限总览的判定核心：一处收敛，不再三处各判。
//
//  The one place permission verdicts are assembled. Three
//  surfaces used to judge overlapping facts on their own — the
//  signing health page (installed package), the certificate
//  capability page (saved material) and the feature gates —
//  and they could disagree (the site checker once compared a
//  partner-line package against our own group name and
//  reported it missing). This builder merges the two measured
//  readings those pages already take:
//
//  - the INSTALLED package's effective grants
//    (HomeTokenCertSnapshot / HomeInstalledGrants: SecTask
//    effective values first, embedded signature second), and
//  - the SAVED material's measured capabilities
//    (SigningPolicy.Capabilities / CapabilityFacts, computed
//    by the worker from the parsed profiles themselves),
//
//  plus the cloud-backup family rule from
//  CloudBackupSigningScope — the same rule the backup gate
//  uses, so the overview can never call a partner-line device
//  unqualified while the backup feature accepts it.
//
//  Nothing here reads source-declared entitlements or guesses:
//  an input that could not be read yields .unknown, never a
//  pass. Pages render this list; they do not re-judge.
//

import Foundation
import SigningEngine
import SwiftUI

enum PermissionState: String, Sendable {
    case granted
    case missing
    case notApplicable
    case unknown
}

struct PermissionItem: Identifiable, Sendable {
    let id: String
    let title: String
    let state: PermissionState
    /// What was actually measured, in plain words.
    let detail: String
    /// The concrete features that stop working while this is
    /// missing — named features, never boilerplate. Empty
    /// unless state == .missing.
    let impact: String
}

enum PermissionOverviewBuilder {
    struct Inputs {
        var snapshot: HomeTokenCertSnapshot
        var capabilities: SigningPolicy.Capabilities?
        var facts: SigningPolicy.CapabilityFacts?
        var certificateExpiry: Date?
        var certificateUnreadable: Bool
        var profileCount: Int
        var signedGroups: [String]
        var isFreePackage: Bool
        var now: Date
    }

    static func build(_ inputs: Inputs) -> [PermissionItem] {
        [vpnItem(inputs),
         groupItem(id: "groups.share", title: signCopy("共享组 · 分享扩展", "App Group · Share extension"),
                   link: inputs.snapshot.grants.shareLink, inputs: inputs,
                   impact: signCopy("从其他应用分享文件进紫序用不了，文件选择器导入不受影响。",
                                    "Sharing files into LilaShift from other apps is unavailable; importing through the file picker still works.")),
         groupItem(id: "groups.tunnel", title: signCopy("共享组 · 隧道扩展", "App Group · Tunnel extension"),
                   link: inputs.snapshot.grants.tunnelLink, inputs: inputs,
                   impact: signCopy("隧道扩展与主程序之间的数据共享用不了，VPN 连接可能起不来或状态不同步。",
                                    "Data sharing between the tunnel extension and the app is unavailable; VPN may fail to start or drift out of sync.")),
         groupItem(id: "groups.widget", title: signCopy("共享组 · 小组件", "App Group · Widgets"),
                   link: inputs.snapshot.grants.widgetLink, inputs: inputs,
                   impact: signCopy("只影响小组件与主程序的数据共享，其他功能不受影响。",
                                    "Only widget-to-app data sharing is affected; nothing else depends on this group.")),
         profileTypeItem(inputs),
         certificateExpiryItem(inputs),
         materialItem(id: "material.deviceCoverage",
                      title: signCopy("描述文件覆盖本机", "Profiles cover this device"),
                      value: inputs.capabilities?.deviceAuthorized, inputs: inputs,
                      grantedDetail: signCopy("已导入的描述文件包含本机，或为全设备描述文件。",
                                              "The imported profiles include this device, or provision all devices."),
                      missingDetail: signCopy("已导入的描述文件未确认包含本机。",
                                              "The imported profiles are not confirmed to include this device."),
                      impact: signCopy("用这份资料签出的包装不到这台设备上。",
                                       "Packages signed with this material will not install on this device.")),
         materialItem(id: "material.appSigning",
                      title: signCopy("给其他应用签名", "Signing other apps"),
                      value: inputs.capabilities?.appSigning, inputs: inputs,
                      grantedDetail: signCopy("证书有效，且有匹配本机、未过期的描述文件。",
                                              "The certificate is valid and a matching, unexpired profile covers this device."),
                      missingDetail: signCopy("证书无效，或没有匹配本机且未过期的描述文件。",
                                              "The certificate is invalid, or no matching unexpired profile covers this device."),
                      impact: signCopy("签名中心签不了其他应用。",
                                       "The signing centre cannot sign other apps.")),
         materialItem(id: "material.selfRenewal",
                      title: signCopy("自身续签", "Self-renewal"),
                      value: inputs.capabilities?.selfRenewal, inputs: inputs,
                      grantedDetail: signCopy("已导入的描述文件覆盖当前安装包全部组件且能延长有效期。",
                                              "The imported profiles cover every component of this package and extend its expiry."),
                      missingDetail: signCopy("已导入的描述文件未覆盖当前安装包全部组件，或不能延长有效期。",
                                              "The imported profiles do not cover every component of this package, or cannot extend its expiry."),
                      impact: signCopy("到期后不能自动续签，要手动重新签名安装。",
                                       "Renewal cannot run automatically; re-signing and reinstalling by hand is required at expiry.")),
         cloudBackupItem(inputs)]
    }

    // MARK: - Installed-package items

    private static func vpnItem(_ inputs: Inputs) -> PermissionItem {
        let title = signCopy("系统 VPN / 隧道", "System VPN / tunnel")
        let impact = signCopy("VPN 连接、节点连接和虚拟定位用不了。",
                              "VPN, node connections and virtual location are unavailable.")
        if inputs.isFreePackage {
            return PermissionItem(
                id: "vpn", title: title, state: .notApplicable,
                detail: signCopy("Free 包不含隧道扩展，本项不适用；节点与订阅仍可管理。",
                                 "The Free package bundles no tunnel extension, so this does not apply; nodes and subscriptions still work."),
                impact: "")
        }
        let main = inputs.snapshot.grants.mainVPN
        let tunnel = inputs.snapshot.grants.tunnel
        if tunnel == .notBundled {
            return PermissionItem(
                id: "vpn", title: title, state: .missing,
                detail: signCopy("当前安装包里没有隧道扩展。",
                                 "This installed package contains no tunnel extension."),
                impact: impact)
        }
        let state: PermissionState
        if main.absent || tunnel.absent {
            state = .missing
        } else if main == .unread || tunnel == .unread {
            state = .unknown
        } else {
            state = .granted
        }
        let detail: String
        switch state {
        case .granted:
            detail = signCopy("主程序与隧道扩展都实测授予 packet-tunnel-provider。",
                              "Both the app and the tunnel extension measurably hold packet-tunnel-provider.")
        case .missing:
            detail = signCopy("当前证书未授予 packet-tunnel-provider（通配描述文件通常不授予）。",
                              "This certificate does not grant packet-tunnel-provider (wildcard profiles usually do not).")
        case .unknown:
            detail = signCopy("隧道权限这次没有读全，下拉刷新可重试。",
                              "The tunnel grant could not be fully read this time; pull to refresh to retry.")
        case .notApplicable:
            detail = ""
        }
        return PermissionItem(id: "vpn", title: title, state: state,
                              detail: detail, impact: state == .missing ? impact : "")
    }

    /// How the signed groups read as a signing-line family, so
    /// a partner-line device sees its five random groups
    /// reported as the normal grant they are — never compared
    /// against another line's fixed group name.
    static func groupFamilyDescription(signedGroups: [String]) -> String {
        if let prefix = CloudBackupSigningScope.partnerFamilyPrefix(signedGroups: signedGroups) {
            let count = signedGroups.filter { $0.hasPrefix(prefix) }.count
            return signCopy("合作线签名：\(count) 个组同属一个随机家族（\(prefix)…），属正常授予。",
                            "Partner-line signing: \(count) groups share one random family (\(prefix)…), which is the normal grant for that line.")
        }
        if signedGroups.contains("group.com.yifansun.aurora") {
            return signCopy("官网直装线组 group.com.yifansun.aurora。",
                            "Direct-install line group group.com.yifansun.aurora.")
        }
        if signedGroups.contains("group.com.fafa.lilashift.aurora") {
            return signCopy("自声明组 group.com.fafa.lilashift.aurora。",
                            "Self-declared group group.com.fafa.lilashift.aurora.")
        }
        if signedGroups.isEmpty {
            return signCopy("当前安装包没有声明任何共享组。",
                            "This installed package declares no App Groups.")
        }
        return signCopy("已声明 \(signedGroups.count) 个共享组。",
                        "\(signedGroups.count) App Groups declared.")
    }

    private static func groupItem(id: String, title: String, link: HomeGroupLink,
                                  inputs: Inputs, impact: String) -> PermissionItem {
        let state: PermissionState
        switch link {
        case .matched: state = .granted
        case .mismatch, .unsupported: state = .missing
        case .unread: state = .unknown
        case .notBundled: state = .notApplicable
        }
        let verdict: String
        switch link {
        case .matched: verdict = signCopy("主程序与该组件有共同组，容器可达。", "The app and this component share a group and its container is reachable.")
        case .mismatch: verdict = signCopy("主程序与该组件没有共同组。", "The app and this component share no group.")
        case .unsupported: verdict = signCopy("有共同组，但本机尚未确认容器可用。", "A group is shared, but its container is not confirmed usable on this device.")
        case .unread: verdict = signCopy("这次没有读全，下拉刷新可重试。", "Not fully read this time; pull to refresh to retry.")
        case .notBundled: verdict = signCopy("当前安装包不含该组件，本项不适用。", "This package bundles no such component, so this does not apply.")
        }
        return PermissionItem(
            id: id, title: title, state: state,
            detail: verdict + " " + groupFamilyDescription(signedGroups: inputs.signedGroups),
            impact: state == .missing ? impact : "")
    }

    private static func profileTypeItem(_ inputs: Inputs) -> PermissionItem {
        let title = signCopy("描述文件类型", "Profile type")
        let materialNote = inputs.profileCount > 0
            ? signCopy("已导入描述文件 \(inputs.profileCount) 份。", " \(inputs.profileCount) profiles imported.")
            : signCopy("尚未导入描述文件。", " No profiles imported yet.")
        switch inputs.snapshot.method {
        case .wildcard:
            return PermissionItem(
                id: "profileType", title: title, state: .granted,
                detail: signCopy("当前安装包是通配描述文件：可按原包名签任意应用，但通常不授予 packet-tunnel 等扩展权限。", "This package uses a wildcard profile: any app can be signed under its original ID, but extension grants such as packet-tunnel usually are not included.") + materialNote,
                impact: "")
        case .boundBundle:
            return PermissionItem(
                id: "profileType", title: title, state: .granted,
                detail: signCopy("当前安装包是单 ID 描述文件：权限按这一个包名授予。用它签其他带扩展的应用时，扩展包名对不上会被拦下，签前预检会先说明。", "This package uses a single-ID profile: grants attach to this one bundle ID. Signing other apps with extensions against it stops at the extension IDs, and the pre-sign check says so first.") + materialNote,
                impact: "")
        case .randomBundle:
            return PermissionItem(
                id: "profileType", title: title, state: .granted,
                detail: signCopy("当前安装包是随机包名绑定：描述文件只认这一个改名后的包名，权限以实测授予为准。", "This package uses a bound random bundle ID: the profile recognises only this renamed ID, and grants are whatever was measurably issued.") + materialNote,
                impact: "")
        case .freeOrDev:
            return PermissionItem(
                id: "profileType", title: title, state: .missing,
                detail: signCopy("当前安装包是免费/个人开发签：有效期短，隧道与共享组等权限通常不授予。", "This package uses free / personal-team signing: short-lived, and grants such as the tunnel and App Groups usually are not issued.") + materialNote,
                impact: signCopy("系统 VPN、共享组、自签续签等功能用不了或很快到期。",
                                 "System VPN, App Groups and self-renewal are unavailable or expire within days."))
        case .unread:
            return PermissionItem(
                id: "profileType", title: title, state: .unknown,
                detail: signCopy("当前安装包的描述文件类型这次没有读出来，下拉刷新可重试。", "The installed profile type could not be read this time; pull to refresh to retry.") + materialNote,
                impact: "")
        }
    }

    private static func certificateExpiryItem(_ inputs: Inputs) -> PermissionItem {
        let title = signCopy("证书有效期", "Certificate expiry")
        guard let expiry = inputs.certificateExpiry ?? inputs.snapshot.expiry else {
            return PermissionItem(
                id: "certExpiry", title: title, state: .unknown,
                detail: inputs.certificateUnreadable
                    ? signCopy("导入的证书读不出来，有效期无法确认。", "The imported certificate cannot be parsed, so its expiry is unknown.")
                    : signCopy("还没有读到证书有效期（未导入资料，或安装回执不可读）。", "No certificate expiry has been read yet (no material imported, or the install receipt is unreadable)."),
                impact: "")
        }
        if expiry <= inputs.now {
            return PermissionItem(
                id: "certExpiry", title: title, state: .missing,
                detail: signCopy("证书已于 \(expiry.formatted(date: .abbreviated, time: .shortened)) 过期。",
                                 "The certificate expired on \(expiry.formatted(date: .abbreviated, time: .shortened))."),
                impact: signCopy("签名、续签都会失败，安装包到期后可能打不开。",
                                 "Signing and renewal fail, and installed packages may stop opening."))
        }
        return PermissionItem(
            id: "certExpiry", title: title, state: .granted,
            detail: signCopy("证书有效，\(signingRemainingText(expiry: expiry))（\(expiry.formatted(date: .abbreviated, time: .shortened)) 到期）。",
                             "The certificate is valid, \(signingRemainingText(expiry: expiry)) (expires \(expiry.formatted(date: .abbreviated, time: .shortened)))."),
            impact: "")
    }

    // MARK: - Saved-material items

    private static func materialItem(id: String, title: String, value: Bool?,
                                     inputs: Inputs, grantedDetail: String,
                                     missingDetail: String, impact: String) -> PermissionItem {
        guard let value else {
            return PermissionItem(
                id: id, title: title, state: .unknown,
                detail: signCopy("还没有可检测的签名资料：先在签名页导入证书与描述文件，或登录 Apple ID，再回来检测。",
                                 "No signing material to measure yet: import a certificate and profiles on the Signing page, or sign in with an Apple ID, then check again."),
                impact: "")
        }
        return PermissionItem(
            id: id, title: title, state: value ? .granted : .missing,
            detail: value ? grantedDetail : missingDetail,
            impact: value ? "" : impact)
    }

    private static func cloudBackupItem(_ inputs: Inputs) -> PermissionItem {
        let title = signCopy("云备份资格", "Cloud backup eligibility")
        let ours = CloudBackupSigningScope.isOurs(signedGroups: inputs.signedGroups)
        return PermissionItem(
            id: "cloudBackup", title: title,
            state: ours ? .granted : .missing,
            detail: (ours
                ? signCopy("当前安装包的共享组属于我方证书家族，云备份可用。", "This package's App Groups belong to our certificate family, so cloud backup is available.")
                : signCopy("当前安装包不是我方证书签出的，云备份只对我方证书客户开放。", "This package was not signed with our certificate; cloud backup is only open to our certificate customers."))
                + " " + groupFamilyDescription(signedGroups: inputs.signedGroups),
            impact: ours ? "" : signCopy("云备份用不了，本地备份不受影响。",
                                         "Cloud backup is unavailable; local backups are unaffected."))
    }
}

// MARK: - Guidance card (never a gate)

/// Shown only where a permission is actually missing — on
/// this overview and, by reuse, on a page where a feature was
/// stopped. It offers the two equal ways out and says plainly
/// that nothing is forced: features whose permissions are in
/// place keep working, and the card never appears as a launch
/// popup or a repeated nag.
struct PermissionGuidanceCard: View {
    @State private var dismissed = false

    var body: some View {
        if !dismissed {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                Label(signCopy("权限不够时怎么办", "When a permission is missing"),
                      systemImage: "key.slash")
                    .font(LilaTypography.cardTitle)
                Text(signCopy("不强制：权限够的功能照常使用，不够的只是那一项用不了。补齐有两条路，任选其一。",
                              "Nothing is forced: features with enough permission keep working; a missing one only disables that feature. There are two equal ways to fill the gap — pick either."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: LilaSpacing.medium) {
                    Link(destination: URL(string: "mailto:fa@fafa888.uk")!) {
                        Text(signCopy("联系开发者购买证书", "Contact the developer for a certificate"))
                    }
                    .buttonStyle(.bordered)
                    NavigationLink {
                        SigningView()
                    } label: {
                        Text(signCopy("导入自己的证书", "Import your own certificate"))
                    }
                    .buttonStyle(.bordered)
                }
                Button(signCopy("知道了", "Got it")) { dismissed = true }
                    .font(.footnote)
            }
            .accessibilityIdentifier("permission-guidance-card")
        }
    }
}

// MARK: - Page

/// 权限总览：当前安装包的实测授予＋已导入资料的实测能力，
/// 一页看清。数据全部来自 PermissionOverviewBuilder，页面
/// 本身不再做任何判定。
struct PermissionOverviewView: View {
    @StateObject private var installedAccess = HomeTokenCertStatusModel()
    @ObservedObject private var center = SigningCenter.shared
    @State private var signedGroups: [String] = []

    private var items: [PermissionItem] {
        let overview = center.overview
        return PermissionOverviewBuilder.build(.init(
            snapshot: installedAccess.snapshot,
            capabilities: overview.capabilities,
            facts: overview.capabilityFacts,
            certificateExpiry: overview.certificateExpiry,
            certificateUnreadable: overview.certificateUnreadable,
            profileCount: overview.profileCount,
            signedGroups: signedGroups,
            isFreePackage: overview.displayVariant == .free,
            now: Date()))
    }

    var body: some View {
        Form {
            Section {
                ForEach(items) { item in
                    PermissionItemRow(item: item)
                }
            } header: {
                Text(signCopy("当前权限", "Current permissions"))
            } footer: {
                Text(signCopy("判定只读两类实测：当前安装包的真实生效授予（SecTask 与签名内容）和已导入描述文件的实际内容，不看源码声明。合作线设备按它所属签名线的组家族判定，不拿别家的组名要求它。",
                              "Verdicts read only measured facts: this package's effective grants (SecTask and the embedded signature) and the imported profiles' actual contents — never source declarations. Partner-line devices are judged against their own line's group family, not another line's group name."))
            }
            if items.contains(where: { $0.state == .missing }) {
                Section {
                    PermissionGuidanceCard()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .tint(LilaColors.brand)
        .navigationTitle(signCopy("权限总览", "Permissions overview"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            signedGroups = GXEntitlementsReader.signedAppGroups()
            installedAccess.refreshOnForeground()
            await center.readOverview()
        }
        .refreshable {
            signedGroups = GXEntitlementsReader.signedAppGroups()
            await installedAccess.recheckSignature()
            await center.readOverview()
        }
        .onDisappear { installedAccess.stop() }
    }
}

private struct PermissionItemRow: View {
    let item: PermissionItem

    private var stateText: String {
        switch item.state {
        case .granted: return signCopy("够", "Granted")
        case .missing: return signCopy("不够", "Missing")
        case .notApplicable: return signCopy("不适用", "Not applicable")
        case .unknown: return signCopy("未验证", "Unverified")
        }
    }

    private var stateColor: Color {
        switch item.state {
        case .granted: return LilaColors.success
        case .missing: return LilaColors.warning
        case .notApplicable: return LilaColors.muted
        case .unknown: return LilaColors.muted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(stateColor).frame(width: 8, height: 8)
                Text(item.title).font(.subheadline.bold())
                Spacer()
                Text(stateText).font(.caption.weight(.semibold)).foregroundStyle(stateColor)
            }
            Text(item.detail)
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if item.state == .missing, !item.impact.isEmpty {
                Text(signCopy("影响：", "Impact: ") + item.impact)
                    .font(.footnote).foregroundStyle(LilaColors.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("permission-item-\(item.id)")
    }
}
