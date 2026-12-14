// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// 消息中心：展示 OTA 公告列表，未读公告带圆点标记，
/// 严重级别为紧急的公告以红色警告样式突出显示。
struct OTAMessageCenterView: View {
    @ObservedObject private var center = OTAUpdateCenter.shared
    @Environment(\.locale) private var locale

    /// 当前界面是否为英文环境，决定公告标题/正文取英文还是中文。
    private var isEnglish: Bool {
        !LilaLanguage.isChinese
    }

    var body: some View {
        List {
            if center.announcements.isEmpty {
                Text(LilaCopy.localized("暂无消息", "No messages"))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(LilaCopy.localized("暂无消息", "No messages"))
            } else {
                ForEach(Array(center.announcements.enumerated()), id: \.offset) { _, announcement in
                    NavigationLink {
                        OTAAnnouncementDetailView(announcement: announcement)
                    } label: {
                        announcementRow(announcement)
                    }
                    .accessibilityLabel(announcementLinkLabel(announcement))
                }
            }
        }
        .navigationTitle(L("消息中心"))
        .task { await center.checkForUpdates() }
    }

    private func announcementLinkLabel(_ announcement: OTAAnnouncement) -> String {
        let prefix: String = LilaCopy.localized("公告：", "Announcement: ")
        let title: String = announcement.title.preferred(english: isEnglish)
        return "\(prefix)\(title)"
    }

    private func announcementRow(_ announcement: OTAAnnouncement) -> some View {
        let isCritical = announcement.severity == .critical
        let isUnread = OTAAnnouncementFilter.isUnread(announcement, store: center.store)
        let rowLabel: String = announcementRowLabel(announcement, isUnread: isUnread, isCritical: isCritical)
        return HStack(alignment: .top, spacing: GlassTokens.rowSpacing) {
            Image(systemName: Self.iconName(for: announcement.type))
                .font(.title3)
                .foregroundStyle(isCritical ? GlassTokens.dangerColor : Color.gestaltAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(announcement.title.preferred(english: isEnglish))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCritical ? GlassTokens.dangerColor : .primary)
                Text(Self.displayDate(announcement.publishedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if isCritical {
                    Text(LilaCopy.localized("紧急公告，请立即查看", "Urgent announcement — please read now"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(GlassTokens.dangerColor)
                }
            }
            Spacer(minLength: 4)
            if isUnread {
                Circle()
                    .fill(Color.gestaltAccent)
                    .frame(width: 9, height: 9)
                    .padding(.top, 5)
                    .accessibilityLabel(LilaCopy.localized("未读", "Unread"))
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowLabel)
    }

    private func announcementRowLabel(_ announcement: OTAAnnouncement, isUnread: Bool, isCritical: Bool) -> String {
        var label: String = announcement.title.preferred(english: isEnglish)
        if isUnread {
            label += LilaCopy.localized("，未读", ", unread")
        }
        if isCritical {
            label += LilaCopy.localized("，紧急公告", ", urgent announcement")
        }
        return label
    }

    /// 公告时间为 ISO8601 字符串，解析后按本地格式展示，解析失败时原样显示。
    fileprivate static func displayDate(_ isoString: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: isoString) else { return isoString }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// 按公告类型挑选 SF Symbol：依据类型名称关键字匹配，未知类型用默认喇叭图标。
    private static func iconName(for type: OTAAnnouncementType) -> String {
        let name = String(describing: type).lowercased()
        if name.contains("emergency") { return "exclamationmark.octagon.fill" }
        if name.contains("security") { return "lock.shield.fill" }
        if name.contains("compatibility") { return "iphone.slash" }
        if name.contains("warning") || name.contains("alert") { return "exclamationmark.triangle.fill" }
        if name.contains("maintenance") { return "wrench.and.screwdriver.fill" }
        if name.contains("update") || name.contains("release") { return "arrow.down.circle.fill" }
        if name.contains("feature") { return "sparkles" }
        return "megaphone.fill"
    }
}

/// 公告详情：正文、发布时间与关联版本；打开即标记已读。
/// 可关闭且非紧急的公告提供“关闭”与“不再提醒”操作。
private struct OTAAnnouncementDetailView: View {
    let announcement: OTAAnnouncement

    @ObservedObject private var center = OTAUpdateCenter.shared
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    private var isEnglish: Bool {
        !LilaLanguage.isChinese
    }

    private var isCritical: Bool { announcement.severity == .critical }

    var body: some View {
        List {
            Section {
                if isCritical {
                    Label(LilaCopy.localized("紧急公告", "Urgent Announcement"), systemImage: "exclamationmark.octagon.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(GlassTokens.dangerColor)
                        .accessibilityLabel(LilaCopy.localized("紧急公告", "Urgent Announcement"))
                }
                Text(announcement.body.preferred(english: isEnglish))
                    .accessibilityLabel(announcement.body.preferred(english: isEnglish))
            } header: {
                Text(announcement.title.preferred(english: isEnglish))
            }

            Section {
                publishedRow
                if announcement.expiresAt != nil {
                    expiresRow
                }
                if announcement.relatedVersion != nil {
                    relatedVersionRow
                }
            } header: {
                Text(LilaCopy.localized("公告信息", "Announcement Info"))
            }

            // 紧急公告不可关闭：不提供关闭类操作，保证警告持续可见。
            if announcement.dismissible && !isCritical {
                Section {
                    Button(LilaCopy.localized("关闭", "Close")) {
                        center.dismissAnnouncement(announcement)
                        dismiss()
                    }
                    .accessibilityLabel(LilaCopy.localized("关闭这条公告", "Close this announcement"))
                    Button(LilaCopy.localized("不再提醒", "Don't Remind Me")) {
                        center.silenceAnnouncement(announcement)
                        dismiss()
                    }
                    .accessibilityLabel(LilaCopy.localized("不再提醒这类公告", "Don't remind me about announcements like this"))
                }
            }
        }
        .navigationTitle(LilaCopy.localized("公告详情", "Announcement"))
        .onAppear { center.markAnnouncementRead(announcement) }
    }

    private var publishedRow: some View {
        let title: String = LilaCopy.localized("发布时间", "Published")
        let value: String = OTAMessageCenterView.displayDate(announcement.publishedAt)
        let label: String = infoLabel(title: title, value: value)
        return LabeledContent(title, value: value)
            .accessibilityLabel(label)
    }

    private var expiresRow: some View {
        let title: String = LilaCopy.localized("失效时间", "Expires")
        let value: String = OTAMessageCenterView.displayDate(announcement.expiresAt ?? "")
        let label: String = infoLabel(title: title, value: value)
        return LabeledContent(title, value: value)
            .accessibilityLabel(label)
    }

    private var relatedVersionRow: some View {
        let title: String = LilaCopy.localized("关联版本", "Related Version")
        let value: String = announcement.relatedVersion ?? ""
        let label: String = infoLabel(title: title, value: value)
        return LabeledContent(title, value: value)
            .accessibilityLabel(label)
    }

    private func infoLabel(title: String, value: String) -> String {
        "\(title) \(value)"
    }
}
