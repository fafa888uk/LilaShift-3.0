// SPDX-License-Identifier: GPL-3.0-only
// 合作自装包窄例外：与官方 OTA 移交凭据（P1-4）并列的
// 第二条自家包守卫例外，只处理「待导入包主 ID == 已装
// 包主 ID、且非官方 ID」这一类（合作渠道按证书专属 ID
// 全量签出的紫序包，用户经分享/文件导入同渠道新包时
// 被自家包守卫按 ID 等式误判为官方自家包，又永远拿不
// 到官方凭据——见 partner-share-import-fallback-design）。
//
// 哲学与 P1-4 一致：认结构化证据，不认包名本身。本例
// 外的证据锚是包内经 Apple CMS 验签的内嵌描述文件
// （SigningProfile 解析必经 LSVerifiedProfile 验签）
// ＋同 ID＋同团队＋设备在册四重绑定；放行只意味着准
// 入待导入区，之后仍走既有手动签名管线、用用户已存
// 材料重签。导入包自带的 profile/证书只作证据，绝不
// 被采收为签名材料。
import Foundation
import SigningEngine

/// 合作自装包被拒的原因：每种都对应一句能直接显示给
/// 用户的具体原因（签名中心就地显示这句文案）。
enum PartnerSelfImportError: Error, Equatable {
    /// 包主 ID 与已装包主 ID 不一致（分流本不应进入本
    /// 例外，验核第一项再断言一次，失败关闭）。
    case identityMismatch
    /// 组件集不是合作形态（主＋分享，或主＋分享＋隧道）：
    /// 缺件、多出未知组件（含小组件扩展）或扩展标识不
    /// 带主 ID 前缀，一律失败关闭。
    case anatomyMismatch
    /// 主 App 内嵌描述文件缺失或未通过 CMS 验签解析。
    case profileUntrusted
    /// 内嵌描述文件绑定的标识与包主 ID 不全等（通配
    /// 不认）。
    case profileIdentifierMismatch
    /// 读不到已装包主 App 的内嵌描述文件，无从核对
    /// 团队血统与条款收据。
    case installedProfileUnavailable
    /// 包内描述文件的团队与已装包团队不一致（异源
    /// 包），指路官网直装重装，不在本通道放行。
    case teamMismatch
    /// 尚未识别本机 UDID，无法核对包是否为本机签发。
    case deviceUnknown
    /// 描述文件未包含本机设备（也不是全设备描述文件）。
    case deviceNotRegistered
    /// 包内描述文件已过期。
    case profileExpired
    /// 包版本/构建低于已装包，拒绝降级喂包。
    case downgrade
    /// 尚无已保存的签名材料（证书＋描述文件）。
    case missingMaterial

