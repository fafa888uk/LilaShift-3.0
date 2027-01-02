// SPDX-License-Identifier: GPL-3.0-only
import BackgroundTasks
import Combine
import Foundation
import SigningEngine
import UserNotifications

func signCopy(_ zh: String, _ en: String) -> String { LilaCopy.localized(zh, en) }

private struct InstallChannelPreflightError: Error {
    let reason: String
}

/// Signer policy, not filename guesses. Component checks are predictive;
/// archive verification and installation still use the original gates.
struct SigningComponentCheck: Identifiable, Equatable, Sendable {
    struct Profile: Sendable {
        let facts: SigningPolicy.ProfileMatchFacts
        let deviceCovered: Bool?
        var team: String? = nil
        var grantsIncreasedMemory: Bool? = nil
    }

    // Mirror BundleSigner.signWithOutcome's usableProfile selection, including
    // tie order. Never combine the scope or grants of two different profiles.
    static func selected(for target: String, profiles: [Profile], now: Date) -> Profile? {
        profiles.lazy.filter {
            $0.facts.containsCertificate && $0.facts.expiration > now &&
                SigningPolicy.matches(pattern: $0.facts.identifier, id: target)
        }.max { $0.facts.expiration < $1.facts.expiration }
    }

    enum Status: Equatable, Sendable {
        case matched, deviceUnknown, wrongDevice, unmapped, missing, wrongCertificate, expired, wrongTeam
        case wrongIdentifier, wrongIdentifierAndCertificate

        var blocks: Bool { self != .matched && self != .deviceUnknown }

        // A hint is not a second signing policy. The worker still validates the
        // original package and the selected profiles on execution, and
        // re-runs the import device-coverage gate (checkImport) on the
        // exact profile set immediately before signing.
        var nextStep: String? {
            switch self {
            case .matched: return nil
            case .deviceUnknown:
                return signCopy("请先核对本机 UDID。包名匹配不代表这台设备已获授权。",
                                "Check the device UDID. A matching ID alone does not establish device coverage.")
            case .wrongDevice:
                return signCopy("请核对填写的 UDID。若无误，请重新生成包含本机的描述文件，再导入。",
                                "Check the entered UDID. If correct, obtain a new profile that includes this device.")
            case .unmapped:
                return signCopy("检查主程序与扩展的包名层级，重新选择完整的安装包。",
                                "Check the app and extension identifiers. Select a complete package.")
            case .missing:
                return signCopy("选择与下列包名匹配的描述文件。每个扩展都要单独核对。",
                                "Choose a profile matching this identifier. Check each extension separately.")
            case .wrongIdentifier:
                return signCopy("请按下方包名匹配描述文件。仅更换证书不会改变包名授权。",
                                "Choose a profile for the identifier below. Replacing only the certificate cannot fix an ID mismatch.")
            case .wrongIdentifierAndCertificate:
                return signCopy("需同时核对下方包名和签名证书。请选择同一团队的证书和配套描述文件。",
                                "Check both the target identifier and the certificate. Choose a matching pair from the same team.")
            case .wrongCertificate:
                return signCopy("导入与描述文件配套的证书，或选择包含当前证书的描述文件。",
                                "Use the matching certificate or a profile that includes the current certificate.")
            case .expired:
                return signCopy("更换这个组件已过期的描述文件，再核对证书和设备。",
                                "Replace this component’s expired profile and check certificate and device coverage.")
            case .wrongTeam:
                return signCopy("主程序与所有扩展的描述文件必须来自同一开发团队。",
                                "Use the same development team for the app and every extension.")
            }
        }

        var label: String {
            switch self {
            case .matched: return signCopy("描述文件匹配", "Profile matches")
            case .deviceUnknown: return signCopy("包名匹配，设备待核对", "ID matches, device unverified")
            case .wrongDevice: return signCopy("描述文件未包含本机", "Device not covered")
            case .unmapped: return signCopy("组件包名无法映射", "Unmapped component")
            case .missing: return signCopy("缺少对应描述文件", "Profile required")
            case .wrongCertificate: return signCopy("描述文件与证书不匹配", "Wrong signing certificate")
            case .wrongIdentifier: return signCopy("描述文件与包名不匹配", "Bundle ID mismatch")
            case .wrongIdentifierAndCertificate: return signCopy("包名与证书均不匹配", "Bundle ID and certificate mismatch")
            case .expired: return signCopy("描述文件已过期", "Expired profile")
            case .wrongTeam: return signCopy("签名团队不匹配", "Team mismatch")
            }
        }
    }

    let id: String
    let target: String
    let status: Status

    static func evaluate(_ pending: PendingImport, renameTo: String?, profiles: [Profile], now: Date) -> [Self] {
        guard let ids = pending.componentIDs, ids.first == pending.bundleID,
              Set(ids).count == ids.count else { return [] }
        let mapping: [String: String]
        if let renameTo {
            guard let plan = SigningPolicy.renamePlan(mainID: pending.bundleID,
                    componentIDs: ids, profileIdentifier: renameTo) else {
                return [Self(id: pending.bundleID, target: pending.bundleID, status: .unmapped)]
            }
            mapping = plan.componentIDs
        } else {
            mapping = Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) })
        }
        let facts = profiles.map(\.facts)
        let mainTarget = mapping[pending.bundleID] ?? pending.bundleID
        let anchor = selected(for: mainTarget, profiles: profiles, now: now)
        let mainTeam = anchor?.team
        // The status of a component signed by `active`: team
        // agreement with the main component first, then the
        // profile's device coverage.
        func status(of active: Profile) -> Status {
            if let mainTeam, let team = active.team, team != mainTeam { return .wrongTeam }
            if let covered = active.deviceCovered { return covered ? .matched : .wrongDevice }
            return .deviceUnknown
        }
        return ids.map { source in
            let target = mapping[source] ?? source
            let diagnosis = SigningPolicy.diagnoseProfile(componentID: target, profiles: facts, now: now)
            // Every component is judged on its own identifier,
            // exactly as the signer and the system judge it:
            // a profile bound to the main identifier does not
            // cover a sub-identifier extension, so an extension
            // no saved profile covers takes the identifier
            // verdict and blocks — it is never lent the main
            // component's verdict. (An earlier mirror here did
            // lend it, and the package it waved through was
            // rejected by the system at install time.) An
            // extension whose covering profile is expired or
            // lacks the certificate likewise keeps its own
            // verdict — broken material for this component,
            // not a missing profile.
            let verdict: Status
            switch diagnosis {
            case .ok:
                guard let active = selected(for: target, profiles: profiles, now: now) else {
                    return Self(id: source, target: target, status: .missing)
                }
                verdict = status(of: active)
            case .noProfiles: verdict = .missing
            case .identifierMismatch: verdict = .wrongIdentifier
            case .certificateMismatch: verdict = .wrongCertificate
            case .identifierAndCertificateMismatch: verdict = .wrongIdentifierAndCertificate
            case .expired: verdict = .expired
            case .teamMismatch: verdict = .wrongTeam
            }
            return Self(id: source, target: target, status: verdict)
        }
    }

    static func prioritize(_ targets: [String], pending: PendingImport, profiles: [Profile], now: Date) -> [String] {
        // Do not do a Cartesian product for large libraries on every refresh.
        guard targets.count > 1, let ids = pending.componentIDs,
              ids.count <= 64, targets.count <= 64, profiles.count <= 128 else { return targets }
        let ranked = targets.enumerated().map { index, target -> (String, Int, Int) in
            let rows = evaluate(pending, renameTo: target, profiles: profiles, now: now)
            let score = rows.reduce(0) { $0 + ($1.status.blocks ? 100 : ($1.status == .deviceUnknown ? 1 : 0)) }
            return (target, score, index)
        }
        return ranked.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 < $1.1 }.map { $0.0 }
    }

    // MARK: - Strip-extension eligibility (second way out)

    /// Statuses a strip can actually fix: the profile is bound to
    /// another identifier, or no profile exists for the component.
    /// Team, certificate and expiry problems are material problems —
    /// stripping would hide them, so they never open this path.
    static let strippableStatuses: Set<Status> = [.wrongIdentifier, .wrongIdentifierAndCertificate, .missing]

    /// A packet-tunnel extension is never strippable in this
    /// version: removing it silently takes the app's VPN away.
    /// Checked in the helper here and again in the worker.
    static func extensionPointIsTunnel(_ point: String?) -> Bool {
        point?.contains("packet-tunnel") == true
    }

    /// User-facing impact of losing one extension, keyed by its
    /// NSExtensionPointIdentifier. Unknown points stay generic —
    /// never invent a capability the package does not declare.
    static func extensionImpact(for point: String?) -> String {
        guard let point else {
            return signCopy("扩展功能", "extension features")
        }
        if point.contains("packet-tunnel") {
            return signCopy("网络隧道：剥离后该应用失去 VPN / 网络隧道功能",
                            "network tunnel: the app loses its VPN / tunnel capability")
        }
        if point.contains("share-services") {
            return signCopy("分享扩展：在其他应用里通过分享菜单调用该应用的功能将不可用",
                            "share extension: invoking this app from other apps' share sheets stops working")
        }
        if point.contains("widgetkit") {
            return signCopy("小组件：主屏幕 / 锁屏小组件将不可用",
                            "widgets: Home Screen / Lock Screen widgets stop working")
        }
        if point.contains("usernotifications.service") {
            return signCopy("通知服务扩展：推送通知的扩展处理（如附件下载、内容改写）将不可用",
                            "notification service extension: extended push handling (attachments, content changes) stops working")
        }
        if point.contains("usernotifications.content") {
            return signCopy("通知内容扩展：推送通知的自定义展示界面将不可用",
                            "notification content extension: custom push notification UI stops working")
        }
        if point.contains("watchkit") {
            return signCopy("Watch 应用：Apple Watch 上的伴侣应用将不可用",
                            "Watch app: the Apple Watch companion app stops working")
        }
        return signCopy("扩展功能", "extension features")
    }

    /// The component IDs the user may strip for this pending
    /// import, or [] when the strip path is not open. Open only
    /// when the main app itself can sign and every blocking row
    /// is a strippable extension: a blocking main app, a blocking
    /// tunnel extension, or a team/certificate/expiry blocker
    /// closes the whole path (fail-closed, no partial strip).
    /// `checks` must come from `evaluate` for the same pending
    /// import and rename target the user confirmed.
    static func strippableComponents(checks: [Self], pending: PendingImport,
                                     extensionPoints: [String: String]?) -> [String] {
        guard !pending.isLilaShiftUpdate, let ids = pending.componentIDs,
              ids.first == pending.bundleID, checks.count == ids.count,
              checks.first?.id == pending.bundleID else { return [] }
        guard let main = checks.first,
              main.status == .matched || main.status == .deviceUnknown else { return [] }
        var result: [String] = []
        for row in checks.dropFirst() {
            guard row.status.blocks else { continue }
            guard strippableStatuses.contains(row.status),
                  !extensionPointIsTunnel(extensionPoints?[row.id]) else { return [] }
            result.append(row.id)
        }
        return result
    }

    /// Why the strip path is closed for these checks, or nil
    /// when it is open — or when no extension blocks, so there
    /// is nothing to explain. `strippableComponents` stays the
    /// single decision-maker; this only names the first guard
    /// that closed the path, walking the same conditions in the
    /// same order, so the page can state the blocker instead of
    /// silently offering no way out. (On device, a single-ID
    /// profile with rename unconfirmed left every extension at
    /// .wrongIdentifier and the strip section simply absent:
    /// the closing guard was the main app's own status, and
    /// nothing on the page said so.)
    enum StripClosure: Equatable, Sendable {
        /// The main app cannot sign as currently configured
        /// (identifier, team, certificate, expiry or device),
        /// so stripping extensions cannot unblock the install.
        case mainNotSignable(Status)
        /// An extension blocks for a material reason stripping
        /// must not hide (team, certificate, expiry, device).
        case unstrippableBlocker(id: String, status: Status)
        /// A blocking extension is a packet tunnel. The strip
        /// section already carries a dedicated notice for this
        /// case when the type table knows the extension's kind.
        case tunnelBlocker(id: String)
    }

    static func stripClosure(checks: [Self], pending: PendingImport,
                             extensionPoints: [String: String]?) -> StripClosure? {
        let blockers = checks.dropFirst().filter { $0.status.blocks }
        guard !blockers.isEmpty else { return nil }
        guard let main = checks.first,
              main.status == .matched || main.status == .deviceUnknown else {
            return .mainNotSignable(checks.first?.status ?? .unmapped)
        }
        for row in blockers {
            guard strippableStatuses.contains(row.status) else {
                return .unstrippableBlocker(id: row.id, status: row.status)
            }
            if extensionPointIsTunnel(extensionPoints?[row.id]) {
                return .tunnelBlocker(id: row.id)
            }
        }
        return nil
    }
}

extension SigningOverview {
    func componentChecks(for pending: PendingImport, renameTarget: String?, now: Date = Date()) -> [SigningComponentCheck] {
        guard pending == pendingImport, appleIDUsername == nil, !pending.isLilaShiftUpdate,
              let checks = pendingProfileChecks else { return [] }
        return SigningComponentCheck.evaluate(pending, renameTo: renameTarget, profiles: checks, now: now)
    }

    /// The usable wildcard profile pattern covering this
    /// package's main identifier, when the saved material signs
    /// the package as-is: the original identifier is kept,
    /// extensions match by pattern, and the rights written at
    /// signing all come from the profile. Explicit
    /// single-identifier profiles never qualify — they are the
    /// rename path, not this one.
    func wildcardSigningPattern(for pending: PendingImport, now: Date = Date()) -> String? {
        guard pending == pendingImport, appleIDUsername == nil, !pending.isLilaShiftUpdate,
              let checks = pendingProfileChecks else { return nil }
        return checks.lazy.filter {
            $0.facts.containsCertificate && $0.facts.expiration > now
                && !SigningPolicy.isExplicitIdentifier($0.facts.identifier)
                && SigningPolicy.matches(pattern: $0.facts.identifier, id: pending.bundleID)
        }.map(\.facts.identifier).first
    }

    /// The identifier of the usable profile that signs the main
    /// component under this rename target, when that profile is
    /// an explicit single-identifier profile. An explicit profile
    /// covers exactly one bundle identifier — the main app's —
    /// so any extension the package keeps is uncovered and the
    /// combination cannot install; the plan summary names this
    /// shape and its ways out instead of letting the run reach
    /// the system's install-time refusal. Nil when no usable
    /// profile signs the main component, or when the signing
    /// profile is a wildcard (which covers the extensions too).
    func explicitAnchorIdentifier(for pending: PendingImport, renameTarget: String?, now: Date = Date()) -> String? {
        guard pending == pendingImport, appleIDUsername == nil, !pending.isLilaShiftUpdate,
              let checks = pendingProfileChecks else { return nil }
        let mainTarget = renameTarget ?? pending.bundleID
        guard let anchor = SigningComponentCheck.selected(for: mainTarget, profiles: checks, now: now),
              SigningPolicy.isExplicitIdentifier(anchor.facts.identifier) else { return nil }
        return anchor.facts.identifier
    }

    func pendingMemoryGrant(for pending: PendingImport, renameTarget: String?, now: Date = Date()) -> Bool? {
        guard pending == pendingImport, appleIDUsername == nil, !pending.isLilaShiftUpdate,
              let checks = pendingProfileChecks else { return nil }
        if let renameTarget, !pendingRenameCandidates.contains(renameTarget) { return nil }
        return SigningComponentCheck.selected(for: renameTarget ?? pending.bundleID,
                                               profiles: checks, now: now)?.grantsIncreasedMemory
    }

    var installChannelStatus: String {
        switch installPairingRecordPresent {
        case true?:
            return signCopy("已保存配对记录，连接时验证", "Pairing record saved; verified on connection")
        case false?:
            return signCopy("缺少配对记录，请先配对或导入本机配对文件。",
                            "No pairing record. Pair or import this device’s pairing file first.")
        case nil:
            return signCopy("暂时读不到配对记录，请解锁设备后重新检查。",
                            "Pairing status unavailable. Unlock the device and check again.")
        }
    }

    /// Only known blockers for this import. An unrelated expired profile in
    /// the pool does not rule out a match, and an Apple ID can refresh profiles.
    func manualInstallBlocker(for pending: PendingImport, renameTarget: String?,
                              requiresIncreasedMemory: Bool = false,
                              stripComponentIDs: [String] = [], now: Date = Date()) -> String? {
        guard pendingImport == pending else { return signingDescription(SigningLocalError.staleTask) }
        if pending.isLilaShiftUpdate && (pending.updateSHA256 == nil || renameTarget != nil) {
            return signCopy("这是旧版留下的更新包，请回到「软件更新」重新校验后再安装。",
                            "This pending update came from an older version. Recheck it in Software Update.")
        }
        if certificateUnreadable {
            return signCopy("已保存的证书读取失败，请重新验证证书和密码。",
                            "Could not read the saved certificate. Check the certificate and password.")
        }
        guard let certificateExpiry else {
            return signCopy("请先导入自己的证书和描述文件，点「验证并保存签名资料」。", "Import your certificate and profiles and tap Validate and save.")
        }
        guard certificateExpiry > now else {
            return signCopy("签名证书已过期，请先更换。", "The signing certificate has expired. Replace it first.")
        }
        if profileUnreadableCount > 0 {
            return signCopy("有已保存的描述文件读取失败，请检查签名资料后重试。",
                            "A saved profile is unreadable. Check the signing material and retry.")
        }
        if profileCount == 0 && appleIDUsername == nil {
            return signingProfileDiagnosisDescription(
                SigningProfileError(componentID: pending.bundleID, diagnosis: .noProfiles))
        }
        if let renameTarget {
            guard renameTarget != pending.bundleID,
                  pendingRenameCandidates.contains(renameTarget) else {
                return signCopy("可用包名已变化，请重新选择并确认。",
                                "Available identifiers changed. Select and confirm again.")
            }
        } else if let diagnosis = pendingDiagnosis, diagnosis != .ok {
            return signingProfileDiagnosisDescription(
                SigningProfileError(componentID: pending.bundleID, diagnosis: diagnosis))
        }
        let checks = componentChecks(for: pending, renameTarget: renameTarget, now: now)
        // A confirmed strip set covers the component blockers only
        // when it is exactly the eligible set for these checks;
        // anything else (partial, stale, or containing a component
        // the helper would not strip) keeps the original blocker.
        let stripCoversBlockers = !stripComponentIDs.isEmpty
            && Set(stripComponentIDs) == Set(SigningComponentCheck.strippableComponents(
                checks: checks, pending: pending,
                extensionPoints: pending.componentExtensionPoints))
            && checks.filter { $0.status.blocks }.allSatisfy { stripComponentIDs.contains($0.id) }
        if !stripCoversBlockers, let issue = checks.first(where: { $0.status.blocks }) {
            return issue.status.label + " · " + issue.target + "\n" +
                signCopy("请核对主程序和每个扩展的描述文件，再重新检查。不会自动删除扩展。",
                         "Check profiles for the app and all extensions, then check again. No extension is removed.")
        }
        if requiresIncreasedMemory, pendingMemoryGrant(for: pending, renameTarget: renameTarget, now: now) == false {
            return signCopy("该包名的描述文件未授予大内存权限。请在「可选设置」中关闭大内存，或更换匹配的描述文件。",
                            "This profile does not grant increased memory. Turn it off in Options or use a matching profile.")
        }
        return nil
    }
}

