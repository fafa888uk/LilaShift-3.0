// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// 设置页中的 OTA 入口区段：软件更新、远程资源中心、消息中心。
/// 由 `SystemSettingsView` 在列表顶部嵌入，只做导航入口与状态徽标，
/// 具体功能分别在三个目标页面中实现。
struct OTASettingsSections: View {
    @ObservedObject private var center = OTAUpdateCenter.shared

    /// 是否有可用更新（用于软件更新入口右侧徽标）。
    private var hasUpdate: Bool {
        if case .updateAvailable = center.updateStatus { return true }
        return false
    }

    // 无障碍文案先拼成显式 String，避免在 ViewBuilder 里做三元加多段拼接推断。
    private var updateEntryLabel: String {
        let title: String = L("软件更新")
        if hasUpdate {
            let badge: String = L("有新版本")
            return "\(title)，\(badge)"
        }
        let version: String = center.currentVersionString
        return "\(title)，\(version)"
    }

    private var messageEntryLabel: String {
        let title: String = L("消息中心")
        let unreadCount: Int = center.unreadAnnouncementCount
        guard unreadCount > 0 else { return title }
        let separator: String = LilaCopy.localized("，", ", ")
        let suffix: String = LilaCopy.localized(" 条未读", " unread")
        return "\(title)\(separator)\(unreadCount)\(suffix)"
    }

    var body: some View {
        Group {
            Section {
                NavigationLink {
                    OTAUpdateView()
                } label: {
                    HStack {
                        Label(L("软件更新"), systemImage: "arrow.down.circle")
                        Spacer()
                        if hasUpdate {
                            GlassStatusBadge(text: L("有新版本"), tint: GlassTokens.warningColor)
                        } else {
                            Text(center.currentVersionString)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityLabel(updateEntryLabel)
            } header: {
                Text(L("软件更新"))
            }

            Section {
                NavigationLink {
                    OTAResourceCenterView()
                } label: {
                    Label(L("远程资源中心"), systemImage: "cloud.and.arrow.down")
                }
                .accessibilityLabel(L("远程资源中心"))
            } header: {
                Text(L("远程资源中心"))
            }

            Section {
                NavigationLink {
                    OTAMessageCenterView()
                } label: {
                    HStack {
                        Label(L("消息中心"), systemImage: "bell")
                        Spacer()
                        if center.unreadAnnouncementCount > 0 {
                            Text("\(center.unreadAnnouncementCount)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(GlassTokens.dangerColor, in: Capsule())
                        }
                    }
                }
                .accessibilityLabel(messageEntryLabel)
            } header: {
                Text(L("消息中心"))
            }
        }
    }
}
