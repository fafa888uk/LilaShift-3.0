// SPDX-License-Identifier: GPL-3.0-only
// OTA 官方更新包 → 签名中心的验签移交凭据。
//
// 背景：签名中心对自家包（aurora 组件标识）默认以
// useRenewal 拒绝手动导入，避免绕过续签通道的团队/延寿
// 校验。但经 OTA 更新页下载的官方更新包是验签过的可信
// 来源，逐次让用户改走续签又装不上新版本（续签签的是已
// 安装包本体，不是新包）。窄例外只认凭据，不认包名：
// 凭据只由 OTAUpdateCenter 在 packageForInstaller 全链
// 通过后签发（清单 Ed25519 验签＋撤销列表刷新＋包大小/
// SHA/身份/组件集校验），绑定包 SHA-256、清单 sequence
// 与包型，一次性、5 分钟过期；签名侧在守卫处消费凭据并
// 逐项核对，再按续签同口径补团队/延寿/组件覆盖校验。
// 普通手动导入、应用源、侧载追踪三条入口没有凭据，
// 自家包照旧被守卫拒绝，行为完全不变。
import Foundation
import SigningEngine

/// 一次性移交凭据（值类型，注册表内另存权威记录，
/// 出示的凭据必须与记录逐字段一致才算数）。
struct OTAUpdateHandoffCredential: Equatable, Sendable {
    let token: UUID
    /// 目标包文件的 SHA-256（清单声明值，签发前已与包
    /// 字节逐字节核对过）。
    let sha256: String
    /// 签发凭据的那份清单的 sequence。
    let sequence: Int64
    /// 清单包型；消费时与包内实际组件集判定结果核对。
    let variant: OTAPackageVariant
    let expiresAt: Date

    init(token: UUID = UUID(), sha256: String, sequence: Int64,
         variant: OTAPackageVariant, expiresAt: Date) {
        self.token = token
        self.sha256 = sha256
        self.sequence = sequence
        self.variant = variant
        self.expiresAt = expiresAt
    }
}

/// 移交被拒的原因：每种都对应一句能直接显示给用户的
/// 具体原因（更新页就地显示签名中心的这句文案）。
enum OTAUpdateHandoffError: Error, Equatable {
    /// 令牌从未签发（或已被清理）。
    case unknown
    /// 超过 5 分钟有效期。
    case expired
    /// 一次性凭据已被消费过。
    case alreadyUsed
    /// 出示凭据与记录对不上，或待导入包的 SHA 与凭据不符。
    case packageMismatch
    /// 包内组件集不是已知的 Free/Full 组合，无法判定包型。
    case variantUnverifiable
    /// 包内组件集恰为旧形态（双包拆分前、无小组件扩展的
    /// Free/Full 组合）：包与清单并无矛盾，只是形态走不了
    /// 更新通道，单独给原因并指路官网直装。
    case legacyShape
    /// 包内实际组件集与凭据包型不一致。
    case variantMismatch
    /// 尚无已保存的签名材料（证书＋描述文件）。
    case missingMaterial
    /// 读不到当前已安装包的签名收据，无从核对团队与到期。
    case receiptUnavailable
    /// R2：已存材料的团队与已安装收据团队不一致。
    case teamMismatch
    /// R3：描述文件/证书的有效期不能延到收据到期之后。
    case validityNotExtended
    /// 能延寿的描述文件未覆盖包内全部组件。
    case componentsUncovered

    var userMessage: String {
        switch self {
        case .unknown, .expired:
            return LilaCopy.localized(
                "更新包移交凭据已失效，请回到软件更新页重新校验下载后再试。",
                "The update handoff credential has expired. Re-verify the download on the Software Update page and try again.")
        case .alreadyUsed:
            return LilaCopy.localized(
                "这份更新包已经移交过一次，不能重复使用，请回到软件更新页重新校验下载。",
                "This update package was already handed off once. Re-verify the download on the Software Update page.")
        case .packageMismatch:
            return LilaCopy.localized(
                "待导入的包与校验通过的更新包不是同一个文件，已拒绝导入。",
                "The package being imported is not the verified update package, so the import was rejected.")
        case .variantUnverifiable:
            return LilaCopy.localized(
                "无法确认更新包内的组件组合，已拒绝导入。",
                "The update package's component set could not be identified, so the import was rejected.")
        case .legacyShape:
            return LilaCopy.localized(
                "这个更新包是旧版本形态，无法通过更新页安装，此版本请用官网直装。",
                "This update package is a legacy-format package and cannot be installed from the update page. Please use the official website direct install for this version.")
        case .variantMismatch:
            return LilaCopy.localized(
                "更新包内的组件与清单声明的包类型（Free / Full）不一致，已拒绝导入。",
                "The update package's components do not match the package type declared in the manifest, so the import was rejected.")
        case .missingMaterial:
            return LilaCopy.localized(
                "还没有保存签名材料（证书和描述文件），请先在签名页导入证书后再更新。",
                "No signing material (certificate and profiles) is saved yet. Import a certificate on the signing page first.")
        case .receiptUnavailable:
            return LilaCopy.localized(
                "读不到当前安装包的签名信息，无法核对团队与有效期，已拒绝导入。",
                "The installed package's signing receipt could not be read, so team and validity cannot be checked and the import was rejected.")
        case .teamMismatch:
            return LilaCopy.localized(
                "已保存证书的团队与当前安装包的签名团队不一致，不能用这份材料更新，请换回原团队的证书。",
                "The saved certificate's team differs from the installed package's signing team. Use the original team's certificate to update.")
        case .validityNotExtended:
            return LilaCopy.localized(
                "已保存的描述文件或证书不能把有效期延到当前到期之后，不能用于更新，请先续签或更换材料。",
                "The saved profiles or certificate do not extend validity beyond the current expiry, so they cannot be used for this update.")
        case .componentsUncovered:
            return LilaCopy.localized(
                "已保存的描述文件没有覆盖更新包内的全部组件（主程序与扩展），请补齐描述文件后再更新。",
                "The saved profiles do not cover every component in the update package (main app and extensions). Add the missing profiles first.")
        }
    }
}

