// SPDX-License-Identifier: GPL-3.0-only
// OTA 核心数据模型：发布清单、根清单、历史、撤销列表、错误与全局配置。
// 本文件只定义数据结构与纯校验逻辑，不涉及网络与界面。

import Foundation

/// Shared ISO-8601 parsing for manifest, announcement and
/// record dates. Three OTA surfaces used to allocate a fresh
/// `ISO8601DateFormatter` for every row (PERF-AUDIT P3-1); the
/// formatter is created once here. `ISO8601DateFormatter` is
/// not safe for concurrent use, so parsing is serialized.
enum OTADateFormatting {
    private static let formatter = ISO8601DateFormatter()
    private static let lock = NSLock()

    static func date(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return formatter.date(from: string)
    }
}

/// A re-signed app can keep the original task identifiers or rewrite
/// their bundle prefix. Always agree with the installed Info.plist; do
/// not register a second handler or guess from a matching suffix alone.
enum LilaBackgroundTaskID {
    static func resolve(_ original: String,
                        bundleID: String? = Bundle.main.bundleIdentifier,
                        permitted: [String] = Bundle.main.object(forInfoDictionaryKey:
                            "BGTaskSchedulerPermittedIdentifiers") as? [String] ?? []) -> String {
        guard !permitted.contains(original), let bundleID, !bundleID.isEmpty else { return original }
        for prefix in ["com.fafa.lilashift.aurora", "com.fafa.lilashift"]
            where original.hasPrefix(prefix + ".") {
            let candidate = bundleID + String(original.dropFirst(prefix.count))
            if permitted.contains(candidate) { return candidate }
        }
        return original
    }
}

// MARK: - 发布通道

/// 发布通道：稳定版、测试版与夜间构建。
enum OTAChannel: String, Codable, CaseIterable, Sendable {
    case stable
    case beta
    case nightly

    /// The channel label in the app language.
    var displayName: String {
        switch self {
        case .stable: return AL("Stable")
        case .beta: return AL("Beta")
        case .nightly: return AL("Nightly")
        }
    }
}

// MARK: - 包型（Free / Full / 旧 Aurora）

/// 安装包类型。Free 不含隧道扩展，Full 含隧道扩展；Aurora 是
/// 双包拆分前的历史单包名，其正式包（5.6.0 及更早）为含隧道
/// 的 Full 形态。当前安装包的真实类型由其组件清单决定（见
/// `installed(componentIDs:)`），不由文件名或团队类型推断：
/// 历史上 Aurora 命名的测试包也出现过无隧道的 Free 形态。
enum OTAPackageVariant: String, Codable, CaseIterable, Sendable {
    case free
    case full
    case aurora

    /// 是否为双包拆分前的历史单包。
    var isLegacy: Bool { self == .aurora }

    /// 界面展示名（Free / Full 为产品名，不翻译）。
    var displayName: String {
        switch self {
        case .free: return "Free"
        case .full: return "Full"
        case .aurora: return "Aurora"
        }
    }

    /// 由已安装包的组件标识集合判定包型：主程序+分享扩展+
    /// 小组件扩展（控制中心控件）为 Free，再加隧道扩展为
    /// Full；其他组合（缺分享扩展、隧道无分享、未知组件）
    /// 返回 nil，调用方必须失败关闭、不得猜测。组件标识
    /// 口径与签名侧 SigningPolicy 一致。
    static func installed(componentIDs: Set<String>) -> OTAPackageVariant? {
        let aurora = OTAConfig.releaseBundleIdentifier
        switch componentIDs {
        case [aurora, aurora + ".ShareExtension", aurora + ".Widgets"]:
            return .free
        case [aurora, aurora + ".ShareExtension", aurora + ".Widgets", aurora + ".PacketTunnel"]:
            return .full
        default:
            return nil
        }
    }

    /// 包文件名中声明的包型、版本与构建号。文件名形如
    /// `LilaShift_Free_5.7.0_57000010_unsigned.ipa`；不匹配
    /// 该形态（例如改名后的 CDN 地址）返回 nil，不作推断。
    static func namedInPackageFilename(_ urlString: String)
        -> (variant: OTAPackageVariant, version: String, build: Int)? {
        let name = urlString.split(separator: "/").last.map(String.init) ?? urlString
        let parts = name.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == "LilaShift",
              let variant = OTAPackageVariant(rawValue: parts[1].lowercased()),
              OTASemanticVersion(parts[2]) != nil,
              let build = Int(parts[3]), build > 0,
              parts[4] == "unsigned.ipa" || parts[4] == "resign.ipa" else {
            return nil
        }
        return (variant, parts[2], build)
    }