/// User-facing text for a classified profile mismatch. It
/// names the package identifier and the identifier the
/// saved profile is actually bound to, because "profile
/// mismatch" alone gives the user nothing to act on: a
/// random bundle-ID certificate can only sign a package
/// whose identifier was changed to the bound one.
func signingProfileDiagnosisDescription(_ issue: SigningProfileError) -> String {
    let id = issue.componentID
    func list(_ values: [String]) -> String { values.joined(separator: "、") }
    switch issue.diagnosis {
    case .ok:
        return signCopy("\(id) 有可用的描述文件。", "A usable profile exists for \(id).")
    case .noProfiles:
        return signCopy("无法签名安装 \(id)：本机还没有保存任何描述文件。请先在签名资料区导入与该包名匹配的描述文件（或通配描述文件），或登录 Apple ID 申请。未安装任何应用。",
                        "Cannot sign \(id): no profile is saved on this device. Import a profile matching this identifier (or a wildcard profile), or sign in with an Apple ID. Nothing was installed.")
    case .identifierMismatch(let available):
        // hubText + NetworkHub catalog so the Traditional
        // wording is a reviewed entry, not a transform.
        return String(format: hubText(
            "无法按原包名签名安装：证书的描述文件绑定包名 %@，与 IPA 包名 %@ 不一致。请换用匹配 %@ 的描述文件，或在有可用目标时确认「改包名重签」。每个扩展也需要匹配的描述文件。",
            "Cannot sign under the original identifier: the certificate's profile is bound to %@, which does not match the IPA identifier %@. Use a profile matching %@ or confirm Rename bundle ID if a suitable target is available. Each extension also needs a matching profile."),
            list(available), id, id)
    case .certificateMismatch(let matching):
        return signCopy("无法签名安装 \(id)：已有绑定该包名的描述文件（\(list(matching))），但导入的证书不在描述文件内。请导入与该描述文件配套的 .p12 证书，或换一套证书与描述文件。未安装任何应用。",
                        "Cannot sign \(id): a profile for this identifier exists (\(list(matching))) but the imported certificate is not inside it. Import the .p12 that belongs with that profile, or use another certificate and profile set. Nothing was installed.")
    case .identifierAndCertificateMismatch(let available):
        return signCopy("无法签名安装：已保存的描述文件绑定包名 \(list(available))，与 IPA 包名 \(id) 不一致，且导入的证书也不在这些描述文件内。请换一套与 \(id) 匹配（或通配）的证书与描述文件。未安装任何应用。",
                        "Cannot sign: the saved profiles are bound to \(list(available)), not the IPA identifier \(id), and the imported certificate is not inside them either. Use a certificate and profile set matching \(id) (or a wildcard set). Nothing was installed.")
    case .expired(let matching):
        return signCopy("无法签名安装 \(id)：绑定该包名的描述文件（\(list(matching))）已过期。请换未过期的描述文件，或登录 Apple ID 重新申请。未安装任何应用。",
                        "Cannot sign \(id): the profile for this identifier (\(list(matching))) has expired. Use an unexpired profile, or sign in with an Apple ID to request a new one. Nothing was installed.")
    case .teamMismatch(let teams):
        return signCopy("无法签名安装 \(id)：主程序与扩展的描述文件来自不同团队（\(list(teams))）。请只保留同一团队的证书与描述文件。未安装任何应用。",
                        "Cannot sign \(id): the app and extension profiles come from different teams (\(list(teams))). Keep only one team's certificate and profiles. Nothing was installed.")
    }
}

/// Stage tokens from the worker and install pipeline are
/// log tokens, never user copy; map each to a sentence so
/// an install in progress always says what it is doing.
func signingStageDescription(_ token: String) -> String {
    switch token {
    case "Apple ID":
        return signCopy("正在用 Apple ID 申请描述文件…", "Requesting profiles with your Apple ID…")
    case "Apple Developer":
        return signCopy("正在向开发者服务申请描述文件…", "Requesting profiles from the developer service…")
    case "PluginInject":
        return signCopy("正在注入所选插件并检查依赖…", "Injecting selected plugins and checking dependencies…")
    case "ZSign":
        return signCopy("正在签名…", "Signing…")
    case "LocalDevVPN":
        return signCopy("正在连接本机安装通道（回环）…", "Connecting the local install channel (loopback)…")
    case "validate":
        return signCopy("正在检查安装包…", "Inspecting the package…")
    case "lookupBefore":
        return signCopy("正在确认设备上的现有版本…", "Checking the version already on this device…")
    case "upload":
        return signCopy("正在把签名后的应用传到安装通道…", "Uploading the signed app to the install channel…")
    case "installOrUpgrade":
        return signCopy("正在安装…", "Installing…")
    case "lookupAfter":
        return signCopy("正在回读确认安装结果…", "Verifying the installed result…")
    case "cleanup":
        return signCopy("正在清理临时文件…", "Cleaning up temporary files…")
    default:
        return signCopy("正在处理…", "Working…")
    }
}

func signingInstallStageName(_ stage: DVTInstallStage) -> String {
    switch stage {
    case .validate: return signCopy("检查安装包", "validate")
    case .lookupBefore: return signCopy("确认现有版本", "lookupBefore")
    case .upload: return signCopy("上传到安装通道", "upload")
    case .installOrUpgrade: return signCopy("系统安装", "installOrUpgrade")
    case .lookupAfter: return signCopy("回读确认", "lookupAfter")
    case .cleanup: return signCopy("清理临时文件", "cleanup")
    }
}

/// DVT failures must name their stage and, for unmapped FFI
/// errors, the raw code/sub-code/message. Rendering only the
/// localised "unknown error" string (57000011 device report)
/// made pairing, tunnel, upload and system-install failures
/// indistinguishable.
func signingDVTDescription(_ issue: DVTError, stage: DVTInstallStage?) -> String {
    let stageText = stage.map { signingInstallStageName($0) }
    if case .underlying(let code, let subCode, let message) = issue {
        let category: String
        switch code {
        case 104: category = "XPC"
        case 106: category = "AFC"
        case 107: category = "InstallationProxy"
        case 203: category = "ApplicationVerificationFailed"
        case 16, 36: category = "InternalError"
        default: category = "FFI"
        }
        let detail = category + " · " + String(message.prefix(240))
        if let stage, let stageText {
            return signCopy("安装在\(stageText)阶段被系统拒绝（错误码 \(code)/\(subCode)：\(detail)）。未确认安装成功；请确认配对、回环连接与开发者模式后重试，反复出现请导出诊断反馈。",
                            "Install was rejected at the \(stage.rawValue) stage (code \(code)/\(subCode): \(detail)). Installation is not confirmed; check pairing, the loopback and Developer Mode, then retry or export diagnostics.")
        }
        return signCopy("本机通道出错（错误码 \(code)/\(subCode)：\(detail)）。请确认配对与回环连接后重试。",
                        "The local channel failed (code \(code)/\(subCode): \(detail)). Check pairing and the loopback, then retry.")
    }
    // Every DVTError carries a recovery hint ("pair the device
    // first", "check the loopback", ...). The signing centre used
    // to show only the bare error line, which left failures like
    // "no pairing record" with no way forward; append the hint.
    let detail = L(issue.messageKey) + signCopy("。", ". ") + L(issue.recoveryKey)
    if let stage, let stageText {
        return signCopy("安装在\(stageText)阶段失败：", "Install failed at the \(stage.rawValue) stage: ")
            + detail
    }
    return detail
}

/// User-facing text for a sign-time enhancement failure.
/// Each case names the exact item and the way out; nothing
/// was signed or installed when one of these is shown.
func signingEnhancementDescription(_ issue: SigningEnhancementError) -> String {
    switch issue {
    case .invalidDisplayName:
        return signCopy("应用名称不合法：不能为空、不超过 60 个字符且不能含控制字符。未签名安装，请改名后重试。",
                        "The app name is invalid: it must be non-empty, at most 60 characters and free of control characters. Nothing was signed; fix the name and retry.")
    case .invalidIcon(let reason):
        return reason == "notSquare"
            ? signCopy("图标不合法：需要正方形 PNG，边长 120–1024 像素。未签名安装，请换一张图标后重试。",
                       "The icon is invalid: a square PNG of 120-1024 px is required. Nothing was signed; pick another icon and retry.")
            : signCopy("图标不合法：需要 PNG 图片且不超过 4 MB。未签名安装，请换一张图标后重试。",
                       "The icon is invalid: a PNG of at most 4 MB is required. Nothing was signed; pick another icon and retry.")
    case .protectedKey(let key):
        return signCopy("Info.plist 的 \(key) 是签名与安装依赖的键，不能在编辑器里修改。未签名安装。",
                        "Info.plist key \(key) is required by signing and install and cannot be edited here. Nothing was signed.")
    case .invalidKey(let key):
        return signCopy("Info.plist 键名「\(key)」不合法：不能为空、不超过 128 个字符且不能含斜杠或控制字符。未签名安装。",
                        "Info.plist key \"\(key)\" is invalid: non-empty, at most 128 characters, no slashes or control characters. Nothing was signed.")
    case .duplicateKey(let key):
        return signCopy("Info.plist 键 \(key) 被重复编辑，请只保留一处修改后重试。未签名安装。",
                        "Info.plist key \(key) was edited twice; keep one edit and retry. Nothing was signed.")
    case .invalidValue(let key, let reason):
        return signCopy("Info.plist 键 \(key) 的值格式不对（\(reason)）。未签名安装，请改正后重试。",
                        "Info.plist value for \(key) has the wrong format (\(reason)). Nothing was signed; fix it and retry.")
    case .memoryLimitNotGranted:
        return signCopy("大内存未生效且未签名安装：当前证书的描述文件没有授予 increased-memory-limit 权限，强行写入会被系统拒绝。请关闭「大内存」后重试，或换一张带该权限的证书与描述文件。",
                        "Increased memory was not applied and nothing was signed: the current profile does not grant increased-memory-limit, and forcing it would be rejected by the system. Turn Increased memory off and retry, or use a certificate and profile that grant it.")
    case .notApplicableToSelf:
        return signCopy("签名增强只用于其他应用，不能改紫序自身安装包。未签名安装。",
                        "Sign-time enhancements apply to other apps only, not to LilaShift itself. Nothing was signed.")
    case .readbackFailed:
        return signCopy("增强写入后回读校验未通过，未签名安装。请重新导入 IPA 后重试。",
                        "Enhancement readback verification failed; nothing was signed. Re-import the IPA and retry.")
    }
}