/// 旧形态组件集识别：双包拆分前的 Free/Full 组合（主程序
/// ＋分享扩展、无小组件扩展，Full 再加隧道扩展）。只用于
/// 在拒绝时给出准确原因（交接验包与下载器验包共用同一
/// 识别），绝不用于放行——包型判定口径只有
/// OTAPackageVariant.installed 一处，旧形态在它那里继续
/// 失败关闭；标识常量复用 OTAConfig，与 installed 的拼法
/// 保持一致。
enum OTALegacyPackageShape {
    static func isLegacy(componentIDs: Set<String>) -> Bool {
        let main = OTAConfig.releaseBundleIdentifier
        return componentIDs == [main, main + ".ShareExtension"]
            || componentIDs == [main, main + ".ShareExtension", main + ".PacketTunnel"]
    }
}

/// 凭据注册表：只存内存，不落盘、不进日志；签发时顺手
/// 清理已消费与已过期的旧记录，避免无界增长。
final class OTAUpdateHandoffRegistry: @unchecked Sendable {
    static let shared = OTAUpdateHandoffRegistry()

    /// 凭据有效期：分钟级，只够走完「校验 → 点去签名
    /// 安装 → 导入」这一小段流程。
    static let validityInterval: TimeInterval = 5 * 60

    private struct Record {
        var credential: OTAUpdateHandoffCredential
        var consumed = false
    }

    private var records: [UUID: Record] = [:]
    private let lock = NSLock()

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// 签发一份新凭据。只有 OTA 侧全链校验通过后才许
    /// 调用（见 OTAUpdateCenter.packageForInstallerWithHandoff）。
    @discardableResult
    func issue(sha256: String, sequence: Int64,
               variant: OTAPackageVariant, now: Date = Date()) -> OTAUpdateHandoffCredential {
        let credential = OTAUpdateHandoffCredential(
            sha256: sha256, sequence: sequence, variant: variant,
            expiresAt: now.addingTimeInterval(Self.validityInterval))
        locked {
            records = records.filter {
                !$0.value.consumed && $0.value.credential.expiresAt > now
            }
            records[credential.token] = Record(credential: credential)
        }
        return credential
    }

    /// 消费凭据：与记录逐字段一致、待导入文件 SHA 与
    /// 凭据一致、未过期、未用过，全部满足才接受并当场
    /// 作废；任一不满足返回具体拒绝原因且不消费。
    func consume(_ credential: OTAUpdateHandoffCredential,
                 fileSHA256: String, now: Date = Date()) -> OTAUpdateHandoffError? {
        locked {
            guard var record = records[credential.token] else { return .unknown }
            if record.consumed { return .alreadyUsed }
            if now >= record.credential.expiresAt { return .expired }
            guard credential == record.credential,
                  fileSHA256 == record.credential.sha256 else { return .packageMismatch }
            record.consumed = true
            records[credential.token] = record
            return nil
        }
    }
}

/// 已存签名材料对某个组件的覆盖事实（从 SigningProfile
/// 抽出的纯值，供条款判定与测试使用）。
struct OTAHandoffProfileTerms: Equatable, Sendable {
    var identifier: String
    var team: String
    var expiration: Date
    var containsIdentityCertificate: Bool
}

/// 续签同口径的团队/延寿/覆盖判定（对应续签通道
/// SigningWorker renewSelf 分支的 usable + covered 逻辑）：
/// 先有与收据同团队且绑定当前证书的描述文件（R2），
/// 其中至少一份能把有效期延到收据到期之后（R3，取
/// 描述文件到期与证书到期两者更早者比），且这批能延寿
/// 的描述文件按标识模式覆盖全部所需组件。
enum OTAHandoffTerms {
    static func rejection(profiles: [OTAHandoffProfileTerms],
                          identityValidUntil: Date,
                          receiptTeam: String,
                          receiptExpiry: Date,
                          requiredComponents: Set<String>) -> OTAUpdateHandoffError? {
        let teamBound = profiles.filter {
            $0.team == receiptTeam && $0.containsIdentityCertificate
        }
        guard !teamBound.isEmpty else { return .teamMismatch }
        let extending = teamBound.filter {
            min($0.expiration, identityValidUntil) > receiptExpiry
        }
        guard !extending.isEmpty else { return .validityNotExtended }
        let covered = requiredComponents.allSatisfy { id in
            extending.contains { SigningPolicy.matches(pattern: $0.identifier, id: id) }
        }
        guard covered else { return .componentsUncovered }
        return nil
    }
}

/// packageForInstaller 全链通过后交到界面层的一份
/// 「已验包＋凭据」：界面层只能整体转交签名中心，
/// 不能只拿地址绕过凭据走普通导入更新自家包。
struct OTAInstallerHandoff {
    let url: URL
    let credential: OTAUpdateHandoffCredential
}