    /// 显式 variant 字段与文件名声明是否自洽：文件名为 Aurora
    /// 时显式字段可为 free/full（历史命名承载双包）；文件名为
    /// Free/Full 时显式字段必须与之相同，显式 aurora 与
    /// Free/Full 文件名并存属于自相矛盾，一律拒绝。
    static func isConsistent(explicit: OTAPackageVariant?,
                             named: OTAPackageVariant?) -> Bool {
        guard let explicit, let named else { return true }
        return named == .aurora || explicit == named
    }

    /// 条目的有效包型：显式字段优先，其次文件名声明，皆无则
    /// 按历史 Aurora 单包处理。
    static func effective(explicit: OTAPackageVariant?,
                          downloadURL: String) -> OTAPackageVariant {
        explicit ?? namedInPackageFilename(downloadURL)?.variant ?? .aurora
    }

    /// 该包型清单能否提供给当前安装包：同型可以；历史 Aurora
    /// 单包只迁移到 Full（其正式包为含隧道形态），绝不提供给
    /// Free，避免 Free 用户被装上需要 packet-tunnel 权限的包。
    func accepts(installed: OTAPackageVariant) -> Bool {
        self == installed || (self == .aurora && installed == .full)
    }
}

// MARK: - 本地化文本

/// 双语文本容器，按界面语言偏好返回对应内容。
struct OTALocalizedText: Codable, Equatable, Sendable {
    var zh: String
    var en: String

    /// 返回首选语言文本：`english` 为真时优先英文，否则优先简体中文；
    /// 首选文本为空时回退到另一种语言。
    func preferred(english: Bool) -> String {
        if english {
            return en.isEmpty ? zh : en
        }
        return zh.isEmpty ? en : zh
    }
}

/// 双语更新日志条目列表。
struct OTAChangelog: Codable, Equatable, Sendable {
    var zh: [String]
    var en: [String]
}

// MARK: - 发布清单

/// 单个版本的完整发布清单，是签名与校验的核心对象。
struct OTAReleaseManifest: Codable, Equatable, Sendable, Identifiable {
    var id: Int { buildNumber }
    var schemaVersion: Int
    var sequence: Int64
    var version: String
    var buildNumber: Int
    var channel: OTAChannel
    var releaseDate: String
    var minimumIOS: String
    var minimumSupportedVersion: String
    var downloadURL: String
    var fileSize: Int64
    var sha256: String
    var signature: String
    var keyID: String
    var changelog: OTAChangelog
    var rolloutPercentage: Int
    var revoked: Bool
    var resourceManifestURL: String
    var bundleIdentifier: String? = nil
    /// 包型（free/full/aurora）；旧清单缺省为 nil，按文件名
    /// 声明或历史 Aurora 单包判定，见 `effectiveVariant`。
    var variant: OTAPackageVariant? = nil

    /// 清单的有效包型（显式字段 > 文件名声明 > Aurora）。
    var effectiveVariant: OTAPackageVariant {
        OTAPackageVariant.effective(explicit: variant, downloadURL: downloadURL)
    }

    /// 把清单解析为可提供给当前安装包的形态：同型原样返回；
    /// 历史 Aurora 清单提供给 Full 时在内存中标注为 full，
    /// 使后续下载、续传与包校验都绑定 Full；包型不符返回
    /// nil（错误变体拦截）。variant 不参与签名规范化（见
    /// `canonicalData`），故内存标注不影响验签。
    func resolvedForInstalled(_ installed: OTAPackageVariant) -> OTAReleaseManifest? {
        guard effectiveVariant.accepts(installed: installed) else { return nil }
        var copy = self
        copy.variant = installed
        return copy
    }

    /// 当前清单版本号的语义版本解析结果，解析失败时为 nil。
    var semanticVersion: OTASemanticVersion? {
        OTASemanticVersion(version)
    }