func signingDescription(_ error: Error) -> String {
    switch error {
    case let staged as SigningStageError:
        // A stage tag is observation metadata, not a new
        // failure kind: the wording stays the underlying
        // error's own, byte for byte.
        return signingDescription(staged.underlying)
    case let failure as URLError:
        if failure.code == .cancelled {
            return signCopy("操作已取消。", "Canceled.")
        }
        return signCopy("网络请求未完成，请检查连接。", "The network request did not complete. Check your connection.")
    case let issue as SigningPackageIssue: return issue.message
    case let issue as IPAAuditError:
        return signCopy("导入时的可执行文件检查未通过：\(issue.message) 请重新取得完整安装包。",
                        "The executable check failed during import: \(issue.message) Obtain a complete package and retry.")
    case let issue as OTAUpdateHandoffError: return issue.userMessage
    case let issue as SigningProfileError: return signingProfileDiagnosisDescription(issue)
    case let issue as SigningEnhancementError:
        return signingEnhancementDescription(issue)
    case let issue as SigningRenameError:
        return String(format: hubText(
            "无法改包名安装：以下扩展改名后没有绑定新包名且包含证书的未过期描述文件：%@。每个扩展都要有自己的描述文件（或通配描述文件）；未安装任何应用，也没有删除任何扩展。",
            "Cannot install with a renamed bundle ID: no unexpired profile containing the certificate is bound to the renamed extension identifier(s): %@. Each extension needs its own profile (or a wildcard profile). Nothing was installed and no extension was removed."),
            issue.missingComponents
                .map { "\($0.originalID) → \($0.renamedID)" }
                .joined(separator: "、"))
    case let issue as SigningFailure:
        switch issue {
        case .invalidIdentity: return signCopy("证书文件无法解析，或密码与证书不匹配。请重新选择 .p12 并核对密码。", "The certificate file could not be read, or the password does not match. Re-select the .p12 and check the password.")
        case .untrustedProfile: return signCopy("描述文件未通过签名或设备授权检查。", "Profile signature or device authorization check failed.")
        case .profileMismatch: return signCopy("描述文件与证书不匹配：证书不在描述文件内，或团队/标识符不同。通配描述文件可直接导入。", "A profile does not match the certificate, or has expired. Check the certificate, team and each app and extension identifier.")
        case .missingCapability: return signCopy("描述文件缺少当前安装包需要的权限（Full 需要应用组与 packet-tunnel 网络扩展；Free 不需要网络扩展）。可在证书能力检测页查看实际授予情况。", "A profile lacks a capability this package needs (Full needs the App Group and packet-tunnel; Free needs no network extension). See the capability check for actual grants.")
        case .expired: return signCopy("证书或描述文件已过期，请换未过期的证书或描述文件。", "The certificate or a profile has expired. Use unexpired material.")
        case .noExtension: return signCopy("新证书和描述文件未延长有效期。", "The new identity and profiles do not extend validity.")
        case .invalidPackage: return signCopy("安装包结构不完整或无法检查。", "The package is incomplete or could not be inspected.")
        case .duplicateBundle: return signCopy("组件包名重复或扩展包名不属于主程序。", "Duplicate identifier or extension outside the host bundle namespace.")
        case .signingFailed: return signCopy("签名执行失败，请核对证书与描述文件后重试。", "Signing failed. Check the certificate and profiles, then retry.")
        case .readbackFailed: return signCopy("签名后回读校验未通过，未提交安装。", "Post-signing verification failed; nothing was installed.")
        }
    case let issue as SigningLocalError:
        switch issue {
        case .notificationPermission: return signCopy("请在系统设置中允许紫序发送通知。", "Allow LilaShift notifications in Settings.")
        case .importLimit: return signCopy("文件为空或超出导入限制。", "File is empty or exceeds the import limit.")
        case .useRenewal: return signCopy("更新紫序请从「软件更新」校验后进入签名安装；只延长当前版本有效期，请用「立即续签紫序」。",
                                         "For a new version, verify it in Software Update first. To extend the current version, use Renew LilaShift now.")
        case .invalidArchive: return signCopy("安装包结构或待签名记录与当前文件不一致。", "The package or pending record does not match the current file.")
        case .missingAccountOrProfiles: return signCopy("需要有效期更长的当前安装包组件描述文件（主程序、分享及包内的小组件，Full 另含隧道），或登录 Apple ID / 配置开发者团队。", "Provide newer profiles for this package's components (app, share and any widgets; Full: plus the tunnel), or sign in with an Apple ID / configure a developer team.")
        case .installUnverified: return signCopy("未确认实际安装结果。", "Installation could not be verified.")
        case .renewalPending: return signCopy("上次续签仍在等待验证。", "The last renewal still needs verification.")
        case .reminderMissing: return signCopy("未能确认到期提醒。", "Could not confirm the scheduled reminder.")
        case .wrongTeam: return signCopy("应用标识或开发团队与当前安装不符。", "The app or team differs from this installation.")
        case .storage: return signCopy("无法保存签名资料。", "Could not save the signing material.")
        case .readback: return signCopy("签名资料保存后读回校验未通过，未确认保存成功，请重试。",
                                        "Saved signing material failed readback verification; the save is not confirmed. Retry.")
        case .profileTeamMismatch: return signCopy("所选描述文件不属于同一个开发团队，未保存。请只选择同一团队的描述文件。",
                                                   "The selected profiles belong to different teams; nothing was saved. Choose profiles from one team.")
        case .profileDeviceMismatch: return signCopy("未保存：描述文件不包含当前填写的 UDID。请先核对本机配对信息。若 UDID 正确，请在开发者账户中确认设备已登记，重新生成包含本机及当前证书的描述文件，再导入。",
                                                     "Nothing was saved. Check the paired device UDID. If correct, confirm device registration, then import a new profile that includes this device and certificate.")
        case .profileDeviceUnknown: return signCopy("尚未识别本机 UDID，无法校验描述文件是否包含本机，未保存。请先完成配对识别或填写 UDID 后重试。",
                                                    "This device's UDID is not known yet, so profiles cannot be checked against it; nothing was saved. Pair or enter the UDID first.")
        case .staleTask: return signCopy("列表已更新，刚才选择的应用与当前记录不一致，未执行。请刷新后重新选择。",
                                         "The list changed and the selected app no longer matches the current record; nothing ran. Refresh and select again.")
        case .mainAppHostsExtension: return signCopy("该应用的主程序本身声明了扩展宿主结构（Info.plist 顶层 NSExtension），剥离扩展可能破坏主程序，未执行剥离，也未签名安装。请改用匹配全部组件的描述文件。",
                                                     "This app's main bundle declares an extension host structure (top-level NSExtension in Info.plist); stripping could break the host app, so nothing was stripped, signed or installed. Use profiles matching every component instead.")
        case .stripTunnelForbidden: return signCopy("网络隧道扩展不可剥离：该扩展是网络隧道（VPN）扩展，剥离后应用将失去 VPN 功能，本版本不允许剥离它。未执行剥离，也未签名安装。请改用能匹配全部组件的描述文件。",
                                                     "The network tunnel extension cannot be stripped: it is a network tunnel (VPN) extension, and stripping it would remove the app's VPN capability, so this version does not allow stripping it. Nothing was stripped, signed or installed. Use profiles matching every component instead.")
        case .renewalSuspended(let reason):
            return signingSuspensionDescription(reason)
        case .keychain(let status):
            return signCopy("本机钥匙串读写失败（错误码 \(status)），请解锁设备后重试。",
                            "Keychain access failed (code \(status)). Unlock the device and retry.")
        }
    case let issue as AppleIDError:
        switch issue {
        case .localValidation(let field):
            switch field {
            case "username":
                return signCopy("本地校验失败：Apple ID 邮箱为空，请填写后重试。未向苹果发送任何请求。",
                                "Local check failed: the Apple ID email is empty. Nothing was sent to Apple.")
            case "password":
                return signCopy("本地校验失败：密码为空，请填写主密码（不要用 App 专用密码）。未向苹果发送任何请求。",
                                "Local check failed: the password is empty. Use the main password, not an app-specific password. Nothing was sent to Apple.")
            case "udid":
                return signCopy("本地校验失败：本机 UDID 格式不正确，请重新配对识别后再登录。未向苹果发送任何请求。",
                                "Local check failed: the device UDID format is invalid. Re-pair to identify it, then sign in. Nothing was sent to Apple.")
            default:
                return signCopy("本地校验失败：应用标识不正确。未向苹果发送任何请求。",
                                "Local check failed: invalid app identifier. Nothing was sent to Apple.")
            }
        case .invalidCredentials(let code) where code == -22406:
            // -22406 is Apple's "enter the correct password" at the
            // SRP proof step, not a lockout or anisette failure.
            return signCopy("Apple ID 密码不正确（代码 -22406，登录阶段）。请核对主密码，不要用 App 专用密码；连续输错会锁定账号，不要反复重试。若确认密码无误仍出现，先在苹果官网登录确认账号状态。",
                            "The Apple ID password is incorrect (code -22406, sign-in stage). Check the main password, not an app-specific password; repeated failures can lock the account. If the password is certainly right, check the account on Apple's site first.")
        case .invalidCredentials(let code):
            return signCopy("Apple 未识别这个账号或密码（代码 \(code)，登录阶段）。请核对 Apple ID 邮箱与主密码，不要用 App 专用密码；连续失败会锁定账号，不要反复重试。",
                            "Apple did not recognise this account or password (code \(code), sign-in stage). Check the Apple ID email and main password, not an app-specific password; repeated failures can lock the account.")
        case .anisetteIdentity(let code) where code == -23782:
            return signCopy("苹果拒绝了 anisette 服务器的老 Mac 身份（代码 -23782，anisette 阶段），已自动换新身份重试仍未通过，与账号密码无关。换一个 anisette 服务器再试，不要反复重试登录。",
                            "Apple rejected the anisette server's old Mac identity (code -23782, anisette stage), and the automatic newer-identity retry did not pass either. This is not a password problem. Try another anisette server; do not keep retrying sign-in.")
        case .anisetteIdentity(let code):
            return signCopy("苹果拒绝了 anisette 机器身份（代码 \(code)，anisette 阶段），与账号密码无关。换一个 anisette 服务器或换网络再试，不要反复重试登录。",
                            "Apple rejected the anisette machine identity (code \(code), anisette stage); this is not a password problem. Try another anisette server or network; do not keep retrying sign-in.")
        case .twoFactorRejected:
            return signCopy("双重验证未通过。重新登录并输入最新验证码。",
                            "Two-factor verification failed. Sign in again with a fresh code.")
        case .invalidServer:
            return signCopy("anisette 服务器地址无效，需要 https 地址。",
                            "Invalid anisette server address; an https URL is required.")
        case .anisette(let detail):
            if detail.contains("-45061") {
                return signCopy("anisette 服务器身份被苹果拒绝（代码 -45061，anisette 阶段），与账号密码无关。换一个 anisette 服务器再试，不要反复重试登录。",
                                "The anisette server identity was rejected by Apple (code -45061, anisette stage); this is not a password problem. Try another anisette server.")
            }
            return signCopy("anisette 服务器出错（anisette 阶段），与账号密码无关。可换一个服务器或换网络重试。",
                            "Anisette server error (anisette stage); this is not a password problem. Try another server or network.")
        case .environmentMismatch(let code):
            // -29004 is an environment mismatch on the anisette
            // machine identity, already retried once with a
            // rotated identity inside the sign-in flow.
            return signCopy("苹果拒绝了 anisette 机器身份的环境（代码 \(code)，环境不匹配，anisette 阶段），已自动换一套身份重试仍未通过，与账号密码无关。换一个 anisette 服务器再试，不要反复重试登录。",
                            "Apple rejected the anisette machine identity's environment (code \(code), environment mismatch, anisette stage), and the automatic rotated-identity retry did not pass either. This is not a password problem. Try another anisette server; do not keep retrying sign-in.")
        case .unclassifiedRejection(let code, _):
            // -20970: meaning not verified, so the copy names it
            // as an unclassified rejection and invents no cause.
            return signCopy("苹果返回未分类的拒绝码（代码 \(code)，登录阶段），具体原因未确认，不要反复重试登录；稍后再试或先在苹果官网确认账号状态。",
                            "Apple returned an unclassified rejection code (\(code), sign-in stage); the cause is not confirmed. Do not keep retrying sign-in; try later or check the account on Apple's site first.")
        case .grandSlam(let code, _):
            return signCopy("苹果登录服务返回错误（代码 \(code)，登录阶段），稍后重试；反复出现时先在苹果官网确认账号状态，不要连续重试。",
                            "Apple sign-in returned error \(code) (sign-in stage). Retry later, or check the account on Apple's site.")
        case .developer(let code, _):
            return signCopy("登录已通过，但苹果开发者服务返回错误（代码 \(code)，申请证书阶段），稍后重试。",
                            "Sign-in passed, but the Apple Developer service returned error \(code) (certificate stage). Retry later.")
        case .http(let status):
            return signCopy("苹果服务器返回 HTTP ", "Apple returned HTTP ") + String(status)
                + signCopy("（网络阶段），稍后重试或换网络。", " (network stage). Retry later or on another network.")
        case .noPersonalTeam:
            return signCopy("这个 Apple ID 没有可用的个人团队。", "No personal team on this Apple ID.")
        case .certificateLimit:
            return signCopy("免费团队已有一张开发证书，苹果不允许再申请。不会替你吊销它（吊销会让用它签的应用失效）；请用原证书导入，或在苹果开发者网站吊销后重试。",
                            "The free team already has a development certificate. It will not be revoked for you; import it, or revoke it on Apple's developer site and retry.")
        case .appIDLimit:
            return signCopy("免费账号的 App ID 数量已达上限（7 天内最多 10 个），等旧的过期后再试。",
                            "Free-account App ID limit reached (10 per 7 days). Wait for old ones to expire.")
        case .invalidResponse:
            return signCopy("苹果返回了无法识别的响应，稍后重试。", "Unrecognised response from Apple. Retry later.")
        case .teamChoiceRequired:
            return signCopy("这个 Apple ID 有多个团队且未选择，已取消登录。重新登录并选择要使用的团队（续签应选当前安装的团队）。", "This Apple ID has several teams and none was chosen, so sign-in was cancelled. Sign in again and pick a team (for renewal, the installed copy's team).")
        }
    case let issue as ProvisioningError:
        switch issue {
        case .configuration:
            return signCopy("团队资料填写有误，请逐项核对 Issuer ID、Key ID、本机 UDID 和 .p8 密钥。",
                            "Team details are invalid. Check the Issuer ID, Key ID, device UDID and .p8 key.")
        case .device:
            return signCopy("苹果开发者账号里没有这台已注册且启用的设备，请核对 UDID。",
                            "This device is not registered and enabled on the developer account. Check the UDID.")
        case .certificate:
            return signCopy("苹果开发者账号里找不到与本机证书对应的证书。",
                            "No matching certificate was found on the developer account.")
        case .bundle:
            return signCopy("苹果开发者账号里缺少紫序或其扩展的 App ID。",
                            "An App ID for LilaShift or an extension is missing on the developer account.")
        case .invalidResponse:
            return signCopy("苹果开发者服务返回了无法识别的响应，稍后重试。",
                            "Unrecognised response from the developer service. Retry later.")
        case .apple(let status, _) where status == 401 || status == 403:
            return signCopy("开发者服务未授权此操作，请核对团队和权限。", "The developer service did not authorize this action. Check your team and permissions.")
        case .apple(let status, _):
            return signCopy("苹果开发者服务返回 HTTP \(status)，稍后重试或换网络。",
                            "The developer service returned HTTP \(status). Retry later or on another network.")
        }
    case let issue as DVTError: return signingDVTDescription(issue, stage: nil)
    case let issue as DVTInstallError:
        switch issue {
        case .transport(let stage, let underlying):
            return signingDVTDescription(underlying, stage: stage)
        case .invalidPackage(let detail):
            return signCopy("安装包检查未通过（检查阶段：\(detail)），未提交安装。",
                            "Package inspection failed (validate stage: \(detail)); nothing was installed.")
        case .fairPlayEncrypted:
            return signCopy("该应用带有 FairPlay 加密，无法签名安装。", "This app is FairPlay-encrypted and cannot be signed.")
        case .alreadyInProgress:
            return signCopy("已有签名或安装任务正在进行，请等它结束。", "Another signing or install task is already running.")
        case .cancelled:
            return signCopy("操作已取消。", "The operation was cancelled.")
        case .lookupMismatch(let detail):
            return signCopy("安装后回读确认失败（回读阶段：\(detail)），请打开应用核对是否已安装。",
                            "Post-install verification failed (lookupAfter stage: \(detail)). Open the app to check whether it installed.")
        case .notInstalled:
            return signCopy("该应用已不在设备上，续签已暂停，不会重新安装它。", "This app is no longer installed; renewal is paused and will not reinstall it.")
        case .installedMismatch:
            return signCopy("设备上已是其他版本，续签已暂停，不会用旧缓存覆盖。", "A different version is installed; renewal is paused and will not overwrite it with the old cache.")
        case .generic(let stage, let message):
            return signCopy("本机安装通道在\(signingInstallStageName(stage))阶段出错（\(message)），请确认配对与回环连接后重试。",
                            "The local install channel failed at the \(stage.rawValue) stage (\(message)). Check pairing and the loopback, then retry.")
        }
    case let issue as SigningImportStepError:
        // An import failure that localises itself: the step
        // that stopped, plus the original error domain and
        // code, so a screenshot of the message is enough to
        // pin the failing call without a diagnostics export.
        let ns = issue.underlying
        return signCopy("导入更新包在「\(issue.stepChinese)」步骤失败（\(ns.domain) · 错误码 \(ns.code)），请重试；若反复出现，请导出诊断后反馈。",
                        "Importing the update package failed at the \"\(issue.stepEnglish)\" step (\(ns.domain) · code \(ns.code)). Retry, or export diagnostics if it keeps happening.")
    default:
        let ns = error as NSError
        return signCopy("操作失败（\(ns.domain) · 错误码 \(ns.code)），请重试；若反复出现，请导出诊断后反馈。",
                        "The operation failed (\(ns.domain) · code \(ns.code)). Retry, or export diagnostics if it keeps happening.")
    }
}

/// The original diagnosis of a signing failure as a stable
/// code string, for the stage line recorded with the last
/// result. Never a user-facing sentence: the enum case (with
/// its associated values) exactly as the chain raised it, so
/// a screenshot of the line identifies the guard that fired.
func signingDiagnosticCode(for error: Error) -> String {
    switch error {
    case let staged as SigningStageError:
        return signingDiagnosticCode(for: staged.underlying)
    case let failure as SigningFailure:
        return "SigningFailure.\(failure.rawValue)"
    case let issue as SigningProfileError:
        return "SigningProfileError(component: \(issue.componentID), diagnosis: \(issue.diagnosis))"
    case let issue as SigningRenameError:
        return "SigningRenameError(original: \(issue.originalMainID), renamed: \(issue.renamedMainID), missing: \(issue.missingComponents.map(\.renamedID).joined(separator: ",")))"
    case let issue as SigningLocalError:
        return "SigningLocalError.\(issue)"
    case let issue as SigningEnhancementError:
        return "SigningEnhancementError.\(issue)"
    case let issue as OTAUpdateHandoffError:
        return "OTAUpdateHandoffError.\(issue)"
    case let issue as SigningPackageIssue:
        return "SigningPackageIssue.\(issue)"
    default:
        let ns = error as NSError
        return "\(ns.domain)#\(ns.code)"
    }
}

/// Decides the message after a save: success is claimed only
/// when the post-save overview readback also succeeded. An
/// overview error is never overwritten by a "saved" message.
func signingSaveOutcome(success: String, overviewError: String?) -> (message: String, ok: Bool) {
    if let overviewError { return (overviewError, false) }
    return (success, true)
}

/// User-facing reason a recorded app's renewal is paused,
/// with the way out. Shown in the list and in results.
func signingSuspensionDescription(_ reason: SignedAppSuspension) -> String {
    switch reason {
    case .notInstalled:
        return signCopy("续签已暂停：该应用已不在设备上，不会自动重新安装。重新安装后可恢复续签，或移除这条记录。",
                        "Renewal paused: this app is no longer installed and will not be reinstalled automatically. Reinstall it to resume, or remove the record.")
    case .installedVersionMismatch:
        return signCopy("续签已暂停：设备上已是其他版本，不会用旧缓存覆盖。手动导入当前版本安装后将更新记录，或移除这条记录。",
                        "Renewal paused: a different version is installed and will not be overwritten by the old cache. Import and install the current version to update the record, or remove it.")
    case .installedUnverifiable:
        return signCopy("续签已暂停：无法确认设备上安装的版本，未冒险覆盖。确认安装通道正常后恢复续签重试。",
                        "Renewal paused: the installed version could not be confirmed, so nothing was overwritten. Resume to retry once the install channel works.")
    case .cacheMissing:
        return signCopy("续签已暂停：本机续签缓存已不存在。重新导入该应用安装后将重建缓存，或移除这条记录。",
                        "Renewal paused: the renewal cache is gone. Import and install the app again to rebuild it, or remove the record.")
    case .cacheMismatch:
        return signCopy("续签已暂停：续签缓存与记录的标识或版本不一致，未使用它安装。清理缓存后重新导入，或移除这条记录。",
                        "Renewal paused: the cache does not match the recorded identifier or version and was not used. Clear the cache and re-import, or remove the record.")
    case .cacheSaveFailed:
        return signCopy("续签已暂停：上次安装已确认，但续签缓存保存失败，记录可能与设备不一致。重新导入当前版本安装可修复，或移除这条记录。",
                        "Renewal paused: the last install was verified but saving the renewal cache failed, so the record may not match the device. Re-import the current version to repair, or remove the record.")
    }
}

/// Partial-success suffix when the install verified but
/// saving the renewal cache and/or record did not. Empty
/// on a clean commit; never turns a verified install into
/// a reported failure.
func signingCacheOutcomeSuffix(_ commit: SigningCacheCommit) -> String {
    guard let error = commit.error, !commit.cacheSaved else { return "" }
    let reason: String
    switch error {
    case .outOfSpace:
        reason = signCopy("磁盘空间不足", "not enough disk space")
    case .copyFailed:
        reason = signCopy("缓存复制失败", "the cache copy failed")
    case .verificationFailed:
        reason = signCopy("缓存校验未通过", "cache verification failed")
    case .registryFailed:
        reason = signCopy("续签记录保存失败", "saving the renewal record failed")
    case .storageUnavailable:
        reason = signCopy("本机存储目录不可用", "the local storage directory is unavailable")
    }
    if commit.registrySaved {
        return signCopy("。但续签缓存保存失败（\(reason)）；记录已更新且旧缓存仍为同一版本，下次续签前请确认缓存可用，必要时重新导入。",
                        ". But saving the renewal cache failed (\(reason)); the record was updated and the old cache is the same version. Check the cache before the next renewal, or re-import.")
    }
    return signCopy("。但续签缓存与记录保存失败（\(reason)），自动续签未建立或已暂停；请重新导入当前版本安装以修复。",
                    ". But saving the renewal cache and record failed (\(reason)); auto-renewal was not established or is paused. Re-import the current version to repair.")
}

/// One failure shape everywhere (status line, saved last
/// result and notification): stage, reason and next step.
/// A bare "failed" or a raw error sentence is never the
/// whole report.
func signingFailureMessage(stage: String, reason: String, next: String) -> String {
    signCopy("失败 · 阶段：\(stage) · 原因：\(reason) · 下一步：\(next)",
             "Failed · Stage: \(stage) · Reason: \(reason) · Next: \(next)")
}

func signingFailureMessage(stage: String, error: Error, next: String) -> String {
    signingFailureMessage(stage: stage, reason: signingDescription(error), next: next)
}

/// Remaining time for one expiry, never rounded up into a
/// day that is not there and never negative.
func signingRemainingText(expiry: Date, now: Date = Date()) -> String {
    let seconds = expiry.timeIntervalSince(now)
    if seconds <= 0 {
        return signCopy("已过期", "Expired")
    }
    let days = Int(seconds / 86400)
    let hours = Int(seconds.truncatingRemainder(dividingBy: 86400) / 3600)
    if days > 0 {
        return signCopy("剩余 \(days) 天 \(hours) 小时", "\(days)d \(hours)h left")
    }
    if hours > 0 {
        return signCopy("剩余 \(hours) 小时", "\(hours)h left")
    }
    let minutes = max(1, Int(seconds / 60))
    return signCopy("剩余 \(minutes) 分钟", "\(minutes)m left")
}

/// The distinct outcomes a renewal check can end in. They
/// are not interchangeable: "checked, nothing due" is not
/// "renewed", "install submitted" is only waiting for
/// verification, and "could not check" (busy, cancelled by
/// the system, waiting out a retry) is not a renewal
/// failure. The background task's completion flag follows
/// `backgroundTaskSucceeded`, so it matches the real result.
enum SigningCheckOutcome: String {
    case notChecked
    case checking
    case checkSucceeded
    case actionNeeded
    case checkFailed
    case noRenewalNeeded
    case waitingVerification
    case renewalSucceeded
    case renewalFailed
    case temporarilyUnableToCheck

