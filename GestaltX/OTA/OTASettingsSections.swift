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
                .accessibilityLabel(hasUpdate ? L("软件更新") + "，" + L("有新版本") : L("软件更新") + "，\(center.currentVersionString)")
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
                .accessibilityLabel(center.unreadAnnouncementCount > 0
                    ? L("消息中心") + LilaCopy.localized("，", ", ") + "\(center.unreadAnnouncementCount)" + LilaCopy.localized(" 条未读", " unread")
                    : L("消息中心"))
            } header: {
                Text(L("消息中心"))
            }
        }
    }
}
