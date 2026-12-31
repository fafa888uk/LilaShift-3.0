// SPDX-License-Identifier: GPL-3.0-only
// 公告弹窗：新公告首次打开 App 直接弹窗显示全文，
// 关掉后记已读与已弹，同一公告不再弹；新公告 id
// 再弹一次。离线或拉取失败不弹窗不报错。
import SwiftUI

/// UI-test isolation for live-feed prompts. Every other first-run
/// gate in the app already accepts a launch-argument suppression
/// (acceptedWelcome, sharedImportNotice, the Network Hub lock);
/// the OTA announcement and update prompts were the exception —
/// they present sheets over the root as soon as the live feed
/// answers, so an XCUITest launch against the production feed is
/// blocked by a sheet it cannot dismiss ("Root is hidden or
/// blocked"). The UI tests pass `-LilaShift.UITesting YES`;
/// real launches never set it, so user behaviour is unchanged.
enum LilaUITesting {
    static var isActive: Bool {
        UserDefaults.standard.bool(forKey: "LilaShift.UITesting")
    }
}

/// 公告弹窗修饰器，挂在根视图上，与更新提示弹窗同级。
/// 公告独立拉取（不依赖更新检查成败）；有未读且未弹过
/// 的公告时弹窗，一次一条，关掉后下一条接着弹。
/// 更新提示正要弹时让行，避免两个 sheet 互相吞掉，
/// 更新提示稍后/关闭后的下一次回前台再弹公告。
struct OTAAnnouncementPopup: ViewModifier {
    @ObservedObject private var center = OTAUpdateCenter.shared
    @State private var presented: OTAAnnouncement?

    func body(content: Content) -> some View {
        content
            .task { await refreshAndPresent() }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await refreshAndPresent() }
            }
            .onChange(of: center.announcements) { _, _ in
                presentIfNeeded()
            }
            .sheet(item: $presented, onDismiss: presentIfNeeded) { announcement in
                OTAAnnouncementPopupView(announcement: announcement) {
                    center.closeAnnouncementPopup(announcement)
                    presented = nil
                }
            }
    }

    private func refreshAndPresent() async {
        await center.refreshAnnouncements()
        presentIfNeeded()
    }

    private func presentIfNeeded() {
        guard !LilaUITesting.isActive else { return }
        guard presented == nil else { return }
        // 更新提示优先：新版本弹窗未被稍后时先让它弹，
        // 公告等下一次回前台再弹，不丢（未读状态保留）。
        if center.store.autoCheckEnabled,
           case .updateAvailable? = center.updateStatus,
           let latest = center.latestManifest, !latest.revoked,
           !OTAUpdatePrompt.isSnoozed(build: latest.buildNumber,
                                      channel: latest.channel,
                                      variant: latest.effectiveVariant,
                                      defaults: .standard, now: Date()) {
            return
        }
        presented = center.popupAnnouncement
    }
}

/// 公告弹窗正文：浅色玻璃卡片，标题、正文（长文可
/// 滚动）、发布时间与「知道了」关闭按钮。下滑关闭
/// 与点按钮同等对待，都记已读不再弹。
private struct OTAAnnouncementPopupView: View {
    let announcement: OTAAnnouncement
    let onClose: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var isEnglish: Bool { !LilaLanguage.isChinese }
    private var isCritical: Bool { announcement.severity == .critical }

    var body: some View {
        NavigationStack {
            ScrollView {
                LilaGlassCard {
                    VStack(alignment: .leading, spacing: GlassTokens.rowSpacing) {
                        HStack(spacing: GlassTokens.rowSpacing) {
                            Image(systemName: isCritical
                                  ? "exclamationmark.octagon.fill" : "megaphone.fill")
                                .font(.title3)
                                .foregroundStyle(isCritical
                                                 ? GlassTokens.dangerColor
                                                 : Color.gestaltAccent)
                                .accessibilityHidden(true)
                            Text(announcement.title.preferred(english: isEnglish))
                                .font(.headline)
                                .foregroundStyle(isCritical
                                                 ? GlassTokens.dangerColor : .primary)
                        }
                        Text(announcement.body.preferred(english: isEnglish))
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(OTAMessageCenterView.displayDate(announcement.publishedAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .background(LilaAuroraBackground())
            .navigationTitle(LilaCopy.localized("公告", "Announcement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LilaCopy.localized("关闭", "Close")) { close() }
                        .accessibilityLabel(LilaCopy.localized(
                            "关闭公告", "Close announcement"))
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    close()
                } label: {
                    Text(LilaCopy.localized("知道了", "Got it"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LilaAuroraPrimaryButtonStyle())
                .padding()
                .accessibilityLabel(LilaCopy.localized(
                    "知道了，关闭公告", "Got it, close announcement"))
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear {
            // 下滑关闭同样记已读：onClose 幂等，
            // 点按钮关闭时已记录，这里重复调用无副作用。
            onClose()
        }
    }

    private func close() {
        onClose()
        dismiss()
    }
}
