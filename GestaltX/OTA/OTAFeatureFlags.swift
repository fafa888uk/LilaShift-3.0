// SPDX-License-Identifier: GPL-3.0-only
// OTA 远程功能开关：服务器下发开关文档，客户端结合系统版本、
// 客户端版本与灰度分桶在本地评估，避免未达标设备提前启用新功能。

import Foundation

/// 单个功能开关条目。
struct OTAFeatureFlag: Codable, Equatable {
    var key: String
    var enabled: Bool
    var minimumIOS: String?
    var minimumClientVersion: String?
    var rolloutPercentage: Int

    private enum CodingKeys: String, CodingKey {
        case key, enabled, minimumIOS, minimumClientVersion, rolloutPercentage
    }

    /// 自定义解码：最低版本字段可缺省；灰度百分比缺省时默认 100（全量）。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        minimumIOS = try container.decodeIfPresent(String.self, forKey: .minimumIOS)
        minimumClientVersion = try container.decodeIfPresent(String.self, forKey: .minimumClientVersion)
        rolloutPercentage = try container.decodeIfPresent(Int.self, forKey: .rolloutPercentage) ?? 100
    }

    /// 成员式初始化，供本地构造与测试使用。
    init(key: String,
         enabled: Bool,
         minimumIOS: String? = nil,
         minimumClientVersion: String? = nil,
         rolloutPercentage: Int = 100) {
        self.key = key
        self.enabled = enabled
        self.minimumIOS = minimumIOS
        self.minimumClientVersion = minimumClientVersion
        self.rolloutPercentage = rolloutPercentage
    }
}

/// 服务端 features/flags.json 的语义键，与线上文档逐字对应，
/// 每个键门控一个真实功能面（软件更新、资源中心、网络中心）。
enum OTAFeatureFlagKey {
    static let updateCenter = "ota.update-center"
    static let resourceCenter = "ota.resource-center"
    static let networkHub = "network-hub"
}

/// 远程开关门控口径：只有服务端明确下发且评估为 false 才关停；
/// 文档未拉到（离线、抓取失败）或未包含该键时默认放行，
/// 远程急停不能误伤离线用户。
enum OTAFeatureGate {
    static func isEnabled(_ flags: [String: Bool], key: String) -> Bool {
        flags[key] ?? true
    }
}

/// 功能开关文档。
struct OTAFeatureFlagsDocument: Codable {
    var schemaVersion: Int
    var sequence: Int64
    var flags: [OTAFeatureFlag]
}

/// 功能开关评估器。
enum OTAFeatureFlagEvaluator {
    /// 评估单个开关：总开关关闭、系统版本不足、客户端版本不足
    /// 或未命中灰度时均为 false；版本字段无法解析时按不达标处理。
    static func isEnabled(_ flag: OTAFeatureFlag,
                          deviceIOS: OTASemanticVersion,
                          clientVersion: OTASemanticVersion,
                          installID: String) -> Bool {
        guard flag.enabled else { return false }
        if let minimumIOS = flag.minimumIOS {
            guard let required = OTASemanticVersion(minimumIOS), deviceIOS >= required else {
                return false
            }
        }
        if let minimumClient = flag.minimumClientVersion {
            guard let required = OTASemanticVersion(minimumClient), clientVersion >= required else {
                return false
            }
        }
        return OTARollout.isIncluded(installID: installID, percentage: flag.rolloutPercentage)
    }

    /// 批量评估文档中全部开关，返回以 key 为键的结果字典。
    static func evaluateAll(_ doc: OTAFeatureFlagsDocument,
                            deviceIOS: OTASemanticVersion,
                            clientVersion: OTASemanticVersion,
                            installID: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for flag in doc.flags {
            result[flag.key] = isEnabled(flag,
                                         deviceIOS: deviceIOS,
                                         clientVersion: clientVersion,
                                         installID: installID)
        }
        return result
    }
}