    /// 校验清单全部字段；任一规则不满足即抛出
    /// `OTAError.invalidManifest` 并附简体中文原因。
    func validate() throws {
        func fail(_ reason: String) throws {
            throw OTAError.invalidManifest(reason)
        }
        if schemaVersion != 1 && schemaVersion != 2 {
            try fail(LilaCopy.localized("清单架构版本不受支持：", "Unsupported manifest schema version: ") + "\(schemaVersion)")
        }
        if schemaVersion == 2 && bundleIdentifier != OTAConfig.releaseBundleIdentifier {
            try fail(LilaCopy.localized("清单中的应用身份与紫序 Aurora 不一致", "The manifest app identity does not match LilaShift Aurora"))
        }
        if schemaVersion == 1 && bundleIdentifier != nil {
            try fail(LilaCopy.localized("带应用身份的清单必须使用架构版本 2", "A manifest with an app identity must use schema version 2"))
        }
        if schemaVersion == 1 && variant != nil {
            try fail(LilaCopy.localized("带包型的清单必须使用架构版本 2", "A manifest with a package variant must use schema version 2"))
        }
        // 文件名若声明了包型/版本/构建号，必须与清单自洽：
        // 下载地址在签名范围内，借此把 variant 字段绑定到
        // 已签名的地址上，单独篡改 variant 无法过关。
        if let named = OTAPackageVariant.namedInPackageFilename(downloadURL) {
            if named.version != version || named.build != buildNumber {
                try fail(LilaCopy.localized("下载文件名与清单版本或构建号不一致", "The download filename does not match the manifest version or build"))
            }
            if !OTAPackageVariant.isConsistent(explicit: variant, named: named.variant) {
                try fail(LilaCopy.localized("清单包型与下载文件名不一致", "The manifest variant does not match the download filename"))
            }
        }
        if sequence < 0 {
            try fail(LilaCopy.localized("清单序号不能为负数", "Manifest sequence must not be negative"))
        }
        if OTASemanticVersion(version) == nil {
            try fail(LilaCopy.localized("版本号无法解析：", "Could not parse version: ") + version)
        }
        if OTASemanticVersion(minimumIOS) == nil {
            try fail(LilaCopy.localized("最低系统版本无法解析：", "Could not parse minimum OS version: ") + minimumIOS)
        }
        if OTASemanticVersion(minimumSupportedVersion) == nil {
            try fail(LilaCopy.localized("最低受支持版本无法解析：", "Could not parse minimum supported version: ") + minimumSupportedVersion)
        }
        if buildNumber <= 0 {
            try fail(LilaCopy.localized("构建号必须大于 0", "Build number must be greater than 0"))
        }
        if ISO8601DateFormatter().date(from: releaseDate) == nil {
            try fail(LilaCopy.localized("发布日期格式无效：", "Invalid release date format: ") + releaseDate)
        }
        guard let download = URL(string: downloadURL),
              download.scheme == "https",
              let downloadHost = download.host,
              OTAConfig.allowedDownloadHosts.contains(downloadHost) else {
            try fail(LilaCopy.localized("下载地址不在允许范围内：", "Download URL is outside the allowed range: ") + downloadURL)
            return
        }
        if fileSize < 1 || fileSize > OTAConfig.maxIPADownloadBytes {
            try fail(LilaCopy.localized("安装包大小超出允许范围：", "Package size is outside the allowed range: ") + "\(fileSize)")
        }
        if !OTAValidator.isHexSHA256(sha256) {
            try fail(LilaCopy.localized("SHA-256 校验值格式无效", "Invalid SHA-256 checksum format"))
        }
        if rolloutPercentage < 0 || rolloutPercentage > 100 {
            try fail(LilaCopy.localized("灰度发布百分比超出范围：", "Rollout percentage is out of range: ") + "\(rolloutPercentage)")
        }
        guard let resource = URL(string: resourceManifestURL),
              resource.scheme == "https",
              let resourceHost = resource.host,
              OTAConfig.allowedManifestHosts.contains(resourceHost) else {
            try fail(LilaCopy.localized("资源清单地址不在允许范围内：", "Resource manifest URL is outside the allowed range: ") + resourceManifestURL)
            return
        }
        if keyID.isEmpty {
            try fail(LilaCopy.localized("签名密钥标识不能为空", "Signing key ID must not be empty"))
        }
    }

    /// 生成用于签名验证的规范化数据：复制一份清单并清空签名字段，
    /// 再用键排序的 JSON 编码器编码，保证签名方与验证方字节一致。
    static func canonicalData(for manifest: OTAReleaseManifest) -> Data {
        var copy = manifest
        copy.signature = ""
        // variant 不参与签名规范化：它由已签名的 downloadURL
        // 文件名绑定（validate 自洽校验）并由下载后包内组件
        // 校验最终确认；剔除后旧 Aurora 客户端与现有发布
        // 签名流程的规范化字节保持一致，迁移期同一份清单
        // 可被新旧客户端共同验签。
        copy.variant = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // 编码失败在实践中不应发生，兜底返回空数据使验签自然失败。
        return (try? encoder.encode(copy)) ?? Data()
    }
}