    var userMessage: String {
        switch self {
        case .identityMismatch:
            return LilaCopy.localized(
                "这份安装包与当前安装的紫序不是同一个应用标识，已拒绝导入。",
                "This package's app identifier differs from the installed LilaShift, so the import was rejected.")
        case .anatomyMismatch:
            return LilaCopy.localized(
                "这份安装包的组件组合不是受支持的形态（主程序＋分享扩展，或再加隧道扩展），已拒绝导入。",
                "This package's component set is not a supported shape (main app plus share extension, optionally with the tunnel extension), so the import was rejected.")
        case .profileUntrusted:
            return LilaCopy.localized(
                "这份安装包内嵌的描述文件缺失或未通过签名验证，已拒绝导入。",
                "The package's embedded provisioning profile is missing or failed signature verification, so the import was rejected.")
        case .profileIdentifierMismatch:
            return LilaCopy.localized(
                "这份安装包内嵌描述文件绑定的标识与包本身不一致，已拒绝导入。",
                "The package's embedded profile is bound to a different identifier than the package itself, so the import was rejected.")
        case .installedProfileUnavailable:
            return LilaCopy.localized(
                "读不到当前安装包内嵌的描述文件，无法核对签名团队，已拒绝导入。",
                "The installed package's embedded profile could not be read, so the signing team cannot be checked and the import was rejected.")
        case .teamMismatch:
            return LilaCopy.localized(
                "这份安装包的签名团队与当前安装的紫序不一致，不能在这里更新，请用官网直装重新安装。",
                "This package's signing team differs from the installed LilaShift. Reinstall from the official website direct install instead.")
        case .deviceUnknown:
            return LilaCopy.localized(
                "尚未识别本机 UDID，无法核对这份安装包是否为本机签发，已拒绝导入。请先完成配对识别或填写 UDID 后重试。",
                "This device's UDID is not known yet, so the package cannot be checked against this device and the import was rejected. Pair or enter the UDID first, then retry.")
        case .deviceNotRegistered:
            return LilaCopy.localized(
                "这份安装包的描述文件没有包含本机设备，不是为这台设备签发的包，已拒绝导入。",
                "The package's profile does not include this device, so it was not issued for this device and the import was rejected.")
        case .profileExpired:
            return LilaCopy.localized(
                "这份安装包内嵌的描述文件已过期，已拒绝导入。",
                "The package's embedded profile has expired, so the import was rejected.")
        case .downgrade:
            return LilaCopy.localized(
                "这份安装包的版本低于当前安装的紫序，不能降级导入。如需重装请用官网直装。",
                "This package is older than the installed LilaShift and cannot be imported as a downgrade. Use the official website direct install to reinstall.")
        case .missingMaterial:
            return LilaCopy.localized(
                "还没有保存签名材料（证书和描述文件），请先在签名页导入证书后再试。",
                "No signing material (certificate and profiles) is saved yet. Import a certificate on the signing page first.")
        }
    }
}

/// 从一份已验签的 SigningProfile 抽出的纯值事实，供
/// 验核与条款判定单测使用（仿 OTAHandoffProfileTerms
/// 的纯值风格，不触碰真实描述文件字节）。
struct PartnerProfileFacts: Equatable, Sendable {
    var identifier: String
    var team: String
    var expiration: Date
    var devices: [String]
    var provisionsAllDevices: Bool

    init(identifier: String, team: String, expiration: Date,
         devices: [String], provisionsAllDevices: Bool) {
        self.identifier = identifier
        self.team = team
        self.expiration = expiration
        self.devices = devices
        self.provisionsAllDevices = provisionsAllDevices
    }

    init(_ profile: SigningProfile) {
        self.init(identifier: profile.identifier, team: profile.team,
                  expiration: profile.expiration, devices: profile.devices,
                  provisionsAllDevices: profile.provisionsAllDevices)
    }

    /// 与 SigningProfile.scope 同值的设备覆盖口径。
    var scope: SigningPolicy.ProfileScope {
        SigningPolicy.ProfileScope(team: team, devices: devices,
                                   provisionsAllDevices: provisionsAllDevices)
    }
}

/// 已装收据-lite：只读已装主 App 的那一份内嵌描述文件
/// 构造的最小收据视图（团队＋到期），供同团队血统核对
/// 与 OTAHandoffTerms 条款判定使用。不调用
/// BundleSigner.receipt——它要求每个组件各有一份匹配
/// 的描述文件，对单 profile 全量签的合作包必然失败
/// （C1 根因）；本视图与 C1 的主 profile 回退同口径，
/// C1 落地时两者再合并实现。
struct PartnerInstalledReceipt: Equatable, Sendable {
    var team: String
    var expiry: Date

    init(team: String, expiry: Date) {
        self.team = team
        self.expiry = expiry
    }

    init(_ facts: PartnerProfileFacts) {
        self.init(team: facts.team, expiry: facts.expiration)
    }
}

enum PartnerSelfImport {
    /// 分流谓词：仅当待导入包主 ID 与已装包主 ID 相同、
    /// 且该 ID 不是官方 ID（aurora 本体及其组件集）时，
    /// 才进本例外。官方形态永远维持 useRenewal、永远
    /// 进不了本例外；合作包永远拿不到 OTA 凭据、进不
    /// 了 P1-4——两条例外由构造互斥。
    static func applies(packageID: String, installedID: String?) -> Bool {
        guard let installedID, packageID == installedID else { return false }
        return packageID != SigningPolicy.aurora
            && !SigningPolicy.requiredIDs.contains(packageID)
    }