    var title: String {
        switch self {
        case .notChecked: return signCopy("尚未检查", "Not checked yet")
        case .checking: return signCopy("正在检查", "Checking")
        case .checkSucceeded: return signCopy("检查成功", "Check succeeded")
        case .actionNeeded: return signCopy("检查完成 · 待处理", "Check complete · Action needed")
        case .checkFailed: return signCopy("检查失败", "Check failed")
        case .noRenewalNeeded: return signCopy("检查成功 · 无需续签", "Check succeeded · no renewal needed")
        case .waitingVerification: return signCopy("等待验证", "Waiting for verification")
        case .renewalSucceeded: return signCopy("续签成功（已回读确认）", "Renewal succeeded (verified)")
        case .renewalFailed: return signCopy("续签失败", "Renewal failed")
        case .temporarilyUnableToCheck: return signCopy("暂无法检查", "Temporarily unable to check")
        }
    }

    var isFailure: Bool {
        self == .checkFailed || self == .renewalFailed
            || self == .temporarilyUnableToCheck
    }

    /// Only a finished check with nothing outstanding, or a
    /// verified renewal, completes a background task
    /// successfully. Waiting, unable and failed do not.
    var backgroundTaskSucceeded: Bool {
        self == .checkSucceeded || self == .noRenewalNeeded
            || self == .renewalSucceeded
    }
}

private final class SigningNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SigningNotificationDelegate()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.identifier.hasPrefix("aurora.signing.") || notification.request.identifier.hasPrefix("aurora.sideload.") || notification.request.identifier == "aurora.audio.check" { handler([.banner, .list, .sound]) }
        else { handler([]) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        if request.identifier.hasPrefix("aurora.sideload."),
           let id = request.content.userInfo["trackedID"] as? String,
           let version = request.content.userInfo["version"] as? String {
            Task { @MainActor in await SideloadCenter.shared.follow(id: id, version: version) }
        } else if request.identifier.hasPrefix("aurora.signing.") {
            Task { @MainActor in SideloadCenter.shared.showSigning = true }
        }
    }
}

/// The persisted stage observation of one signing failure:
/// the chain stage that threw, the component it was guarding
/// (nil when the guard judged the whole package or the
/// material set, never one component) and the original
/// diagnosis code, exactly as raised.
struct SigningStageRecord: Equatable {
    let stage: SigningStage
    let componentID: String?
    let diagnosticCode: String
}

@MainActor
final class SigningCenter: ObservableObject {
    static let shared = SigningCenter()
    static let taskID = LilaBackgroundTaskID.resolve("com.fafa.lilashift.aurora.signing.refresh")
    private static let reminderPrefix = "aurora.signing.expiry."
    private static let remindedPrefix = "aurora.signing.reminded."
    private static let failureNotifiedPrefix = "aurora.signing.failureNotified."
    private static let autoKey = "aurora.signing.auto"
    private static let alertKey = "aurora.signing.notifications"
    private static let leadKey = "aurora.signing.reminderLeadDays"
    private static let retryKey = "aurora.signing.retry"
    private static let lastKey = "aurora.signing.lastResult"
    private static let lastAtKey = "aurora.signing.lastResultAt"
    private static let backgroundAtKey = "aurora.signing.backgroundAt"
    private static let backgroundOKKey = "aurora.signing.backgroundOK"
    private static let backgroundErrorKey = "aurora.signing.backgroundError"
    private static let backgroundOutcomeKey = "aurora.signing.backgroundOutcome"
    private static let lastFailedKey = "aurora.signing.lastResultFailed"
    private static let lastStageKey = "aurora.signing.lastStage"
    private static let lastComponentKey = "aurora.signing.lastComponent"
    private static let lastDiagnosticKey = "aurora.signing.lastDiagnostic"
    private static let checkOutcomeKey = "aurora.signing.checkOutcome"
    private static let checkAtKey = "aurora.signing.checkAt"
    private static let checkDetailKey = "aurora.signing.checkDetail"
    private static let scheduleRetryKey = "aurora.signing.scheduleRetry"
    private static let overviewFailuresKey = "aurora.signing.overviewFailures"
    private let worker = SigningWorker()
    private var checking = false
    private let defaults = UserDefaults.standard
    private let notifications = UNUserNotificationCenter.current()

    @Published private(set) var overview = SigningOverview()
    /// When the held overview was last read successfully;
    /// nil until the first successful read. Cache readers
    /// (the home status card) use it to tell a populated
    /// cache from a never-read one without re-reading.
    private(set) var overviewReadAt: Date?
    /// True when the last overview read failed: `overview`
    /// still holds the previous reading for display only
    /// and must not drive renewal, reminder or scheduling
    /// decisions until a fresh read succeeds.
    @Published private(set) var overviewStale = false
    @Published private(set) var overviewError = ""
    @Published private(set) var busy = false
    @Published private(set) var message = UserDefaults.standard.string(forKey: SigningCenter.lastKey) ?? ""

    /// The structured reason of the most recent OTA handoff
    /// rejection (nil when the last handoff import succeeded
    /// or none ran). The update pages read this to offer the
    /// direct-install fallback for the reasons that cannot be
    /// fixed on this device, instead of leaving the user with
    /// text directions only.
    @Published private(set) var lastHandoffError: OTAUpdateHandoffError?
    /// Whether `message` reports a failure, so the status
    /// line beside the install button can colour it. Stage
    /// updates and successes clear it.
    @Published private(set) var messageFailed =
        UserDefaults.standard.bool(forKey: SigningCenter.lastFailedKey)
    /// When `message` was recorded. The persisted record used to
    /// carry no time, so a failure left over from an earlier
    /// import (or an earlier version) read as the result of the
    /// operation just attempted; displays now show the time with
    /// the text. Records saved before this key existed have no
    /// stamp and display unchanged.
    @Published private(set) var messageAt: Date? =
        UserDefaults.standard.object(forKey: SigningCenter.lastAtKey) as? Date

    private static let lastResultDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    /// `message` with its recording time appended, for the
    /// places that present the persisted record while idle.
    var lastResultDisplayText: String {
        guard !message.isEmpty, let messageAt else { return message }
        return message + "（" + Self.lastResultDateFormatter.string(from: messageAt) + "）"
    }

    /// The stage observation recorded with the most recent
    /// signing failure: which chain stage threw, the
    /// component it was guarding (nil when the guard judged
    /// the whole package or the material set) and the
    /// original diagnosis code. Persisted with the last
    /// result and cleared by any later record that is not
    /// that failure, so the line never attaches to a result
    /// it did not come from.
    @Published private(set) var lastStageRecord: SigningStageRecord? = {
        let saved = UserDefaults.standard
        guard let raw = saved.string(forKey: SigningCenter.lastStageKey),
              let stage = SigningStage(rawValue: raw) else { return nil }
        return SigningStageRecord(
            stage: stage,
            componentID: saved.string(forKey: SigningCenter.lastComponentKey),
            diagnosticCode: saved.string(forKey: SigningCenter.lastDiagnosticKey) ?? "")
    }()

    /// The one-line stage observation shown under the last
    /// result on the signing page, present only when the
    /// recorded failure came through the instrumented
    /// signing chain.
    var lastResultStageDisplayText: String? {
        guard let stageRecord = lastStageRecord else { return nil }
        let component = stageRecord.componentID
            ?? signCopy("无组件上下文", "no component context")
        return signCopy(
            "阶段：\(stageRecord.stage.chineseName) · 组件：\(component) · 诊断：\(stageRecord.diagnosticCode)",
            "Stage: \(stageRecord.stage.englishName) · Component: \(component) · Diagnosis: \(stageRecord.diagnosticCode)")
    }
    /// Last renewal-check outcome and when it was reached,
    /// kept across launches so a reopened page does not
    /// present an old success as the current state.
    @Published private(set) var checkOutcome: SigningCheckOutcome =
        SigningCheckOutcome(rawValue:
            UserDefaults.standard.string(forKey: SigningCenter.checkOutcomeKey) ?? "")
        ?? .notChecked
    @Published private(set) var checkAt: Date? =
        UserDefaults.standard.object(forKey: SigningCenter.checkAtKey) as? Date
    @Published private(set) var checkDetail: String =
        UserDefaults.standard.string(forKey: SigningCenter.checkDetailKey) ?? ""
    /// Next background wake-up actually submitted, when one
    /// is pending. Nil means none is scheduled.
    @Published private(set) var nextBackgroundWake: Date?
    @Published private(set) var automatic = UserDefaults.standard.bool(forKey: autoKey)
    @Published private(set) var alerts = UserDefaults.standard.bool(forKey: alertKey)
    /// First-reminder lead; the 2-day attempt and 1-day
    /// urgent stages are fixed policy and cannot move later.
    @Published private(set) var reminderLeadDays: Int = {
        let saved = UserDefaults.standard.integer(forKey: SigningCenter.leadKey)
        return (3...6).contains(saved) ? saved : 3
    }()
    @Published private(set) var deliveryWarning = ""
    /// Last background check outcome, kept separate from
    /// `automatic`: being allowed to schedule is not the
    /// same as a background renewal having succeeded.
    @Published private(set) var lastBackgroundAt: Date? =
        UserDefaults.standard.object(forKey: SigningCenter.backgroundAtKey) as? Date
    @Published private(set) var lastBackgroundSucceeded: Bool? =
        UserDefaults.standard.object(forKey: SigningCenter.backgroundOKKey) as? Bool
    @Published private(set) var lastBackgroundError: String =
        UserDefaults.standard.string(forKey: SigningCenter.backgroundErrorKey) ?? ""
    @Published private(set) var lastBackgroundOutcome: SigningCheckOutcome? =
        UserDefaults.standard.string(forKey: SigningCenter.backgroundOutcomeKey)
            .flatMap(SigningCheckOutcome.init(rawValue:))
    /// App ID quota from the last live Apple query. Nil until
    /// a query succeeds; a failed query sets
    /// `appIDQuotaError` and never fills this with assumed
    /// numbers.
    @Published private(set) var appIDQuota: [AppleAppIDRecord]?
    @Published private(set) var appIDQuotaTeamIsFree: Bool?
    @Published private(set) var appIDQuotaProfileExpiry: [String: Date] = [:]
    @Published private(set) var appIDQuotaError = ""
    @Published private(set) var appIDQuotaLoading = false
    @Published private(set) var twoFactorPrompt: String?
    private var twoFactorContinuation: CheckedContinuation<String, Error>?

    /// An import paused for one decision: the package's main
    /// app is unprotected, but these extensions are
    /// FairPlay-encrypted and cannot be signed. The import only
    /// continues when the user confirms stripping exactly this
    /// set; the source URL is kept so the confirmation re-runs
    /// the same import instead of asking for the file again.
    struct ProtectedStripProposal: Equatable, Sendable {
        let sourceURL: URL
        /// App-relative paths of the protected extensions,
        /// sorted, e.g. "PlugIns/Share.appex".
        let components: [String]
    }
    @Published private(set) var protectedStripProposal: ProtectedStripProposal?
    @Published private(set) var teamChoices: [AppleTeam]?
    private var teamContinuation: CheckedContinuation<String, Error>?