// MARK: - 根清单

/// 根清单中单个通道的引用条目。
struct OTAChannelRef: Codable, Equatable {
    var channel: OTAChannel
    var version: String
    var buildNumber: Int
    var url: String
}

/// 根清单签名块：由当前可信密钥签名的根清单在此公告签名密钥，
/// 客户端据此实现密钥轮换——新密钥经旧密钥签名的根清单公告后即可
/// 用于后续通道清单验签，无需等待新版本客户端发布。
struct OTARootSigning: Codable, Equatable {
    var algorithm: String
    var keyID: String
    var publicKey: String
}

/// OTA 站点根清单，汇总各通道与附属文档地址。
struct OTARootManifest: Codable, Equatable {
    var schemaVersion: Int
    var sequence: Int64
    var generatedAt: String
    var channels: [OTAChannelRef]
    var resourceIndexURL: String
    var announcementsURL: String
    var featureFlagsURL: String
    var revokedVersionsURL: String
    /// 签名密钥公告（可选；缺省时仅使用客户端内置密钥）。
    var signing: OTARootSigning?

    /// 轻量校验：架构版本必须为 1，且全部 URL 均为 https
    /// 且主机在允许的清单主机集合内。
    func validate() throws {
        if schemaVersion != 1 {
            throw OTAError.invalidManifest(LilaCopy.localized("根清单架构版本不受支持：", "Unsupported root manifest schema version: ") + "\(schemaVersion)")
        }
        var urls = channels.map(\.url)
        urls.append(contentsOf: [resourceIndexURL, announcementsURL, featureFlagsURL, revokedVersionsURL])
        for string in urls {
            guard let url = URL(string: string),
                  url.scheme == "https",
                  let host = url.host,
                  OTAConfig.allowedManifestHosts.contains(host) else {
                throw OTAError.invalidManifest(LilaCopy.localized("根清单地址不在允许范围内：", "Root manifest URL is outside the allowed range: ") + string)
            }
        }
    }
}

// MARK: - 历史与撤销

/// 历史发布条目。
struct OTAHistoryEntry: Codable, Equatable, Identifiable {
    var version: String
    var buildNumber: Int
    var channel: OTAChannel
    var releaseDate: String
    var downloadURL: String
    var fileSize: Int64
    var sha256: String
    var changelog: OTAChangelog
    /// 包型（旧历史文件缺省为 nil，按文件名/Aurora 判定）。
    var variant: OTAPackageVariant? = nil

    /// 条目的有效包型。
    var effectiveVariant: OTAPackageVariant {
        OTAPackageVariant.effective(explicit: variant, downloadURL: downloadURL)
    }

    /// 显式包型与文件名声明自洽才视为有效条目。
    var hasConsistentVariant: Bool {
        OTAPackageVariant.isConsistent(
            explicit: variant,
            named: OTAPackageVariant.namedInPackageFilename(downloadURL)?.variant)
    }

    /// 唯一标识含包型：同构建号的 Free 与 Full 是两条记录，
    /// 不得互相去重吞掉。
    var id: String { "\(version)+\(buildNumber)+\(effectiveVariant.rawValue)" }
}

/// 历史发布文档。
struct OTAReleaseHistory: Codable {
    // Early Aurora history files omitted the schema. This index is display-only.
    var schemaVersion: Int?
    var releases: [OTAHistoryEntry]

    /// 指定通道的历史条目。给出当前安装包型时按包型隔离：
    /// 只保留同型条目，历史 Aurora 条目只对 Full 可见（迁移
    /// 脉络），Free 不展示含隧道的旧包记录。
    func entries(for channel: OTAChannel,
                 variant: OTAPackageVariant? = nil) -> [OTAHistoryEntry] {
        guard schemaVersion == nil || schemaVersion == 1 else { return [] }
        return releases.filter {
            guard $0.channel == channel, $0.buildNumber > 0,
                  OTASemanticVersion($0.version) != nil,
                  $0.hasConsistentVariant else { return false }
            guard let variant else { return true }
            return $0.effectiveVariant.accepts(installed: variant)
        }
    }
}