    /// 合作形态解剖：组件集恰为 {主, 主.ShareExtension}
    /// （Free）或 {主, 主.ShareExtension, 主.PacketTunnel}
    /// （Full）。集合全等同时保证每个扩展标识都带主 ID
    /// 前缀；出现小组件扩展或任何未知额外组件即不符
    /// （现行合作流水线不出小组件形态，失败关闭）。
    static func anatomyMatches(componentIDs: Set<String>, mainID: String) -> Bool {
        componentIDs == [mainID, mainID + ".ShareExtension"]
            || componentIDs == [mainID, mainID + ".ShareExtension",
                                mainID + ".PacketTunnel"]
    }

    /// 验核第 1–6 项（设计 §3.2）：同装身份、部件解剖、
    /// 内嵌 profile 验真与标识全等、同团队血统、设备
    /// 在册、未过期＋防降级。profile / installed 以纯值
    /// 传入：profile 为 nil 表示内嵌描述文件缺失或未
    /// 通过 CMS 验签解析（SigningProfile 初始化失败），
    /// installed 为 nil 表示已装主描述文件读不到。第 7
    /// 项条款判定复用 OTAHandoffTerms，由调用方在材料
    /// 加载后接着执行（同 verifyOTAUpdateHandoff 的
    /// 结构）。
    static func rejection(packageID: String, installedID: String,
                          componentIDs: Set<String>,
                          profile: PartnerProfileFacts?,
                          installed: PartnerInstalledReceipt?,
                          deviceUDID: String?,
                          packageVersion: String, packageBuild: String,
                          installedVersion: String, installedBuild: String,
                          now: Date) -> PartnerSelfImportError? {
        // 1. 同装身份（分流已保证，再断言一次）。
        guard packageID == installedID else { return .identityMismatch }
        // 2. 部件解剖恰为合作形态，未知组合失败关闭。
        guard anatomyMatches(componentIDs: componentIDs, mainID: packageID) else {
            return .anatomyMismatch
        }
        // 3. 内嵌 profile 必须已通过 CMS 验签解析（调用
        //    方以 facts 非空表达），且标识与包主 ID 全等
        //    ——SigningProfile.identifier 由 application-
        //    identifier 去掉团队前缀得到，全等即保证
        //    application-identifier == 团队 + "." + 主 ID，
        //    通配标识（"*"、"xxx.*"）天然不可能全等。
        guard let profile else { return .profileUntrusted }
        guard profile.identifier == packageID else {
            return .profileIdentifierMismatch
        }
        // 4. 同团队血统：与已装包主描述文件的团队核对。
        guard let installed else { return .installedProfileUnavailable }
        guard profile.team == installed.team else { return .teamMismatch }
        // 5. 设备在册：全设备描述文件直接通过；否则本机
        //    UDID 必须已知且在名单内（UDID 比较走
        //    SigningPolicy 的归一化口径，连字符/大小写
        //    不敏感）。
        if !profile.provisionsAllDevices {
            guard let deviceUDID, !deviceUDID.isEmpty else { return .deviceUnknown }
            guard SigningPolicy.coversDevice(profile.scope, deviceUDID: deviceUDID) else {
                return .deviceNotRegistered
            }
        }
        // 6. 未过期＋防降级（同构建允许，作修复重装）。
        guard profile.expiration > now else { return .profileExpired }
        guard !isDowngrade(packageVersion: packageVersion, packageBuild: packageBuild,
                           installedVersion: installedVersion,
                           installedBuild: installedBuild) else { return .downgrade }
        return nil
    }

    /// 降级判定：构建号先比（双方都是整数时按整数比，
    /// 同构建再比版本），构建号不可解析时退回版本序
    /// 比较。包不低于已装即不算降级。
    static func isDowngrade(packageVersion: String, packageBuild: String,
                            installedVersion: String,
                            installedBuild: String) -> Bool {
        if let package = Int(packageBuild), let installed = Int(installedBuild) {
            if package != installed { return package < installed }
            return VersionCompare.compare(packageVersion, installedVersion) < 0
        }
        return VersionCompare.compare(packageBuild, installedBuild) < 0
    }
}