    static func register() {
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil { center.delegate = SigningNotificationDelegate.shared }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            let work = Task { @MainActor in await shared.checkDue(background: true) }
            // System timeout: cancelling makes checkDue stop
            // at its next checkpoint, record "temporarily
            // unable" and submit a retry wake-up instead of
            // running on past the granted window.
            task.expirationHandler = { work.cancel() }
            Task {
                let ok = await work.value
                task.setTaskCompleted(success: ok && !work.isCancelled)
            }
        }
    }

    /// Returns the error description when the overview could
    /// not be read, so save flows can refuse to claim success
    /// on top of it. The message is still set for plain
    /// refresh callers that ignore the result.
    /// A failed read is returned to the caller and marks
    /// the held overview stale; renewal and scheduling
    /// must not act on the previous reading. The failure
    /// is recorded in the unified shape and persisted, so
    /// it survives a restart instead of reverting to the
    /// previous result.
    @discardableResult
    func readOverview() async -> String? {
        do {
            overview = try await worker.overview()
            if overview.legacySelfPackageIgnored {
                record(signCopy(
                    "旧版本遗留的待导入包是紫序自身，已忽略；紫序更新请走「软件更新」，或用本页的续签功能。",
                    "A legacy pending package turned out to be LilaShift itself and was ignored; update LilaShift from Software Update, or use this page's renewal."))
            }
            overviewReadAt = Date()
            overviewStale = false
            overviewError = ""
            defaults.set(0, forKey: Self.overviewFailuresKey)
            return nil
        } catch {
            let description = signingFailureMessage(
                stage: signCopy("读取签名概览", "reading the signing overview"),
                error: error,
                next: signCopy("打开签名页重试；读取成功前不会用旧概览续签或改提醒",
                               "retry on the Signing page; no renewal or reminder change uses the stale overview"))
            overviewStale = true
            overviewError = description
            record(description, failed: true)
            return description
        }
    }

    /// Records the status line. A failure that does not
    /// already carry stage/reason/next is wrapped so every
    /// failure reads the same way, and the failed flag is
    /// persisted with the text. When the failure carries a
    /// stage tag from the signing chain, the tag's three
    /// fields are persisted with the record (new fields only;
    /// the existing fields keep their meaning); any other
    /// record clears them, so a stage line never survives
    /// onto a result it did not come from.
    private func record(_ value: String, failed: Bool = false,
                        stageError: SigningStageError? = nil) {
        let text = failed && !value.contains(signCopy("阶段：", "Stage:"))
            ? signingFailureMessage(
                stage: signCopy("签名操作", "signing operation"),
                reason: value,
                next: signCopy("按提示处理后重试；反复出现请导出诊断反馈",
                               "follow the prompt and retry, or export diagnostics"))
            : value
        message = text
        messageFailed = failed
        let now = Date()
        messageAt = now
        defaults.set(text, forKey: Self.lastKey)
        defaults.set(failed, forKey: Self.lastFailedKey)
        defaults.set(now, forKey: Self.lastAtKey)
        if failed, let stageError {
            let stageRecord = SigningStageRecord(
                stage: stageError.stage,
                componentID: stageError.componentID,
                diagnosticCode: signingDiagnosticCode(for: stageError.underlying))
            lastStageRecord = stageRecord
            defaults.set(stageRecord.stage.rawValue, forKey: Self.lastStageKey)
            if let componentID = stageRecord.componentID {
                defaults.set(componentID, forKey: Self.lastComponentKey)
            } else {
                defaults.removeObject(forKey: Self.lastComponentKey)
            }
            defaults.set(stageRecord.diagnosticCode, forKey: Self.lastDiagnosticKey)
        } else {
            lastStageRecord = nil
            defaults.removeObject(forKey: Self.lastStageKey)
            defaults.removeObject(forKey: Self.lastComponentKey)
            defaults.removeObject(forKey: Self.lastDiagnosticKey)
        }
    }

    private func recordFailure(stage: String, reason: String, next: String) {
        record(signingFailureMessage(stage: stage, reason: reason, next: next),
               failed: true)
    }

    private func recordFailure(stage: String, error: Error, next: String) {
        record(signingFailureMessage(stage: stage, error: error, next: next),
               failed: true)
    }

    /// Sets the check outcome shown on the signing page and
    /// persisted for the next launch.
    private func setCheckOutcome(_ outcome: SigningCheckOutcome, detail: String = "") {
        checkOutcome = outcome
        checkAt = Date()
        checkDetail = detail
        defaults.set(outcome.rawValue, forKey: Self.checkOutcomeKey)
        defaults.set(checkAt, forKey: Self.checkAtKey)
        defaults.set(detail, forKey: Self.checkDetailKey)
    }

    private func permission(prompt: Bool) async throws {
        let settings = await notifications.notificationSettings()
        if settings.authorizationStatus == .notDetermined && prompt {
            if try await notifications.requestAuthorization(options: [.alert, .sound]) { return }
        }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            throw SigningLocalError.notificationPermission
        }
    }

    private func enqueue(_ text: String, id: String, date: Date? = nil) async throws {
        try await permission(prompt: false)
        let content = UNMutableNotificationContent()
        content.title = GestaltBrand.productTitle
        content.body = text
        content.sound = NotificationAudio.current
        let trigger = date.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false) }
        try await notifications.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// Every expiry that can need reminders or renewal:
    /// LilaShift itself plus each recorded app. Suspended
    /// records are excluded until resumed; an expired
    /// record never blocks the others.
    private var reminderCandidates: [SigningPolicy.ReminderCandidate] {
        var candidates: [SigningPolicy.ReminderCandidate] = []
        if let installed = overview.installed {
            candidates.append(SigningPolicy.ReminderCandidate(
                id: SigningPolicy.aurora,
                label: signCopy("当前紫序包", "This LilaShift package"),
                expiry: installed.expiry, suspended: false))
        }
        for app in overview.signedApps {
            candidates.append(SigningPolicy.ReminderCandidate(
                id: app.bundleID,
                label: signCopy("其他应用 \(app.bundleID)", "Other app \(app.bundleID)"),
                expiry: app.expiry, suspended: app.suspension != nil))
        }
        return candidates
    }

    private var reminderPlan: SigningPolicy.ReminderPlan {
        SigningPolicy.reminderPlan(candidates: reminderCandidates, now: Date(),
                                   firstLeadDays: reminderLeadDays)
    }

    private func clearReminderMarkers() {
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(Self.remindedPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    private func removeAllReminders() async {
        let pending = await notifications.pendingNotificationRequests()
        notifications.removePendingNotificationRequests(withIdentifiers:
            pending.map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) })
        clearReminderMarkers()
    }

    /// Synchronises per-app staged reminders with the
    /// current records. Future expiries get first/attempt/
    /// urgent reminders per app; already-expired entries
    /// get one expired notice per expiry; having nothing
    /// to remind about is success, not an error. Immediate
    /// stages fire once per expiry (marker), never on
    /// every refresh, and stale reminders from removed or
    /// renewed records are withdrawn.
    private func syncReminder() async throws {
        let plan = reminderPlan
        var desired: Set<String> = []
        var jobs: [(id: String, text: String, date: Date?, expiry: Date, marker: String)] = []
        for item in plan.scheduled {
            let id = Self.reminderPrefix + item.candidateID + "." + item.kind.rawValue
            desired.insert(id)
            let text: String
            switch item.kind {
            case .first:
                text = signCopy("\(item.label) 的签名将在 \(item.leadDays) 天内到期，请检查续签。到期时间 ",
                                "\(item.label) signing expires within \(item.leadDays) days. Check renewal. Expires ")
                    + item.expiry.formatted()
            case .attempt:
                text = signCopy("\(item.label) 的签名还有 2 天到期，自动续签将尝试运行；也可打开紫序立即续签。到期时间 ",
                                "\(item.label) signing expires in 2 days. Auto-renewal will try; or open LilaShift to renew now. Expires ")
                    + item.expiry.formatted()
            case .urgent:
                text = signCopy("重要：\(item.label) 的签名将在 1 天内到期，请立即打开紫序续签。到期时间 ",
                                "Important: \(item.label) signing expires within 1 day. Open LilaShift and renew now. Expires ")
                    + item.expiry.formatted()
            }
            jobs.append((id, text, item.date, item.expiry,
                         Self.remindedPrefix + item.candidateID + "." + item.kind.rawValue))
        }
        for item in plan.expired {
            let id = Self.reminderPrefix + item.candidateID + ".expired"
            desired.insert(id)
            let text = signCopy("\(item.label) 的签名已过期（到期时间 ",
                                "\(item.label) signing has expired (expired ")
                + item.expiry.formatted()
                + signCopy("）。打开紫序续签或重新安装；其他应用的提醒不受影响。",
                           "). Open LilaShift to renew or reinstall; other apps' reminders are unaffected.")
            jobs.append((id, text, nil, item.expiry,
                         Self.remindedPrefix + item.candidateID + ".expired"))
        }
        // Paused records get no automatic attempt and no
        // wake-up, but their expiry still matters: one
        // notice per expiry says renewal is paused instead
        // of silently letting the app lapse.
        for app in overview.signedApps where app.suspension != nil
            && app.expiry.timeIntervalSinceNow <= Double(reminderLeadDays) * 86400 {
            let id = Self.reminderPrefix + app.bundleID + ".suspended"
            desired.insert(id)
            let text = signCopy(
                "其他应用 \(app.bundleID) 的签名到期时间 ",
                "Other app \(app.bundleID) signing expires ")
                + app.expiry.formatted()
                + signCopy("，且续签已暂停，不会自动续签。打开紫序处理这条记录。",
                           ", and renewal is paused, so it will not renew automatically. Open LilaShift to handle this record.")
            jobs.append((id, text, nil, app.expiry,
                         Self.remindedPrefix + app.bundleID + ".suspended"))
        }
        let pending = await notifications.pendingNotificationRequests()
        notifications.removePendingNotificationRequests(withIdentifiers:
            pending.map(\.identifier).filter {
                $0.hasPrefix(Self.reminderPrefix) && !desired.contains($0)
            })
        for job in jobs {
            let alreadyPending = pending.contains {
                $0.identifier == job.id && $0.content.body == job.text
            }
            if alreadyPending { continue }
            let immediate = job.date.map { $0.timeIntervalSinceNow <= 2 } ?? true
            if immediate, defaults.object(forKey: job.marker) as? Date == job.expiry {
                continue
            }
            try await enqueue(job.text, id: job.id, date: job.date)
            if let date = job.date, date.timeIntervalSinceNow > 5 {
                guard await notifications.pendingNotificationRequests()
                    .contains(where: { $0.identifier == job.id }) else {
                    throw SigningLocalError.reminderMissing
                }
            }
            defaults.set(job.expiry, forKey: job.marker)
        }
    }

    /// Records a result and notifies it. The notification
    /// carries the same text (failures already in the
    /// unified stage/reason/next shape); a delivery failure
    /// is its own structured warning and never turns the
    /// result itself into a success or hides it.
    private func notifyResult(_ text: String, failed: Bool = false,
                              stageError: SigningStageError? = nil) async {
        record(text, failed: failed, stageError: stageError)
        do {
            try await enqueue(message, id: "aurora.signing." + UUID().uuidString)
            deliveryWarning = ""
        } catch {
            deliveryWarning = signingFailureMessage(
                stage: signCopy("发送结果通知", "sending the result notification"),
                error: error,
                next: signCopy("在系统设置中允许紫序通知；结果已记录在签名页",
                               "allow LilaShift notifications in Settings; the result is recorded on the Signing page"))
        }
    }

    /// Recomputes reminders and the background wake-up from
    /// the current records after any change (install,
    /// renewal, removal, suspension, material save).
    /// Returns the structured failure, if any, so callers
    /// (especially the background check) report the real
    /// outcome instead of assuming scheduling worked.
    /// A stale overview syncs nothing: withdrawing or
    /// re-adding reminders from an old reading could drop
    /// a live reminder or duplicate one.
    @discardableResult
    private func syncScheduling() async -> String? {
        if overviewStale {
            let failure = signingFailureMessage(
                stage: signCopy("同步提醒与后台调度", "syncing reminders and background scheduling"),
                reason: signCopy("签名概览读取失败，旧概览不能用于改提醒或调度",
                                 "the signing overview could not be read, so the stale overview cannot change reminders or scheduling"),
                next: signCopy("打开签名页重试读取；现有提醒保持不变",
                               "retry reading on the Signing page; existing reminders are unchanged"))
            deliveryWarning = failure
            return failure
        }
        var failure: String?
        if alerts {
            do { try await syncReminder() } catch {
                failure = signingFailureMessage(
                    stage: signCopy("同步到期提醒", "syncing expiry reminders"),
                    error: error,
                    next: signCopy("允许紫序通知后打开签名页重试；下次检查会再次同步",
                                   "allow notifications, then reopen Signing to retry; the next check syncs again"))
            }
        }
        if automatic {
            do {
                try schedule()
                defaults.removeObject(forKey: Self.scheduleRetryKey)
            } catch {
                // Scheduling failed: keep the user's choice,
                // say so in the failure shape, and mark a
                // retry time the next foreground/background
                // check honours instead of silently having
                // no wake-up at all.
                let retryAt = Date().addingTimeInterval(900)
                defaults.set(retryAt, forKey: Self.scheduleRetryKey)
                let schedulingFailure = signingFailureMessage(
                    stage: signCopy("提交后台续签调度", "submitting background renewal scheduling"),
                    error: error,
                    next: signCopy("保持自动续签开启，打开紫序时会重试调度（不早于 \(retryAt.formatted(date: .omitted, time: .shortened))）；到期前也可手动续签",
                                   "keep auto-renewal on; scheduling retries when LilaShift opens (not before \(retryAt.formatted(date: .omitted, time: .shortened))), or renew manually before expiry"))
                failure = failure.map { $0 + "\n" + schedulingFailure }
                    ?? schedulingFailure
            }
        }
        deliveryWarning = failure ?? ""
        return failure
    }

    /// Changing the lead time reschedules pending reminders;
    /// already-reminded markers are cleared so an earlier
    /// lead can still fire for the same expiry.
    func setReminderLeadDays(_ days: Int) async {
        let clamped = min(6, max(3, days))
        guard clamped != reminderLeadDays else { return }
        reminderLeadDays = clamped
        defaults.set(clamped, forKey: Self.leadKey)
        guard alerts else { return }
        if await readOverview() != nil { return }
        await removeAllReminders()
        do { try await syncReminder(); deliveryWarning = "" }
        catch {
            deliveryWarning = signingFailureMessage(
                stage: signCopy("同步到期提醒", "syncing expiry reminders"),
                error: error,
                next: signCopy("允许紫序通知后重试；下次检查会再次同步",
                               "allow notifications and retry; the next check syncs again"))
            record(deliveryWarning, failed: true)
        }
    }

    @discardableResult
    func setAlerts(_ enabled: Bool) async -> Bool {
        do {
            if enabled {
                // Reminders are computed from the overview;
                // never from a stale one.
                if await readOverview() != nil { return false }
                try await permission(prompt: true)
                // Expired-only or empty record sets still
                // enable alerts: future records sync when
                // they appear.
                try await syncReminder()
            } else {
                let wasAutomatic = automatic
                disableAuto()
                await removeAllReminders()
                if wasAutomatic {
                    record(signCopy("到期提醒已关闭，自动续签也已随之关闭（自动续签依赖提醒通知结果）。需要时重新开启两者。",
                                    "Expiry alerts are off, so auto-renewal was turned off with them. Turn both back on when needed."))
                }
            }
            alerts = enabled
            defaults.set(enabled, forKey: Self.alertKey)
            deliveryWarning = ""
            return true
        } catch {
            deliveryWarning = signingFailureMessage(
                stage: signCopy(enabled ? "开启到期提醒" : "关闭到期提醒",
                                enabled ? "enabling expiry alerts" : "disabling expiry alerts"),
                error: error,
                next: signCopy("在系统设置中允许紫序通知后重试；提醒未开启",
                               "allow LilaShift notifications in Settings and retry; alerts were not enabled"))
            record(deliveryWarning, failed: true)
            return false
        }
    }

    /// Submits the next background wake-up at the earliest
    /// attempt window (or soon when something is due or
    /// expired). With nothing to renew there is simply no
    /// wake-up; that is not an error and does not turn
    /// automatic renewal off.
    private func schedule() throws {
        guard let wake = reminderPlan.nextWake else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
            nextBackgroundWake = nil
            return
        }
        // One pending request per identifier: submitting
        // again replaces it, so repeated checks never stack
        // duplicate background tasks.
        let request = BGProcessingTaskRequest(identifier: Self.taskID)
        request.requiresExternalPower = false
        request.requiresNetworkConnectivity =
            overview.hasTeam || overview.appleIDUsername != nil
        let retry = defaults.object(forKey: Self.retryKey) as? Date ?? .distantPast
        let scheduleRetry = defaults.object(forKey: Self.scheduleRetryKey) as? Date
            ?? .distantPast
        request.earliestBeginDate = max(retry, scheduleRetry, wake,
                                        Date().addingTimeInterval(300))
        try BGTaskScheduler.shared.submit(request)
        nextBackgroundWake = request.earliestBeginDate
    }

    /// Generic retry wake-up used when the overview could
    /// not be read or the system cut a check short, so the
    /// plan-based wake cannot be computed. Backs off on
    /// repeated overview failures instead of waking every
    /// few minutes forever.
    private func scheduleRetryWakeup() {
        guard automatic else { return }
        let failures = defaults.integer(forKey: Self.overviewFailuresKey) + 1
        defaults.set(failures, forKey: Self.overviewFailuresKey)
        let delay: TimeInterval = failures <= 1 ? 900 : (failures == 2 ? 3600 : 14400)
        let request = BGProcessingTaskRequest(identifier: Self.taskID)
        request.requiresExternalPower = false
        request.requiresNetworkConnectivity = false
        request.earliestBeginDate = Date().addingTimeInterval(delay)
        do {
            try BGTaskScheduler.shared.submit(request)
            nextBackgroundWake = request.earliestBeginDate
        } catch {
            nextBackgroundWake = nil
            deliveryWarning = signingFailureMessage(
                stage: signCopy("提交后台重试调度", "submitting the background retry"),
                error: error,
                next: signCopy("打开紫序时会再次检查；到期前也可手动续签",
                               "the next time LilaShift opens it checks again; or renew manually before expiry"))
        }
    }

    private func disableAuto() {
        automatic = false
        defaults.set(false, forKey: Self.autoKey)
        defaults.removeObject(forKey: Self.retryKey)
        defaults.removeObject(forKey: Self.scheduleRetryKey)
        nextBackgroundWake = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
    }

    /// What still prevents automatic renewal from working,
    /// in plain terms, from the current overview. Empty
    /// means the material conditions are met; notification
    /// permission is checked separately when enabling.
    /// The current package, the imported certificate, the
    /// saved profiles and other apps are judged separately:
    /// one being present never stands in for another.
    /// Material-only blockers, shared by the global switch
    /// and per-app auto-renewal resume.
    var signingMaterialBlockers: [String] {
        var blockers: [String] = []
        if overviewStale {
            blockers.append(signCopy("签名概览读取失败，暂无法确认续签条件",
                                     "the signing overview could not be read, so renewal conditions cannot be confirmed"))
            return blockers
        }
        if !overview.materialSaved {
            blockers.append(signCopy("先导入自己的 .p12 或 .pfx 证书，再选择匹配的 .mobileprovision 描述文件。当前安装的有效期不代表已导入证书。",
                                     "Import your .p12 or .pfx and matching .mobileprovision files. The installed app’s expiry is separate."))
        } else if overview.certificateUnreadable {
            blockers.append(signCopy("已保存的导入证书无法解析：请重新导入 .p12/.pfx 证书包",
                                     "the saved imported certificate cannot be parsed: re-import the .p12/.pfx archive"))
        } else if let expiry = overview.certificateExpiry, expiry <= Date() {
            blockers.append(signCopy("导入证书已过期（\(expiry.formatted(date: .abbreviated, time: .omitted))）：请换未过期的证书",
                                     "the imported certificate has expired (\(expiry.formatted(date: .abbreviated, time: .omitted))): use an unexpired certificate"))
        }
        let canRefreshProfiles = overview.appleIDUsername != nil || overview.hasTeam
        if overview.profileCount == 0 && !canRefreshProfiles {
            blockers.append(signCopy("请选择与证书、设备和应用匹配的描述文件。含扩展的应用还需覆盖每个扩展。",
                                     "Add matching profiles for this certificate, device, app and all extensions."))
        } else if overview.profileUnreadableCount > 0 {
            blockers.append(signCopy("有描述文件读取失败，请检查已保存的签名资料。",
                                     "Some saved profiles are unreadable. Check the saved signing material."))
        } else if let latest = overview.latestProfileExpiry,
                  latest <= Date(), !canRefreshProfiles {
            blockers.append(signCopy("所有已保存的描述文件都已过期，请先更新描述文件。",
                                     "All saved profiles have expired. Update the profiles first."))
        }
        return blockers
    }

    /// Known blockers for a tap on Renew LilaShift. The actual signing
    /// checks still verify the components and the extension of validity.
    var selfInstallBlocker: String? {
        if let reason = signingMaterialBlockers.first { return reason }
        guard overview.installed != nil else {
            return signCopy("未读到当前安装包的签名信息，请检查安装来源和软件更新。",
                            "This install’s signature is unavailable. Check the installation source and Software Update.")
        }
        if overview.pendingRenewalUnreadable {
            return signCopy("上次续签记录读取失败，请先检查续签状态。",
                            "The previous renewal record is unreadable. Check the renewal status first.")
        }
        if overview.installPairingRecordPresent != true { return overview.installChannelStatus }
        if !overview.hasTeam && overview.appleIDUsername == nil && overview.capabilities?.selfRenewal == false {
            return signCopy("请检查主程序及扩展的描述文件，确保涵盖本机、权限匹配且可延长有效期。",
                            "Check that profiles for this app and its extensions cover this device, grant the required capabilities and extend validity.")
        }
        return nil
    }

    var autoRenewalBlockers: [String] {
        var blockers = signingMaterialBlockers
        if overviewStale { return blockers }
        if overview.installed == nil && overview.signedApps.isEmpty {
            blockers.append(signCopy("当前紫序包到期未读取到，且没有其他应用续签记录，暂无可自动续签的对象",
                                     "this package's expiry could not be read and there are no other-app records, so there is nothing to auto-renew yet"))
        }
        if overview.installed != nil,
           overview.capabilities?.selfRenewal != true,
           overview.signedApps.allSatisfy({ !$0.autoRenewActive }) {
            blockers.append(signCopy("当前保存资料不能续签当前紫序包（见证书能力检测），且没有可自动续签的其他应用",
                                     "the saved material cannot renew this package (see the capability check) and no other app can auto-renew"))
        }
        if overview.registryUnreadable {
            blockers.append(signCopy("其他应用续签记录无法读取，自动续签条件暂无法确认",
                                     "the other-app renewal records could not be read, so conditions cannot be confirmed"))
        }
        return blockers
    }

    /// Non-blocking conditions worth stating when enabling:
    /// renewal can be allowed but will fail at install time
    /// until these are fixed.
    var autoRenewalWarnings: [String] {
        var warnings: [String] = []
        if !overviewStale && overview.installPairingRecordPresent != true {
            warnings.append(overview.installChannelStatus)
        }
        if overview.installed == nil && !overview.signedApps.isEmpty {
            warnings.append(signCopy("当前紫序包到期未读取到：自动续签只会处理其他应用记录，不会冒充当前包到期",
                                     "this package's expiry could not be read: auto-renewal will only handle other-app records"))
        }
        if overview.installed != nil,
           overview.capabilities?.selfRenewal != true,
           overview.signedApps.contains(where: { $0.autoRenewActive }) {
            warnings.append(signCopy("当前保存资料不能续签当前紫序包，只能自动续签其他应用（见证书能力检测）",
                                     "the saved material cannot renew this package, only other apps (see the capability check)"))
        }
        return warnings
    }

    func setAutomatic(_ enabled: Bool) async {
        guard enabled else {
            disableAuto()
            record(signCopy("自动续签已关闭，到期提醒保持不变。",
                            "Auto-renewal is off; expiry alerts are unchanged."))
            return
        }
        // Conditions are checked on a fresh overview before
        // the switch turns on; missing material is named
        // instead of enabling a switch that can only fail.
        if await readOverview() != nil { return }
        let blockers = autoRenewalBlockers
        guard blockers.isEmpty else {
            recordFailure(
                stage: signCopy("开启自动续签", "enabling auto-renewal"),
                reason: blockers.joined(separator: signCopy("；", "; ")),
                next: signCopy("补齐上述资料后重新开启；开关保持关闭",
                               "provide the missing material, then enable again; the switch stays off"))
            return
        }
        guard await setAlerts(true), alerts else { return }
        // Allowed to schedule from here on. A scheduling
        // submission failure is reported as a failure and
        // retried on the next check; it does not silently
        // revoke the user's choice, and it is not confused
        // with a background renewal having succeeded.
        automatic = true
        defaults.set(true, forKey: Self.autoKey)
        let warnings = autoRenewalWarnings
        if let failure = await syncScheduling() {
            record(failure, failed: true)
        } else if !warnings.isEmpty {
            record(signCopy("自动续签已开启。注意：", "Auto-renewal is on. Note: ")
                   + warnings.joined(separator: signCopy("；", "; ")))
        } else {
            record(signCopy("自动续签已开启，将在到期前 2 天起尝试（系统决定后台实际运行时间）。",
                            "Auto-renewal is on; attempts start 2 days before expiry (iOS decides when background work runs)."))
        }
        _ = await checkDue()
    }

    private func recordBackground(outcome: SigningCheckOutcome, error: String) {
        lastBackgroundAt = Date()
        lastBackgroundOutcome = outcome
        lastBackgroundSucceeded = outcome.backgroundTaskSucceeded
        lastBackgroundError = outcome.backgroundTaskSucceeded ? "" : error
        defaults.set(lastBackgroundAt, forKey: Self.backgroundAtKey)
        defaults.set(outcome.backgroundTaskSucceeded, forKey: Self.backgroundOKKey)
        defaults.set(lastBackgroundError, forKey: Self.backgroundErrorKey)
        defaults.set(outcome.rawValue, forKey: Self.backgroundOutcomeKey)
    }

    /// One renewal check. Every exit carries a distinct
    /// outcome (see SigningCheckOutcome) and the returned
    /// flag is that outcome's background-task success, so
    /// the system completion, the signing page and the
    /// saved state all describe the same real result. A
    /// failed overview read aborts the check: the previous
    /// overview is never used to renew, remind or schedule.
    @discardableResult
    func checkDue(background: Bool = false) async -> Bool {
        guard !busy, !checking else {
            // A duplicate foreground call is coalesced into
            // the running check and must not overwrite its
            // outcome; a background task that could not run
            // records that honestly for itself.
            if background {
                recordBackground(outcome: .temporarilyUnableToCheck, error: signingFailureMessage(
                    stage: signCopy("后台续签检查", "background renewal check"),
                    reason: signCopy("已有签名任务在进行，本次后台检查未运行",
                                     "another signing task was running; this background check did not run"),
                    next: signCopy("下次后台调度或打开紫序时会再次检查",
                                   "the next background wake-up or opening LilaShift checks again")))
            }
            return false
        }
        checking = true
        defer { checking = false }
        setCheckOutcome(.checking)

        func finish(_ outcome: SigningCheckOutcome, detail: String = "",
                    error: String = "") -> Bool {
            setCheckOutcome(outcome, detail: detail)
            if background { recordBackground(outcome: outcome, error: error) }
            return outcome.backgroundTaskSucceeded
        }
        func cancelled() -> Bool {
            guard Task.isCancelled else { return false }
            // System cut the background window short (or the
            // caller cancelled): not a renewal failure, and
            // a retry wake-up is submitted before returning.
            scheduleRetryWakeup()
            return true
        }
        let cancelledDetail = signCopy(
            "检查被系统超时终止，未完成；已安排后台重试，打开紫序也会再次检查。",
            "The check was cut short by the system and did not finish; a background retry is scheduled and opening LilaShift checks again.")

        let pending = await worker.pending()
        guard automatic || alerts || pending != nil else {
            return finish(.checkSucceeded, detail: signCopy(
                "自动续签与到期提醒均关闭，且没有待验证的续签。",
                "Auto-renewal and alerts are off, and no renewal is waiting for verification."))
        }
        if let overviewFailure = await readOverview() {
            scheduleRetryWakeup()
            return finish(.checkFailed, detail: overviewFailure,
                          error: overviewFailure)
        }
        if overview.registryUnreadable || overview.pendingRenewalUnreadable {
            let failure = signingFailureMessage(
                stage: signCopy("读取续签记录", "reading renewal records"),
                reason: signCopy("其他应用续签记录或待验证续签记录无法读取，未用不完整的记录续签或改提醒",
                                 "the other-app or pending-renewal records could not be read; nothing was renewed or rescheduled from incomplete records"),
                next: signCopy("打开签名页检查记录；反复出现请导出诊断反馈",
                               "check the records on the Signing page, or export diagnostics"))
            record(failure, failed: true)
            scheduleRetryWakeup()
            return finish(.checkFailed, detail: failure, error: failure)
        }
        if cancelled() {
            return finish(.temporarilyUnableToCheck, detail: cancelledDetail,
                          error: cancelledDetail)
        }

        var failure = ""
        var renewedCount = 0
        if let pending {
            do {
                if try await worker.confirm(pending) {
                    await worker.recordRenewal(succeeded: true, expiry: pending.expected.expiry)
                    try await worker.clearPending()
                    defaults.removeObject(forKey: Self.retryKey)
                    renewedCount += 1
                    await notifyResult(signCopy("当前紫序包续签成功（已回读确认），有效期已更新至 ",
                                                "This package renewed (verified); valid through ")
                                       + pending.expected.expiry.formatted())
                    if let overviewFailure = await readOverview() {
                        scheduleRetryWakeup()
                        return finish(.checkFailed,
                                      detail: signCopy("续签已验证成功，但随后概览读取失败，未继续用旧概览检查其他应用。",
                                                       "Renewal was verified, but reading the overview then failed; other apps were not checked from the stale overview."),
                                      error: overviewFailure)
                    }
                } else if Date().timeIntervalSince(pending.requested) > 600 {
                    await worker.recordRenewal(succeeded: false, expiry: nil)
                    try await worker.clearPending()
                    failure = signingFailureMessage(
                        stage: signCopy("验证当前紫序包续签", "verifying this package's renewal"),
                        reason: signCopy("已安装的描述文件没有更新，有效期未延长",
                                         "the installed profiles did not change and validity was not extended"),
                        next: signCopy("打开签名页检查签名资料与安装通道后手动续签",
                                       "check the signing material and install channel on the Signing page, then renew manually"))
                    await notifyResult(failure, failed: true)
                } else {
                    let detail = signCopy(
                        "上次续签已提交安装，仍在等待重新打开后回读验证；提交安装不算续签成功。",
                        "The last renewal install was submitted and is still waiting for readback verification after reopening; submission is not success.")
                    _ = await syncScheduling()
                    return finish(.waitingVerification, detail: detail, error: detail)
                }
            } catch {
                if cancelled() {
                    return finish(.temporarilyUnableToCheck, detail: cancelledDetail,
                                  error: cancelledDetail)
                }
                let verifyFailure = signingFailureMessage(
                    stage: signCopy("验证当前紫序包续签", "verifying this package's renewal"),
                    error: error,
                    next: signCopy("打开签名页检查签名资料后重试；待验证记录已保留",
                                   "check the signing material on the Signing page and retry; the pending record is kept"))
                record(verifyFailure, failed: true)
                scheduleRetryWakeup()
                return finish(.checkFailed, detail: verifyFailure,
                              error: verifyFailure)
            }
        }

        var schedulingFailure = await syncScheduling()
        let dueApps = overview.signedApps.filter {
            $0.autoRenewActive && $0.expiry.timeIntervalSinceNow <= 2 * 86400
        }
        let pausedDueApps = overview.signedApps.filter {
            !$0.autoRenewActive && $0.expiry.timeIntervalSinceNow <= 2 * 86400
        }
        let selfDue = overview.installed.map {
            $0.expiry.timeIntervalSinceNow <= 2 * 86400
        } ?? false
        guard automatic else {
            if !failure.isEmpty {
                return finish(.renewalFailed, detail: failure, error: failure)
            }
            if let schedulingFailure {
                return finish(.checkFailed, detail: schedulingFailure,
                              error: schedulingFailure)
            }
            if renewedCount > 0 {
                return finish(.renewalSucceeded, detail: messageFailed
                                  ? signCopy("续签成功（已回读确认）。", "Renewal succeeded (verified).")
                                  : message)
            }
            if selfDue || !dueApps.isEmpty || !pausedDueApps.isEmpty {
                return finish(.checkSucceeded, detail: signCopy(
                    "检查成功：有签名将在 2 天内到期或已过期，但自动续签未开启，只会提醒。",
                    "Check succeeded: a signature expires within 2 days or has expired, but auto-renewal is off, so only reminders run."))
            }
            return finish(.noRenewalNeeded, detail: signCopy(
                "检查成功：当前紫序包与其他应用记录均未到续签时间。",
                "Check succeeded: neither this package nor other-app records are due for renewal."))
        }

        // Other apps first: renewing LilaShift reinstalls this
        // process and may terminate it before they run.
        // Suspended and stopped records are skipped; expired
        // ones are due immediately.
        var retryWaiting: [Date] = []
        for app in dueApps {
            if cancelled() {
                return finish(.temporarilyUnableToCheck, detail: cancelledDetail,
                              error: cancelledDetail)
            }
            let key = "aurora.signing.appRetry." + app.bundleID
            let retry = defaults.object(forKey: key) as? Date ?? .distantPast
            guard retry <= Date() else { retryWaiting.append(retry); continue }
            defaults.set(Date().addingTimeInterval(4 * 3600), forKey: key)
            if await renewSignedApp(app, scheduled: true) {
                defaults.removeObject(forKey: key)
                renewedCount += 1
            } else {
                if Task.isCancelled {
                    // Do not make a system timeout wait out
                    // the full failure back-off.
                    defaults.set(Date().addingTimeInterval(900), forKey: key)
                    _ = cancelled()
                    return finish(.temporarilyUnableToCheck, detail: cancelledDetail,
                                  error: cancelledDetail)
                }
                if failure.isEmpty { failure = message }
            }
            if let overviewFailure = await readOverview() {
                scheduleRetryWakeup()
                return finish(failure.isEmpty ? .checkFailed : .renewalFailed,
                              detail: signCopy("续签后概览读取失败，已停止继续检查，未用旧概览续签其余应用。",
                                               "Reading the overview after renewal failed; the check stopped instead of renewing the rest from the stale overview."),
                              error: overviewFailure)
            }
        }

        var selfSubmitted = false
        if let expiry = overview.installed?.expiry,
           expiry.timeIntervalSinceNow <= 2 * 86400 {
            if cancelled() {
                return finish(.temporarilyUnableToCheck, detail: cancelledDetail,
                              error: cancelledDetail)
            }
            let retry = defaults.object(forKey: Self.retryKey) as? Date ?? .distantPast
            if retry > Date() {
                retryWaiting.append(retry)
            } else if await install(renewSelf: true, scheduled: true) {
                // Submitted only: success is decided by the
                // readback after reopening, not here.
                selfSubmitted = true
            } else if Task.isCancelled {
                defaults.set(Date().addingTimeInterval(900), forKey: Self.retryKey)
                _ = cancelled()
                return finish(.temporarilyUnableToCheck, detail: cancelledDetail,
                              error: cancelledDetail)
            } else if failure.isEmpty {
                failure = message
            }
        }

        if let overviewFailure = await readOverview() {
            scheduleRetryWakeup()
            return finish(failure.isEmpty ? .checkFailed : .renewalFailed,
                          detail: signCopy("检查末尾概览读取失败，未用旧概览同步提醒或调度。",
                                           "Reading the overview at the end of the check failed; reminders and scheduling were not synced from the stale overview."),
                          error: overviewFailure)
        }
        if let finalSchedulingFailure = await syncScheduling() {
            schedulingFailure = finalSchedulingFailure
        }

        if !failure.isEmpty {
            let detail = selfSubmitted
                ? failure + signCopy(" 当前紫序包续签已提交安装，仍等待回读验证。",
                                     " This package's renewal was submitted and is still waiting for verification.")
                : failure
            return finish(.renewalFailed, detail: detail, error: detail)
        }
        if selfSubmitted {
            let detail = signCopy(
                "当前紫序包续签已提交安装，等待重新打开后回读验证；提交安装不算成功。",
                "This package's renewal install was submitted; waiting for readback verification after reopening. Submission is not success.")
            return finish(.waitingVerification, detail: detail, error: detail)
        }
        if renewedCount > 0 {
            if let schedulingFailure {
                return finish(.checkFailed,
                              detail: signCopy("续签已成功，但提醒或后台调度同步失败。",
                                               "Renewal succeeded, but syncing reminders or background scheduling failed."),
                              error: schedulingFailure)
            }
            return finish(.renewalSucceeded, detail: messageFailed
                                  ? signCopy("续签成功（已回读确认）。", "Renewal succeeded (verified).")
                                  : message)
        }
        if let nextRetry = retryWaiting.min() {
            let detail = signCopy(
                "有续签已到期但在失败重试等待中，下次尝试不早于 ",
                "A renewal is due but waiting out its failure retry; next attempt not before ")
                + nextRetry.formatted()
                + signCopy("。也可打开签名页手动续签。", ". You can also renew manually on the Signing page.")
            return finish(.temporarilyUnableToCheck, detail: detail, error: detail)
        }
        if let schedulingFailure {
            if !messageFailed { record(schedulingFailure, failed: true) }
            return finish(.checkFailed, detail: schedulingFailure,
                          error: schedulingFailure)
        }
        if !pausedDueApps.isEmpty {
            return finish(.checkSucceeded, detail: signCopy(
                "检查成功：有其他应用已到续签时间，但其续签已暂停或已停止，未自动续签。",
                "Check succeeded: an other app is due, but its renewal is paused or stopped, so it was not renewed automatically."))
        }
        return finish(.noRenewalNeeded, detail: signCopy(
            "检查成功：当前紫序包与其他应用记录均未到续签时间。",
            "Check succeeded: neither this package nor other-app records are due for renewal."))
    }

    func save(archive: Data, password: String, profiles: [Data], team: DeveloperTeam?,
              deviceUDID: String? = nil) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        do {
            let before = overview.profileCount
            let count = try await worker.configure(archive: archive, password: password, profiles: profiles, team: team,
                                     deviceUDID: deviceUDID)
            let overviewError = await readOverview()
                ?? (overview.profileCount == count ? nil : signingDescription(SigningLocalError.readback))
            let outcome = signingSaveOutcome(
                success: signCopy("签名资料已加密保存在本机，描述文件 \(before) → \(overview.profileCount) 个（已校验与证书匹配及权限）。",
                                  "Signing material saved encrypted on this device; profiles \(before) → \(overview.profileCount), verified against the certificate and entitlements."),
                overviewError: overviewError)
            record(outcome.message, failed: !outcome.ok)
            if outcome.ok {
                // Only a confirmed save turns automatic
                // renewal off and recomputes reminders; a
                // failed save keeps the previous setup.
                disableAuto()
                if let schedulingFailure = await syncScheduling(), !messageFailed {
                    record(schedulingFailure, failed: true)
                }
            }
            return outcome.ok
        } catch { record(signingDescription(error), failed: true); return false }
    }

    /// Adds profiles to the saved certificate (no .p12 re-import).
    func saveProfiles(_ profiles: [Data], deviceUDID: String? = nil) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        do {
            let before = overview.profileCount
            let count = try await worker.addProfiles(profiles, deviceUDID: deviceUDID)
            let overviewError = await readOverview()
                ?? (overview.profileCount == count ? nil : signingDescription(SigningLocalError.readback))
            let outcome = signingSaveOutcome(
                success: signCopy("描述文件已合并保存，描述文件 \(before) → \(overview.profileCount) 个（已校验与证书匹配及权限）。",
                                  "Profiles merged and saved; \(before) → \(overview.profileCount) profiles, verified against the certificate and entitlements."),
                overviewError: overviewError)
            record(outcome.message, failed: !outcome.ok)
            if outcome.ok {
                // Only a confirmed save turns automatic
                // renewal off and recomputes reminders; a
                // failed save keeps the previous setup.
                disableAuto()
                if let schedulingFailure = await syncScheduling(), !messageFailed {
                    record(schedulingFailure, failed: true)
                }
            }
            return outcome.ok
        } catch { record(signingDescription(error), failed: true); return false }
    }

    /// Next-step text for the two export paths, chosen by the
    /// actual failure instead of one template for all of them:
    /// a team/device profile rejection is fixed by replacing
    /// the material, a storage/keychain failure by freeing
    /// space or re-importing the identity, and anything else
    /// keeps the general material check.
    static func exportNextStep(for error: Error) -> String {
        if let staged = error as? SigningStageError {
            // The stage tag is observation metadata: the next
            // step is still chosen by the original error.
            return exportNextStep(for: staged.underlying)
        }
        if let local = error as? SigningLocalError {
            switch local {
            case .profileTeamMismatch, .profileDeviceMismatch, .profileDeviceUnknown:
                return signCopy("这份描述文件与当前证书或本机设备对不上：换回与证书同团队、且包含本机设备的描述文件后重试，在签名页重新校验材料",
                                      "The profile does not match this certificate or this device: switch back to a profile from the certificate's team that includes this device, re-check the material on the signing page, then retry")
            case .storage, .keychain:
                return signCopy("本机存储或钥匙串读写失败：先确认储存空间充足，再到签名页重新导入证书后重试",
                                      "Local storage or keychain access failed: free up storage space, re-import the certificate on the signing page, then retry")
            case .staleTask:
                return signCopy("材料状态已变化：回到签名页刷新概览后重新发起导出",
                                      "The material state changed: refresh the overview on the signing page, then start the export again")
            default:
                break
            }
        }
        return signCopy("核对原包名、设备和所有扩展的描述文件后重试", "Check the original ID, device and profiles for every extension")
    }

    @discardableResult
    func exportLocalIPA(_ selected: PendingImport) async -> LocalSignedIPA? {
        guard !busy, !overviewStale, overview.usesImportedIdentity,
              overview.manualInstallBlocker(for: selected, renameTarget: nil) == nil else {
            record(signingDescription(SigningLocalError.staleTask), failed: true)
            return nil
        }
        busy = true
        messageFailed = false
        message = signCopy("正在本机签名并复核 IPA…", "Signing and checking the IPA on this device…")
        defer { busy = false }
        do {
            let item = try await worker.signedFile(for: selected)
            record(signCopy("已签名，选择保存位置。尚未安装。", "Signed. Choose a save location. Not installed."))
            return item
        } catch {
            record(signingFailureMessage(stage: signCopy("签名导出", "Signing for export"), error: error,
                    next: Self.exportNextStep(for: error)), failed: true,
                   stageError: error as? SigningStageError)
            return nil
        }
    }

    func finishLocalExport(saved: Bool) {
        record(saved ? signCopy("已导出签名 IPA，尚未安装。", "Signed IPA saved, not installed.")
                     : signCopy("已取消保存，原 IPA 保持不变。", "Save cancelled. Original IPA unchanged."))
    }

    /// Builds the bound-certificate export package on explicit
    /// user request (the view confirms first). The package is
    /// only generated, never shared or saved by the centre —
    /// presenting it is the view's share sheet, so nothing
    /// leaves the app without the user's share action.
    @discardableResult
    func exportBoundCertificate() async -> BoundCertificateExport? {
        guard !busy, !overviewStale, overview.usesImportedIdentity else {
            record(signingDescription(SigningLocalError.staleTask), failed: true)
            return nil
        }
        busy = true
        messageFailed = false
        message = signCopy("正在打包绑定证书…", "Packing the bound certificate…")
        defer { busy = false }
        do {
            let item = try await worker.boundCertificateExport()
            record(signCopy("证书导出包已生成，选择保存或分享位置。", "Certificate export ready. Choose where to save or share it."))
            return item
        } catch {
            record(signingFailureMessage(stage: signCopy("导出绑定证书", "exporting the bound certificate"), error: error,
                    next: Self.exportNextStep(for: error)), failed: true)
            return nil
        }
    }

    /// URL of the staged pending-import package, for callers
    /// that keep a share/export reference to a package they just
    /// imported (source-store downloads). Identity must be
    /// checked against `overview.pendingImport` by the caller.
    func pendingPackageURL() async -> URL? {
        await worker.pendingPackageURL()
    }

    @discardableResult
    func importIPA(_ url: URL) async -> Bool {
        await runImport(
            stage: signCopy("导入 IPA", "importing the IPA"),
            next: signCopy("检查文件来源、下载状态与本机剩余空间后重试", "Check the file source, download status and free space, then retry"),
            protectedStripSource: url) {
            try await worker.importIPA(url)
        }
    }

    /// Re-runs the paused import with exactly the proposed
    /// protected extensions stripped. The proposal is consumed
    /// either way; if the package changed under us and a new
    /// protected set shows up, runImport raises a fresh
    /// proposal for that set instead of failing silently.
    @discardableResult
    func confirmProtectedStrip() async -> Bool {
        guard let proposal = protectedStripProposal else { return false }
        protectedStripProposal = nil
        return await runImport(
            stage: signCopy("导入 IPA", "importing the IPA"),
            next: signCopy("检查文件来源、下载状态与本机剩余空间后重试", "Check the file source, download status and free space, then retry"),
            protectedStripSource: proposal.sourceURL) {
            try await worker.importIPA(
                proposal.sourceURL,
                strippingProtectedExtensions: Set(proposal.components))
        }
    }

    func dismissProtectedStripProposal() {
        protectedStripProposal = nil
    }

    /// OTA 官方更新包的移交导入：凭据在 worker 侧消费，
    /// 并按续签同口径补团队/延寿/组件校验；任一失败，
    /// 具体原因经本中心的 message 就地显示在更新页，
    /// 不跳转、不静默。成功后更新包进待导入区，与普通
    /// 导入在签名页的后续流程完全一致。
    @discardableResult
    func importOTAUpdate(url: URL, credential: OTAUpdateHandoffCredential) async -> Bool {
        lastHandoffError = nil
        return await runImport(
            stage: signCopy("导入更新包", "importing the update package"),
            next: signCopy("回到软件更新页重新校验下载后再试", "re-verify the download on the Software Update page and try again")) {
            try await worker.importOTAUpdateIPA(url, credential: credential)
        }
    }

    /// Pre-download material gate for the OTA update page:
    /// delegates to the worker's precheck (same terms as the
    /// import-time verification, judged before a byte is
    /// downloaded). Consumes nothing.
    func otaUpdateMaterialRejection(variant: OTAPackageVariant) async -> OTAUpdateHandoffError? {
        await worker.otaUpdateMaterialRejection(variant: variant)
    }

    private func runImport(stage: String, next: String,
                           protectedStripSource: URL? = nil,
                           body: () async throws -> Void) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        messageFailed = false
        message = signCopy("正在校验安装包与扩展…", "Validating the app and extensions…")
        defer { busy = false }
        do {
            try await body()
        } catch {
            // A package whose only protection sits in named
            // extensions is not a failed import: it pauses here
            // as a proposal (the main app is unprotected), and
            // the import completes only when the user confirms
            // stripping exactly those extensions. This is not
            // recorded as a failure — nothing went wrong yet.
            if let source = protectedStripSource,
               let issue = error as? SigningPackageIssue,
               case .protectedComponents(let components) = issue {
                protectedStripProposal = ProtectedStripProposal(
                    sourceURL: source, components: components)
                _ = await readOverview()
                record(issue.message, failed: false)
                return false
            }
            // The OTA handoff path never strips (there is no
            // strip source), so a protected extension in an
            // update package is a dead end for this channel —
            // not a strip proposal. Name that instead of
            // borrowing the plain-import "strip and continue"
            // next step, which this path cannot offer.
            if protectedStripSource == nil,
               let issue = error as? SigningPackageIssue,
               case .protectedComponents = issue {
                let failure = signingFailureMessage(
                    stage: stage,
                    reason: signCopy("更新包包含受保护扩展，无法通过更新通道导入",
                                     "the update package contains protected extensions and cannot be imported through the update channel"),
                    next: signCopy("改用官网直装获取完整安装包",
                                   "get the full package from the official direct-install site instead"))
                record(failure, failed: true)
                _ = await readOverview()
                record(failure, failed: true)
                return false
            }
            let recovery: String
            if let handoffError = error as? OTAUpdateHandoffError {
                // Per-reason next step from the handoff error
                // itself — never the caller's generic template
                // (a team mismatch retried through re-download
                // fails identically forever).
                lastHandoffError = handoffError
                recovery = handoffError.nextStep
            }
            else if let issue = error as? SigningPackageIssue { recovery = issue.next }
            else if case .useRenewal? = error as? SigningLocalError {
                recovery = signCopy("打开「软件更新」或「续签中心」", "Open Software Update or Renewal")
            } else { recovery = next }
            let failure = signingFailureMessage(
                stage: stage, error: error, next: recovery)
            record(failure, failed: true)
            // Refresh the lists, but keep the import failure
            // as the reported result even if that read also
            // fails (the stale flag still records it).
            _ = await readOverview()
            record(failure, failed: true)
            return false
        }
        if await readOverview() != nil { return false }
        record(signCopy("请核对应用标识和版本后再安装。", "Check the identifier and version before installing."))
        return true
    }

    /// Renew one previously signed other app from its kept
    /// IPA. The record snapshot shown in the interface is
    /// the task identity; the pending manual import is a
    /// separate area and is never touched by renewal.
    @discardableResult
    func renewSignedApp(_ app: SignedAppRecord, scheduled: Bool = false) async -> Bool {
        await perform(task: .renewApp(app), scheduled: scheduled)
    }

    func setAutoRenew(_ app: SignedAppRecord, enabled: Bool) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        if enabled {
            if await readOverview() != nil { return }
            var blockers = signingMaterialBlockers
            if let current = overview.signedApps.first(where: { $0.bundleID == app.bundleID }) {
                if current.suspension != nil {
                    blockers.append(signCopy("该应用续签已暂停：请先用「恢复续签」重新核对设备安装状态",
                                             "this app's renewal is paused: use Resume renewal first to re-check the installed state"))
                }
                if overview.cacheMissingIDs.contains(app.bundleID) {
                    blockers.append(signCopy("续签缓存已不存在：请重新导入该应用安装以重建缓存",
                                             "the renewal cache is gone: import and install the app again to rebuild it"))
                }
            } else {
                blockers.append(signCopy("该应用记录已不在列表中，请刷新后重新选择",
                                         "this app's record is no longer listed; refresh and select again"))
            }
            guard blockers.isEmpty else {
                recordFailure(
                    stage: signCopy("恢复 \(app.bundleID) 自动续签", "resuming auto-renewal for \(app.bundleID)"),
                    reason: blockers.joined(separator: signCopy("；", "; ")),
                    next: signCopy("补齐上述条件后重新开启；自动续签保持停止",
                                   "meet the conditions above, then enable again; auto-renewal stays stopped"))
                return
            }
        }
        do {
            try await worker.setAutoRenew(app.bundleID, enabled: enabled)
            record(enabled
                ? signCopy("\(app.bundleID) 已恢复自动续签。", "\(app.bundleID) auto-renewal resumed.")
                : signCopy("\(app.bundleID) 已停止自动续签，记录与缓存保留。", "\(app.bundleID) auto-renewal stopped; record and cache kept."))
        } catch { record(signingDescription(error), failed: true) }
        await readOverview()
        if let schedulingFailure = await syncScheduling(), !messageFailed {
            record(schedulingFailure, failed: true)
        }
    }

    /// Activates or deactivates one recorded app in the
    /// free-account slot set, through the existing record
    /// management path. Deactivation keeps the record, cache
    /// and installed app; it only leaves the active set (and
    /// therefore automatic renewal).
    func setSignedAppActive(_ app: SignedAppRecord, active: Bool) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.setSignedAppActive(app.bundleID, active: active)
            record(active
                ? signCopy("\(app.bundleID) 已加入激活集。", "\(app.bundleID) joined the active set.")
                : signCopy("\(app.bundleID) 已停用并移出激活集，记录与缓存保留，设备上的应用未受影响。",
                           "\(app.bundleID) deactivated and removed from the active set; record and cache kept, the installed app is untouched."))
        } catch { record(signingDescription(error), failed: true) }
        await readOverview()
        if let schedulingFailure = await syncScheduling(), !messageFailed {
            record(schedulingFailure, failed: true)
        }
    }

    func resumeSignedApp(_ app: SignedAppRecord) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        if await readOverview() != nil { return }
        if overview.cacheMissingIDs.contains(app.bundleID) {
            recordFailure(
                stage: signCopy("恢复 \(app.bundleID) 续签", "resuming renewal for \(app.bundleID)"),
                reason: signCopy("续签缓存已不存在，恢复后也无法续签",
                                 "the renewal cache is gone, so resuming cannot renew it"),
                next: signCopy("重新导入该应用安装以重建缓存，或移除这条记录",
                               "import and install the app again to rebuild the cache, or remove the record"))
            return
        }
        do {
            try await worker.resumeSignedApp(app.bundleID)
            record(signCopy("\(app.bundleID) 已恢复续签，下次检查会重新核对设备上的实际安装状态。",
                            "\(app.bundleID) renewal resumed; the next check re-verifies what is actually installed."))
        } catch { record(signingDescription(error), failed: true) }
        await readOverview()
        if let schedulingFailure = await syncScheduling(), !messageFailed {
            record(schedulingFailure, failed: true)
        }
    }

    func removeSignedApp(_ app: SignedAppRecord, clearCache: Bool) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.removeSignedApp(app.bundleID, clearCache: clearCache)
            record(signCopy("已移除 \(app.bundleID) 的续签记录\(clearCache ? "与缓存" : "")，设备上的应用未受影响。",
                            "Removed the renewal record\(clearCache ? " and cache" : "") for \(app.bundleID); the installed app is untouched."))
        } catch { record(signingDescription(error), failed: true) }
        await readOverview()
        if let schedulingFailure = await syncScheduling(), !messageFailed {
            record(schedulingFailure, failed: true)
        }
    }

    func clearSignedAppCache(_ app: SignedAppRecord) async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.clearSignedAppCache(app.bundleID)
            record(signCopy("已清理 \(app.bundleID) 的续签缓存，续签已暂停；重新导入安装可重建。",
                            "Cleared the renewal cache for \(app.bundleID); renewal is paused until it is imported and installed again."))
        } catch { record(signingDescription(error), failed: true) }
        await readOverview()
        if let schedulingFailure = await syncScheduling(), !messageFailed {
            record(schedulingFailure, failed: true)
        }
    }

    /// Install the pending manual import the user confirmed.
    /// The confirmed identity must still be the pending one.
    /// `renameTarget` is the bound identifier the user
    /// confirmed renaming to, when the saved certificate
    /// cannot sign the package under its own identifier.
    @discardableResult
    func installPending(_ pending: PendingImport,
                        renameTarget: String? = nil,
                        enhancements: SigningEnhancements = .none,
                        pluginIDs: [String] = [],
                        pluginWeakDowngrade: Bool = false,
                        stripComponentIDs: [String] = []) async -> Bool {
        guard !overviewStale else {
            record(overviewError, failed: true)
            return false
        }
        if let reason = overview.manualInstallBlocker(for: pending, renameTarget: renameTarget,
                                                       requiresIncreasedMemory: enhancements.increasedMemory,
                                                       stripComponentIDs: stripComponentIDs) {
            record(reason, failed: true)
            return false
        }
        return await perform(task: .manual(pending), scheduled: false,
                      renameTarget: renameTarget,
                      enhancements: enhancements,
                      pluginIDs: pluginIDs,
                      pluginWeakDowngrade: pluginWeakDowngrade,
                      stripComponentIDs: stripComponentIDs)
    }

    /// Main Info.plist of the pending import for the
    /// enhancement preview and plist editor; nil (with the
    /// reason recorded) when it cannot be read.
    func pendingInfoPlist() async -> [String: Any]? {
        // No pending import (for example just installed):
        // nothing to preview, and not a failure to report.
        guard overview.pendingImport != nil else { return nil }
        do { return try await worker.pendingInfoPlist() } catch {
            record(signingDescription(error), failed: true)
            return nil
        }
    }

    /// One batch item's outcome, in selection order.
    struct BatchResult: Identifiable {
        let id = UUID()
        var name: String
        var succeeded: Bool
        var detail: String
    }

    /// Batch sign-and-install with unified enhancements:
    /// each IPA is imported and installed in turn through
    /// the same single-package path. A rename needs individual
    /// confirmation; never map a whole batch to one target.
    /// The display name is resolved from `nameTemplate`
    /// ({name} = original name, {n} = position). A failure
    /// is recorded for that item and the batch continues;
    /// the summary names every outcome, never a blanket
    /// success. Returns per-item results for the interface.
    @discardableResult
    func installBatch(urls: [URL], nameTemplate: String?,
                      enhancements: SigningEnhancements) async -> [BatchResult] {
        var results: [BatchResult] = []
        var seenIDs = Set<String>()
        for (offset, url) in urls.enumerated() {
            let label = url.deletingPathExtension().lastPathComponent
            guard await importIPA(url), let pending = overview.pendingImport else {
                results.append(BatchResult(
                    name: label, succeeded: false,
                    detail: message.isEmpty
                        ? signCopy("导入失败", "Import failed") : message))
                continue
            }
            guard overview.pendingRenameCandidates.isEmpty else {
                results.append(BatchResult(
                    name: label, succeeded: false,
                    detail: signCopy("已跳过：需要更改包名，请单独导入并确认目标包名。",
                                     "Skipped: a rename is required. Import separately and confirm the target identifier.")))
                continue
            }
            guard seenIDs.insert(pending.bundleID.lowercased()).inserted else {
                results.append(BatchResult(
                    name: label, succeeded: false,
                    detail: signCopy("已跳过：同一批次中包名重复，请单独确认是否覆盖。",
                                     "Skipped: duplicate identifier in this batch. Confirm replacement separately.")))
                continue
            }
            var itemEnhancements = enhancements
            if let nameTemplate,
               !nameTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let info = await pendingInfoPlist()
                let original = (info?["CFBundleDisplayName"] as? String)
                    ?? (info?["CFBundleName"] as? String)
                    ?? pending.bundleID
                do {
                    itemEnhancements.displayName =
                        try SigningEnhancements.batchDisplayName(
                            template: nameTemplate,
                            originalName: original, index: offset + 1)
                } catch {
                    results.append(BatchResult(
                        name: label, succeeded: false,
                        detail: signingDescription(error)))
                    continue
                }
            }
            let ok = await installPending(
                pending,
                enhancements: itemEnhancements)
            results.append(BatchResult(
                name: itemEnhancements.displayName ?? label,
                succeeded: ok, detail: message))
        }
        let succeeded = results.filter(\.succeeded).count
        record(signCopy(
            "批量签名完成：\(succeeded)/\(results.count) 个成功。其余项目请查看逐项结果和设备实际安装状态。",
            "Batch signing finished: \(succeeded)/\(results.count) succeeded. For other items check each result and the device’s install status."),
            failed: succeeded != results.count)
        return results
    }

    @discardableResult
    func install(renewSelf: Bool, scheduled: Bool = false) async -> Bool {
        guard renewSelf else {
            // Manual installs go through installPending so
            // the confirmed identity is bound to the task.
            guard let pending = overview.pendingImport else {
                record(signingDescription(SigningLocalError.staleTask), failed: true)
                await readOverview()
                return false
            }
            return await installPending(pending)
        }
        return await perform(task: .renewSelf, scheduled: scheduled)
    }

    /// Scheduled-renewal failure notifications fire at most
    /// once per expiry per day; manual attempts always
    /// report. The message itself is still recorded.
    private func shouldNotifyFailure(id: String, expiry: Date?) -> Bool {
        let key = Self.failureNotifiedPrefix + id
        let stamp = expiry.map { String($0.timeIntervalSince1970) } ?? "none"
        if let saved = defaults.string(forKey: key) {
            let parts = saved.split(separator: "|")
            if parts.count == 2, String(parts[0]) == stamp,
               let at = TimeInterval(parts[1]),
               Date().timeIntervalSince1970 - at < 86400 {
                return false
            }
        }
        defaults.set(stamp + "|" + String(Date().timeIntervalSince1970), forKey: key)
        return true
    }

    @discardableResult
    private func perform(task: SigningInstallTask, scheduled: Bool,
                         renameTarget: String? = nil,
                         enhancements: SigningEnhancements = .none,
                         pluginIDs: [String] = [],
                         pluginWeakDowngrade: Bool = false,
                         stripComponentIDs: [String] = []) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false }
        let renewSelf = task.isSelfRenewal
        let appID: String? = renewSelf ? nil : task.bundleID
        let isRenewal: Bool = {
            if case .renewApp = task { return true }
            return false
        }()
        if renewSelf && !scheduled { await setAlerts(true) }
        message = signCopy("正在检查签名资料…", "Checking identity…")
        messageFailed = false
        if renewSelf { defaults.set(Date().addingTimeInterval(4 * 3600), forKey: Self.retryKey) }
        // Check again at execution time, independently of any cached peer.
        // Use the regular catch path so scheduled failures also get recorded.
        do {
            let paired = try? DVTPairingStore().hasPairingFile()
            overview.installPairingRecordPresent = paired
            guard paired == true else {
                throw InstallChannelPreflightError(reason: overview.installChannelStatus)
            }
            let outcome = try await worker.signAndInstall(
                task: task, renameTarget: renameTarget,
                enhancements: enhancements,
                pluginIDs: pluginIDs,
                pluginWeakDowngrade: pluginWeakDowngrade,
                stripComponentIDs: stripComponentIDs,
                twoFactor: { [weak self] kind in
                    guard let self, !scheduled else { throw AppleIDError.twoFactorRejected }
                    return try await self.requestTwoFactor(kind)
                }) { [weak self] stage in
                Task { @MainActor [weak self] in
                    if let self, self.busy {
                        self.message = signingStageDescription(stage)
                        self.messageFailed = false
                    }
                }
            }
            let receipt = outcome.receipt
            if renewSelf {
                setCheckOutcome(.waitingVerification, detail: signCopy(
                    "当前紫序包续签已提交安装，等待重新打开后回读验证；提交安装不算成功。",
                    "This package's renewal install was submitted; waiting for readback verification after reopening. Submission is not success."))
                record(signCopy("等待验证：已提交安装，重新打开紫序后回读核对有效期，核对延长才算续签成功。",
                                "Waiting for verification: install submitted. Reopen LilaShift to read back the expiry; only an extended expiry counts as renewal success."))
            } else if outcome.bundleID == SigningPolicy.aurora {
                let refreshError = await readOverview()
                var text = signCopy("设备已回读紫序更新版本 ", "Device reports updated LilaShift version ")
                    + receipt.version + " (" + receipt.build + ")"
                    + signCopy("。请重新打开紫序核对版本与到期日。", ". Reopen to check the version and expiry.")
                if let refreshError { text += " " + refreshError }
                record(text, failed: refreshError != nil)
            } else {
                // Wording follows the install kind decided
                // before the task: first install, ordinary
                // upgrade, or same-version renewal. Records
                // are keyed by the installed identifier, which
                // is the renamed one after a rename install.
                let previous = overview.signedApps.first(
                    where: { $0.bundleID == outcome.bundleID })
                let kindText: String
                if isRenewal {
                    kindText = signCopy("续签完成，设备已回读安装版本 ", "Renewed; device reports installed version ")
                } else if let previous,
                          previous.version != receipt.version || previous.build != receipt.build {
                    kindText = signCopy("升级完成，设备已回读安装版本 ", "Upgraded; device reports installed version ")
                } else if previous != nil {
                    kindText = signCopy("重新安装完成，设备已回读安装版本 ", "Reinstalled; device reports installed version ")
                } else {
                    kindText = signCopy("安装完成，设备已回读安装版本 ", "Installed; device reports installed version ")
                }
                let overviewFailure = await readOverview()
                let expiry = overviewFailure == nil ? overview.signedApps.first(
                    where: { $0.bundleID == outcome.bundleID })?.expiry : nil
                let renameText = outcome.renamedFrom.map { original in
                    String(format: hubText(
                        "。已改包名：%@ → %@，设备已按新包名回读确认",
                        ". Bundle ID renamed: %@ → %@; the device readback confirmed the new identifier"),
                        original, outcome.bundleID)
                } ?? ""
                let text = kindText
                    + receipt.version + " (\(receipt.build))"
                    + renameText
                    + (expiry.map { signCopy("，签名有效期至 ", ", signing valid through ") + $0.formatted() } ?? "")
                let effectiveStrip: [String] = {
                    if case .renewApp(let record) = task { return record.strippedComponentIDs ?? [] }
                    return stripComponentIDs
                }()
                let stripText = effectiveStrip.isEmpty ? "" : signCopy(
                    "。已按你的确认剥离 \(effectiveStrip.count) 个扩展（\(effectiveStrip.joined(separator: "、"))），这些扩展未安装、对应功能不可用；续签会沿用同一剥离集。",
                    ". Stripped \(effectiveStrip.count) extension(s) you confirmed (\(effectiveStrip.joined(separator: ", "))); they were not installed and their features are unavailable. Renewal reuses the same strip set.")
                var fullText = text + stripText + signingCacheOutcomeSuffix(outcome.cache)
                // Verified install, unconfirmed surroundings:
                // a failed overview read or cache save is a
                // partial result in the failure style, never
                // folded into a plain success.
                let partial = overviewFailure != nil || outcome.cache.error != nil
                if let overviewFailure {
                    fullText += signCopy("。但随后概览读取失败，未确认记录中的到期时间：",
                                         ". But reading the overview then failed, so the recorded expiry is unconfirmed: ")
                        + overviewFailure
                }
                if isRenewal {
                    await worker.recordRenewal(succeeded: true, expiry: expiry)
                    setCheckOutcome(partial ? .checkFailed : .renewalSucceeded,
                                    detail: fullText)
                    await notifyResult(fullText, failed: partial)
                } else { record(fullText, failed: partial) }
            }
            if let schedulingFailure = await syncScheduling(), !messageFailed {
                record(schedulingFailure, failed: true)
            }
            return true
        } catch {
            // Failure and cancellation refresh the lists so
            // the interface never keeps showing a task or
            // record state that no longer exists. The
            // pending import itself is untouched by renewal.
            // A failed refresh is appended, not substituted:
            // the original failure stays the headline, and
            // scheduling is not synced from the stale read.
            let overviewFailure = await readOverview()
            _ = await syncScheduling()
            let stageError = error as? SigningStageError
            let stage = renewSelf
                ? signCopy("当前紫序包续签", "renewing this package")
                : (isRenewal && appID != nil
                    ? signCopy("其他应用 \(appID!) 续签", "renewing other app \(appID!)")
                    : signCopy("签名安装", "signing and installing"))
            let channelFailure = error as? InstallChannelPreflightError
            let next = channelFailure != nil
                ? signCopy("请到「应用签名 → 续签中心 → 配对文件管理」检查后重试。",
                           "Check App Signing → Renewal centre → Pairing file and retry.")
                : (scheduled
                    ? signCopy("请按提示检查，自动续签将在重试时间后再尝试。", "Check the issue. Auto-renewal retries after its retry time.")
                    : signCopy("请按提示检查后手动重试。", "Check the issue and retry manually."))
            var text = signingFailureMessage(
                stage: stage, reason: channelFailure?.reason ?? signingDescription(error), next: next)
            if let overviewFailure {
                text += signCopy(" 另外，失败后概览读取也失败，未用旧概览同步提醒或调度：",
                                 " Reading the overview after the failure also failed; reminders and scheduling were not synced from the stale overview: ")
                    + overviewFailure
            }
            if renewSelf {
                await worker.recordRenewal(succeeded: false, expiry: nil)
                setCheckOutcome(.renewalFailed, detail: text)
                if scheduled, !shouldNotifyFailure(
                    id: SigningPolicy.aurora,
                    expiry: overviewStale ? nil : overview.installed?.expiry) {
                    record(text, failed: true, stageError: stageError)
                } else {
                    await notifyResult(text, failed: true, stageError: stageError)
                }
            } else if isRenewal, let appID {
                setCheckOutcome(.renewalFailed, detail: text)
                let expiry = overviewStale ? nil : overview.signedApps
                    .first(where: { $0.bundleID == appID })?.expiry
                if scheduled, !shouldNotifyFailure(id: appID, expiry: expiry) {
                    record(text, failed: true, stageError: stageError)
                } else {
                    await notifyResult(text, failed: true, stageError: stageError)
                }
            } else { record(text, failed: true, stageError: stageError) }
            return false
        }
    }

    /// Suspends the login flow until the user enters the verification
    /// code in the signing page.
    private func requestTwoFactor(_ kind: TwoFactorKind) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            twoFactorContinuation = continuation
            switch kind {
            case .trustedDevice:
                twoFactorPrompt = signCopy("已向你的受信任设备发送验证码，请输入 6 位数字。",
                                           "A code was sent to your trusted devices. Enter the 6 digits.")
            case .sms(let label):
                twoFactorPrompt = signCopy("已向 ", "A code was sent by SMS to ") + label
                    + signCopy(" 发送短信验证码，请输入 6 位数字。", ". Enter the 6 digits.")
            }
        }
    }

    func submitTwoFactor(_ code: String) {
        twoFactorPrompt = nil
        twoFactorContinuation?.resume(returning: code)
        twoFactorContinuation = nil
    }

    func cancelTwoFactor() {
        twoFactorPrompt = nil
        twoFactorContinuation?.resume(throwing: AppleIDError.twoFactorRejected)
        twoFactorContinuation = nil
    }

    /// Suspends login until the user picks a team. Only
    /// reached when several teams exist and neither an
    /// explicit choice nor the installed copy's team matches.
    private func requestTeamChoice(_ teams: [AppleTeam]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            teamContinuation = continuation
            teamChoices = teams
        }
    }

    func submitTeamChoice(_ teamID: String) {
        teamChoices = nil
        teamContinuation?.resume(returning: teamID)
        teamContinuation = nil
    }

    func cancelTeamChoice() {
        teamChoices = nil
        teamContinuation?.resume(throwing: AppleIDError.teamChoiceRequired)
        teamContinuation = nil
    }

    /// Renewal-centre "check environment": re-reads the
    /// installed package, material, pairing and reminder
    /// state and reports what was actually measured.
    func checkEnvironment() async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        if await readOverview() != nil {
            setCheckOutcome(.checkFailed, detail: message)
            return
        }
        if alerts {
            do { try await permission(prompt: false); try await syncReminder(); deliveryWarning = "" }
            catch {
                deliveryWarning = signingFailureMessage(
                    stage: signCopy("同步到期提醒", "syncing expiry reminders"),
                    error: error,
                    next: signCopy("允许紫序通知后重试", "allow notifications and retry"))
                record(deliveryWarning, failed: true)
                setCheckOutcome(.checkFailed, detail: deliveryWarning)
                return
            }
        }
        let variantText = overview.variant.map {
            $0 == .free ? signCopy("Free 包（无隧道扩展）", "Free package (no tunnel extension)")
                        : signCopy("Full 包（含隧道扩展）", "Full package (with tunnel extension)")
        } ?? signCopy("未识别安装包形状", "Package shape not recognised")
        let channel = signCopy("安装通道：", "Install channel: ") + overview.installChannelStatus
        // Each expiry judged on its own source; none stands
        // in for another.
        let installedText = overview.installed.map {
            signCopy("当前紫序包到期 ", "This package expires ")
                + $0.expiry.formatted(date: .abbreviated, time: .shortened)
                + "（" + signingRemainingText(expiry: $0.expiry) + "）"
        } ?? signCopy("当前紫序包到期未读取到", "This package's expiry could not be read")
        let certificateText: String
        if let expiry = overview.certificateExpiry {
            certificateText = signCopy("导入证书到期 ", "Imported certificate expires ")
                + expiry.formatted(date: .abbreviated, time: .omitted)
        } else if overview.certificateUnreadable {
            certificateText = signCopy("导入证书无法解析", "Imported certificate cannot be parsed")
        } else {
            certificateText = signCopy("尚未保存签名资料", "No signing material saved")
        }
        let profileText = overview.profileCount == 0
            ? signCopy("未保存描述文件", "No profiles saved")
            : signCopy("描述文件 \(overview.profileCount) 个", "\(overview.profileCount) profiles")
                + (overview.earliestProfileExpiry.map {
                    signCopy("，最早到期 ", ", earliest expires ")
                        + $0.formatted(date: .abbreviated, time: .shortened)
                  } ?? signCopy("，到期未读取到", ", expiry could not be read"))
        let blockers = autoRenewalBlockers
        let gaps = !blockers.isEmpty || overview.installPairingRecordPresent != true
        let summary = (gaps
            ? signCopy("检查完成，仍有待处理项：", "Check complete, action needed: ")
            : signCopy("资料检查完成，连接与安装仍需验证：", "Material checked; connection and installation still require verification: "))
            + variantText + " · " + channel + " · " + installedText
            + " · " + certificateText + " · " + profileText
            + (blockers.isEmpty ? "" : signCopy("。自动续签条件缺口：", ". Auto-renewal gaps: ")
               + blockers.joined(separator: signCopy("；", "; ")))
        record(summary)
        setCheckOutcome(gaps ? .actionNeeded : .checkSucceeded, detail: summary)
    }

    func loginAppleID(username: String, password: String, deviceUDID: String, server: String,
                      signingTarget: PendingImport? = nil) async -> Bool {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return false
        }
        busy = true
        defer { busy = false; cancelTwoFactor(); cancelTeamChoice() }
        message = signCopy("正在登录 Apple ID…", "Signing in to Apple ID…")
        do {
            let outcome = try await worker.configureAppleID(
                username: username, password: password, deviceUDID: deviceUDID, server: server,
                signingTarget: signingTarget,
                twoFactor: { [weak self] kind in
                    guard let self else { throw AppleIDError.twoFactorRejected }
                    return try await self.requestTwoFactor(kind)
                },
                chooseTeam: { [weak self] teams in
                    guard let self else { throw AppleIDError.teamChoiceRequired }
                    return try await self.requestTeamChoice(teams)
                },
                progress: { [weak self] stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.busy else { return }
                        switch stage {
                        case "anisette":
                            self.message = signCopy("正在连接 anisette 服务器…", "Contacting anisette server…")
                        case "anisette-modern":
                            self.message = signCopy("苹果拒绝了旧机器身份，正在换新身份重试一次…", "Apple rejected the old machine identity; retrying once with a newer one…")
                        case "grandslam":
                            self.message = signCopy("正在登录 Apple ID…", "Signing in to Apple ID…")
                        case "token":
                            self.message = signCopy("正在获取开发者令牌…", "Fetching developer token…")
                        case "developer":
                            self.message = signCopy("正在申请证书和描述文件…", "Requesting certificate and profiles…")
                        case "team":
                            self.message = signCopy("请选择要使用的团队…", "Choose a team…")
                        default:
                            // Keep arbitrary service text out of presentation and history.
                            break
                        }
                    }
                })
            let overviewError = await readOverview()
                ?? (overview.appleIDUsername == username && overview.appleIDTeam != nil
                    && overview.appleIDTeamIsFree == outcome.teamIsFree
                    ? nil : signingDescription(SigningLocalError.readback))
            let groupNote = (signingTarget != nil || outcome.appGroupGranted) ? ""
                : signCopy("注意：描述文件未授予共享 App Group，分享扩展的共享收件箱不可用，可改用文件选择器导入。",
                           " Note: profiles grant no shared App Group, so the share inbox is unavailable; use the file picker instead.")
            // Renewal wording follows the measured
            // capability of the saved material for this
            // package shape, not the team type alone.
            let teamText = outcome.teamIsFree
                ? signCopy("免费个人团队", "free personal team")
                : signCopy("付费团队", "paid team")
            let successText: String
            if signingTarget != nil {
                successText = signCopy("已用你的 Apple ID 为所选 IPA 保存签名资料。请核对组件、连接配对通道，再点「签名并安装」。",
                                       "Saved signing material for the selected IPA. Review its components and pairing, then tap Sign and install.")
            } else if overview.capabilities?.selfRenewal == true {
                successText = signCopy("Apple ID 登录成功（\(teamText)），证书和描述文件已保存。现在可以签名其他应用并续签当前安装包。",
                                       "Apple ID signed in (\(teamText)). Certificate and profiles saved. Other apps can be signed and this package can renew.")
            } else if outcome.teamIsFree && overview.variant == .full {
                successText = signCopy("Apple ID 登录成功（免费个人团队），证书和描述文件已保存。现在可以签名其他应用；当前是 Full 包，免费团队没有 packet-tunnel 权限，无法续签 Full 本身，请改用 Free 包或付费团队资料。",
                                       "Apple ID signed in (free personal team). Certificate and profiles saved. Other apps can be signed; this is the Full package and a free team has no packet-tunnel grant, so Full itself cannot renew with it. Use the Free package or paid-team material.")
            } else {
                successText = signCopy("Apple ID 登录成功（\(teamText)），证书和描述文件已保存。现在可以签名其他应用；当前保存的资料尚不能续签本机安装包，请在证书能力检测页查看缺少的授予项。",
                                       "Apple ID signed in (\(teamText)). Certificate and profiles saved. Other apps can be signed; the saved material cannot renew this package yet — see the capability check for the missing grants.")
            }
            let saveOutcome = signingSaveOutcome(
                success: successText + groupNote,
                overviewError: overviewError)
            record(saveOutcome.message, failed: !saveOutcome.ok)
            if saveOutcome.ok {
                disableAuto()
                if let schedulingFailure = await syncScheduling(), !messageFailed {
                    record(schedulingFailure, failed: true)
                }
            }
            return saveOutcome.ok
        } catch {
            record(signingDescription(error), failed: true)
            return false
        }
    }

    /// Refreshes the App ID quota view from a live Apple
    /// query through the saved account. Failure is recorded
    /// verbatim in `appIDQuotaError` and the previous reading
    /// is dropped, so the page can never present a stale or
    /// assumed count as current.
    func refreshAppIDQuota() async {
        guard !busy, !appIDQuotaLoading else {
            if busy { record(signingDescription(DVTInstallError.alreadyInProgress), failed: true) }
            return
        }
        appIDQuotaLoading = true
        defer { appIDQuotaLoading = false; cancelTwoFactor() }
        do {
            let outcome = try await worker.appIDQuota(twoFactor: { [weak self] kind in
                guard let self else { throw AppleIDError.twoFactorRejected }
                return try await self.requestTwoFactor(kind)
            })
            appIDQuota = outcome.records
            appIDQuotaTeamIsFree = outcome.teamIsFree
            appIDQuotaProfileExpiry = outcome.profileExpiryByID
            appIDQuotaError = ""
        } catch {
            appIDQuota = nil
            appIDQuotaTeamIsFree = nil
            appIDQuotaProfileExpiry = [:]
            appIDQuotaError = signingDescription(error)
        }
    }

    func forgetAppleID() async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.forgetAppleID()
            let overviewError = await readOverview()
                ?? (overview.appleIDUsername == nil && !overview.inactiveAccountSaved ? nil : signingDescription(SigningLocalError.readback))
            let outcome = signingSaveOutcome(
                success: signCopy("已删除本机保存的 Apple ID 登录资料。证书和描述文件仍保留。",
                                  "Saved Apple ID sign-in removed. Certificate and profiles kept."),
                overviewError: overviewError)
            record(outcome.message, failed: !outcome.ok)
            if let schedulingFailure = await syncScheduling(), !messageFailed {
                record(schedulingFailure, failed: true)
            }
        } catch { record(signingDescription(error), failed: true) }
    }

    /// Clears material, records, caches and pending import
    /// together with every piece of signing state that
    /// referred to them: automatic scheduling, reminders,
    /// retry/failure markers, background outcome and the
    /// last result. The reminder lead preference is kept.
    func forget() async {
        guard !busy else {
            record(signingDescription(DVTInstallError.alreadyInProgress), failed: true)
            return
        }
        do {
            try await worker.forget()
        } catch {
            record(signingDescription(error), failed: true)
            await readOverview()
            return
        }
        disableAuto()
        alerts = false
        defaults.set(false, forKey: Self.alertKey)
        await removeAllReminders()
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("aurora.signing.") && key != Self.leadKey {
            defaults.removeObject(forKey: key)
        }
        deliveryWarning = ""
        lastBackgroundAt = nil
        lastBackgroundSucceeded = nil
        lastBackgroundError = ""
        lastBackgroundOutcome = nil
        message = ""
        messageFailed = false
        checkOutcome = .notChecked
        checkAt = nil
        checkDetail = ""
        await readOverview()
    }
}