/// 被撤销版本的条目。
struct OTARevokedEntry: Codable, Equatable {
    var version: String
    var buildNumber: Int
    var reason: OTALocalizedText
    var revokedAt: String
    /// 被撤销的包型；缺省（旧文档）表示该版本构建全部包型
    /// 撤销。显式 aurora 只撤销历史单包及其 Full 迁移脉络，
    /// 不连带同构建号的 Free。
    var variant: OTAPackageVariant? = nil

    /// 该撤销条目是否适用于给定清单（版本+构建+包型）。
    func applies(to manifest: OTAReleaseManifest) -> Bool {
        guard version == manifest.version,
              buildNumber == manifest.buildNumber else { return false }
        guard let variant else { return true }
        if variant == .aurora {
            return manifest.effectiveVariant == .aurora
                || manifest.effectiveVariant == .full
        }
        return variant == manifest.effectiveVariant
    }
}

/// 撤销版本列表文档。
struct OTARevokedList: Codable {
    var schemaVersion: Int
    var updatedAt: String
    var revoked: [OTARevokedEntry]
    /// 被撤销的签名密钥标识（可选；旧文档缺省时按空列表处理）。
    /// 列入其中的密钥即刻停止用于一切清单验签，包括内置密钥。
    var revokedKeyIDs: [String]?
}

// MARK: - 错误

/// OTA errors and their localized, user-facing descriptions.
enum OTAError: Error, LocalizedError {
    case invalidManifest(String)
    case staleManifest
    case downgradeBlocked
    case unsignedManifest
    case signatureInvalid
    case checksumMismatch
    case packageIdentityMismatch
    case variantMismatch(String)
    case httpStatus(Int)
    case network(String)
    case insufficientStorage
    case fileTooLarge
    case cancelled
    case notOnWiFi
    case resourceCorrupted(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidManifest:
            return AL("The update manifest is invalid.")
        case .staleManifest:
            return AL("The server returned an older update manifest.")
        case .downgradeBlocked:
            return AL("The requested build is older than or equal to the installed build.")
        case .unsignedManifest:
            return AL("The update manifest is unsigned.")
        case .signatureInvalid:
            return AL("The update manifest signature could not be verified.")
        case .checksumMismatch:
            return AL("The downloaded file could not be verified.")
        case .packageIdentityMismatch:
            return AL("The package identity, version, or build does not match the signed manifest.")
        case .variantMismatch(let reason):
            return reason.isEmpty
                ? LilaCopy.localized("更新包类型与当前安装包不一致，已拦截。", "The update package type does not match the installed package and was blocked.")
                : reason
        case .httpStatus(let code):
            return String(format: AL("The update server returned HTTP %d."), code)
        case .network(let detail):
            // 带上底层错误摘要（构造点已本地化），不再让所有
            // 网络失败都显示同一句无信息的话。
            let base = AL("The update server could not be reached.")
            let summary = detail.trimmingCharacters(in: .whitespacesAndNewlines)
            return summary.isEmpty ? base : "\(base) (\(summary))"
        case .insufficientStorage:
            return AL("There is not enough storage.")
        case .fileTooLarge:
            return AL("The download exceeds the size limit.")
        case .cancelled:
            return AL("The operation was cancelled.")
        case .notOnWiFi:
            return AL("Download paused until Wi-Fi is available.")
        case .resourceCorrupted:
            return AL("The resource file could not be verified.")
        case .io:
            return AL("A file could not be read or written.")
        }
    }
}

// MARK: - 校验工具

/// URL 与哈希格式的基础校验工具。
enum OTAValidator {
    /// 判断 URL 字符串是否为 https 且主机在对应白名单内。
    /// `forDownload` 为真时使用下载主机白名单，否则使用清单主机白名单。
    static func isAllowedURL(_ urlString: String, forDownload: Bool) -> Bool {
        guard let url = URL(string: urlString),
              url.scheme == "https",
              let host = url.host else {
            return false
        }
        let hosts = forDownload ? OTAConfig.allowedDownloadHosts : OTAConfig.allowedManifestHosts
        return hosts.contains(host)
    }

    /// 判断字符串是否为 64 位十六进制 SHA-256 值。
    static func isHexSHA256(_ s: String) -> Bool {
        guard s.count == 64 else { return false }
        return s.allSatisfy { $0.isHexDigit }
    }
}

// MARK: - 全局配置

