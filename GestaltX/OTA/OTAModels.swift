// SPDX-License-Identifier: GPL-3.0-only
// OTA 核心数据模型：发布清单、根清单、历史、撤销列表、错误与全局配置。
// 本文件只定义数据结构与纯校验逻辑，不涉及网络与界面。

import Foundation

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

    /// 唯一标识由版本号与构建号组合而成。
    var id: String { "\(version)+\(buildNumber)" }
}

/// 历史发布文档。
struct OTAReleaseHistory: Codable {
    // Early Aurora history files omitted the schema. This index is display-only.
    var schemaVersion: Int?
    var releases: [OTAHistoryEntry]

    func entries(for channel: OTAChannel) -> [OTAHistoryEntry] {
        guard schemaVersion == nil || schemaVersion == 1 else { return [] }
        return releases.filter {
            $0.channel == channel && $0.buildNumber > 0 && OTASemanticVersion($0.version) != nil
        }
    }
}

/// 被撤销版本的条目。
struct OTARevokedEntry: Codable, Equatable {
    var version: String
    var buildNumber: Int
    var reason: OTALocalizedText
    var revokedAt: String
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
        case .httpStatus(let code):
            return String(format: AL("The update server returned HTTP %d."), code)
        case .network:
            return AL("The update server could not be reached.")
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

    /// 指定通道的发布清单地址。
    static func channelURL(_ channel: OTAChannel) -> URL {
        baseURL.appendingPathComponent("aurora/channels/\(channel.rawValue).json")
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
    static let backgroundRefreshIdentifier = "com.fafa.lilashift.aurora.ota.refresh"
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
