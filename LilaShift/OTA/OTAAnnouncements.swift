// SPDX-License-Identifier: GPL-3.0-only
// OTA 公告模型与可见性过滤：公告文档由服务器下发，
// 本地结合已读/关闭/静默状态与过期时间决定展示集合与排序。

import Foundation

/// 公告类型。
enum OTAAnnouncementType: String, Codable {
    case release
    case maintenance
    case feature
    case security
    case compatibility
    case emergency
    case general
}

/// 公告严重程度。
enum OTAAnnouncementSeverity: String, Codable {
    case info
    case warning
    case critical
}

/// 单条公告。
struct OTAAnnouncement: Codable, Equatable, Identifiable {
    var id: String
    var type: OTAAnnouncementType
    var severity: OTAAnnouncementSeverity
    var title: OTALocalizedText
    var body: OTALocalizedText
    var publishedAt: String
    var expiresAt: String?
    var relatedVersion: String?
    var dismissible: Bool
    var enabled: Bool

    private enum CodingKeys: String, CodingKey {
        case id, type, severity, title, body, publishedAt, expiresAt, relatedVersion, dismissible, enabled
    }

    /// 自定义解码：expiresAt、relatedVersion 可缺省；
    /// enabled 缺省时默认 true（公告默认启用）。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        type = try container.decode(OTAAnnouncementType.self, forKey: .type)
        severity = try container.decode(OTAAnnouncementSeverity.self, forKey: .severity)
        title = try container.decode(OTALocalizedText.self, forKey: .title)
        body = try container.decode(OTALocalizedText.self, forKey: .body)
        publishedAt = try container.decode(String.self, forKey: .publishedAt)
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt)
        relatedVersion = try container.decodeIfPresent(String.self, forKey: .relatedVersion)
        dismissible = try container.decode(Bool.self, forKey: .dismissible)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    /// 成员式初始化，供本地构造与测试使用。
    init(id: String,
         type: OTAAnnouncementType,
         severity: OTAAnnouncementSeverity,
         title: OTALocalizedText,
         body: OTALocalizedText,
         publishedAt: String,
         expiresAt: String? = nil,
         relatedVersion: String? = nil,
         dismissible: Bool,
         enabled: Bool = true) {
        self.id = id
        self.type = type
        self.severity = severity
        self.title = title
        self.body = body
        self.publishedAt = publishedAt
        self.expiresAt = expiresAt
        self.relatedVersion = relatedVersion
        self.dismissible = dismissible
        self.enabled = enabled
    }
}

/// 公告文档（索引文件结构）。
struct OTAAnnouncementsDocument: Codable {
    var schemaVersion: Int
    var announcements: [OTAAnnouncement]
}

/// 公告可见性过滤与排序。
enum OTAAnnouncementFilter {
    /// 计算当前应展示的公告：
    /// 过滤未启用、已过期、已被用户关闭或设为不再提醒的公告，
    /// 但 critical 级别不受关闭与静默影响（始终展示）；
    /// 排序为 critical 优先，其次按发布时间降序。
    static func visible(_ list: [OTAAnnouncement], store: OTAStore, now: Date = Date()) -> [OTAAnnouncement] {
        let dismissed = store.dismissedAnnouncementIDs
        let silenced = store.silencedAnnouncementIDs
        let formatter = ISO8601DateFormatter()
        let filtered = list.filter { announcement in
            guard announcement.enabled else { return false }
            if let expiresAt = announcement.expiresAt,
               let expiry = formatter.date(from: expiresAt),
               expiry < now {
                return false
            }
            if announcement.severity != .critical {
                if dismissed.contains(announcement.id) { return false }
                if silenced.contains(announcement.id) { return false }
            }
            return true
        }
        return filtered.sorted { lhs, rhs in
            let lhsCritical = lhs.severity == .critical
            let rhsCritical = rhs.severity == .critical
            if lhsCritical != rhsCritical { return lhsCritical }
            // 发布时间为 ISO8601 字符串时字典序与时间序一致，可直接比较。
            return lhs.publishedAt > rhs.publishedAt
        }
    }

    /// 判断公告是否未读。
    static func isUnread(_ a: OTAAnnouncement, store: OTAStore) -> Bool {
        !store.readAnnouncementIDs.contains(a.id)
    }

    /// 下一条应弹窗的公告：可见集合里第一条未读且未弹过
    /// 的公告（critical 优先、其后按发布时间降序，与消息
    /// 中心排序一致）。已读、已关闭、已静默、已过期或
    /// 未启用的公告不弹；拉取失败时上层传入空集合，
    /// 这里自然返回 nil，不弹窗不报错。关掉弹窗时上层
    /// 同时记已读与已弹，同一公告不再弹，新 id 再弹一次。
    static func popupCandidate(_ list: [OTAAnnouncement],
                               store: OTAStore,
                               now: Date = Date()) -> OTAAnnouncement? {
        let shown = store.popupShownAnnouncementIDs
        return visible(list, store: store, now: now).first {
            isUnread($0, store: store) && !shown.contains($0.id)
        }
    }
}