/// OTA 子系统全局常量配置。
enum OTAConfig {
    /// OTA 站点根地址。
    static let baseURL = URL(string: "https://fafa888uk.github.io/LilaShift-3.0/ota/")!

    static let releaseBundleIdentifier = "com.fafa.lilashift.aurora"

    /// 根清单地址。
    static var manifestURL: URL { baseURL.appendingPathComponent("manifest.json") }

    /// 根清单签名文件地址（对 manifest.json 原始字节的 Ed25519 签名，Base64）。
    static var manifestSignatureURL: URL { baseURL.appendingPathComponent("manifest.sig") }

    /// 指定通道的历史 Aurora 单包清单地址（旧客户端仍读此
    /// 文件；新客户端仅在包型清单未发布时作迁移回退）。
    static func channelURL(_ channel: OTAChannel) -> URL {
        baseURL.appendingPathComponent("aurora/channels/\(channel.rawValue).json")
    }

    /// 指定通道+包型的发布清单地址：Free 与 Full 各一份，
    /// 同构建号互不覆盖。aurora 即历史单包地址。
    static func channelURL(_ channel: OTAChannel,
                           variant: OTAPackageVariant) -> URL {
        switch variant {
        case .aurora:
            return channelURL(channel)
        case .free, .full:
            return baseURL.appendingPathComponent(
                "aurora/channels/\(channel.rawValue)-\(variant.rawValue).json")
        }
    }

    /// 资源索引地址。
    static var resourcesIndexURL: URL { baseURL.appendingPathComponent("resources/index.json") }

    /// 公告索引地址。
    static var announcementsURL: URL { baseURL.appendingPathComponent("announcements/index.json") }

    /// 功能开关文档地址。
    static var featureFlagsURL: URL { baseURL.appendingPathComponent("features/flags.json") }

    /// 历史发布文档地址。
    static var historyURL: URL { baseURL.appendingPathComponent("aurora/history/releases.json") }

    /// 撤销版本列表地址。
    static var revokedURL: URL { baseURL.appendingPathComponent("security/revoked-versions.json") }

    /// 撤销列表签名文件地址（对 revoked-versions.json 原始
    /// 字节的 Ed25519 签名，Base64）。线上尚未发布该文件
    /// （2026-12-29 核查为 404）：客户端取到签名文件时强制
    /// 验签，取不到时维持 HTTPS 口径，待服务端补签后自动
    /// 收紧，口径见 OTAClient.fetchRevoked。
    static var revokedSignatureURL: URL { baseURL.appendingPathComponent("security/revoked-versions.json.sig") }

    /// 允许承载清单类文档的主机集合。
    static let allowedManifestHosts: Set<String> = ["fafa888uk.github.io"]

    /// 允许承载安装包下载的主机集合。
    static let allowedDownloadHosts: Set<String> = [
        "fafa888uk.github.io",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"
    ]

    /// 内置的清单签名公钥列表。
    static let signingKeys: [OTAPublicKey] = [
        OTAPublicKey(keyID: "ota-2026-01",
                     base64: "r3APiSouABrWWxJoFm/8iaspEdbgn7HQ/+pEEF94fWI=",
                     revoked: false)
    ]

    /// 当前签名密钥标识。
    static let currentKeyID = "ota-2026-01"

    /// 安装包下载大小上限（500 MB）。
    static let maxIPADownloadBytes: Int64 = 524_288_000

    /// 单次请求超时时间（秒）。
    static let requestTimeout: TimeInterval = 30

    /// 自动检查更新的节流间隔（6 小时）。
    static let checkThrottleInterval: TimeInterval = 6 * 3600

    /// 后台刷新任务标识。
    static let backgroundRefreshIdentifier = LilaBackgroundTaskID.resolve("com.fafa.lilashift.aurora.ota.refresh")
}

// MARK: - 接口健康检测

/// 单个 OTA 接口的健康状态。
enum OTAEndpointStatus: String, Sendable {
    case ok
    case httpError
    case unreachable
}

/// 一个 OTA 接口的检测结果（供设置页与诊断页展示）。
struct OTAEndpointHealth: Identifiable, Sendable {
    var name: String
    var url: URL
    var status: OTAEndpointStatus
    /// 状态说明（如 HTTP 状态码或错误描述）。
    var detail: String
    /// 本次请求耗时（毫秒）。
    var latencyMilliseconds: Int

    var id: String { url.absoluteString }
}
