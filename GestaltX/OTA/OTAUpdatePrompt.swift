// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Launch / foreground OTA prompt: when a newer signed manifest is
/// available, offer 立即更新 (download + verify, then the same
/// sign-and-install handoff as the software update page) or
/// 稍后 (snoozed per build for 24 hours).
struct OTAUpdatePrompt: ViewModifier {
    @ObservedObject private var center = OTAUpdateCenter.shared
    @ObservedObject private var signingCenter = SigningCenter.shared
    @State private var presented: OTAReleaseManifest?
    /// 导入成功待弹窗完全关闭后再打开签名页（与旧分享交接
    /// 同一时序：两个 sheet 同帧切换会丢后一个）。
    @State private var pendingShowSigning = false
    /// 因交接而关闭弹窗不算「稍后」，不触发 24 小时 snooze。
    @State private var closingForHandoff = false
    /// 最近一次移交导入被签名中心拒绝：原因就地显示。
    @State private var importRejected = false

    private var manifest: OTAReleaseManifest? {
        guard center.remoteFeatureEnabled(OTAFeatureFlagKey.updateCenter),
              center.store.autoCheckEnabled, case .updateAvailable? = center.updateStatus,
              let latest = center.latestManifest, latest.channel == center.channel,
              !latest.revoked, center.store.ignoredVersions(matching: latest).isEmpty else { return nil }
        return latest
    }

    private var promptBinding: Binding<OTAReleaseManifest?> {
        Binding(
            get: { presented == manifest ? presented : nil },
            set: { newValue in
                // Swipe-to-dismiss counts as 稍后： snooze this
                // build instead of re-prompting on every
                // foreground. Closing to hand off to the signing
                // page is not a dismissal.
                if newValue == nil {
                    if !closingForHandoff, let item = presented, item == manifest {
                        Self.snooze(item)
                    }
                    presented = nil
                }
            }
        )
    }

    func body(content: Content) -> some View {
        content
            .task { await check() }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await check() }
            }
            // A check that was already in flight when this view
            // appeared (launch check, channel switch) settles
            // after check() returned; present then instead of
            // losing the prompt until the next foreground.
            .onChange(of: center.isChecking) { _, checking in
                if !checking { presentIfNeeded() }
            }
            .onChange(of: center.channel) { _, _ in
                presented = nil
            }
            .onChange(of: center.updateStatus) { _, _ in
                presentIfNeeded()
            }
            .sheet(item: promptBinding, onDismiss: {
                // Open the signing page only after the prompt
                // sheet has fully dismissed; setting both in the
                // same update dropped the second sheet.
                closingForHandoff = false
                if pendingShowSigning {
                    pendingShowSigning = false
                    SideloadCenter.shared.showSigning = true
                }
            }) { item in
                prompt(item)
            }
    }

    static func snoozeKey(build: Int) -> String {
        "LilaShift.ota.promptSnooze.\(build)"
    }

    static func snoozeKey(build: Int, channel: OTAChannel) -> String {
        let legacy = snoozeKey(build: build)
        return channel == .stable ? legacy : legacy + "." + channel.rawValue
    }

    /// 稍后提醒按包型隔离：同构建号 Free 与 Full 各自计时。
    /// Full 沿用历史 Aurora 键（迁移脉络，旧提醒不失效），
    /// Free 使用独立后缀，不继承 Full 的稍后状态。
    static func snoozeKey(build: Int, channel: OTAChannel,
                          variant: OTAPackageVariant?) -> String {
        let base = snoozeKey(build: build, channel: channel)
        guard let variant, variant == .free else { return base }
        return base + ".free"
    }

    static func isSnoozed(build: Int, channel: OTAChannel, defaults: UserDefaults, now: Date) -> Bool {
        isSnoozed(build: build, channel: channel, variant: nil,
                  defaults: defaults, now: now)
    }

    static func isSnoozed(build: Int, channel: OTAChannel,
                          variant: OTAPackageVariant?,
                          defaults: UserDefaults, now: Date) -> Bool {
        let key = snoozeKey(build: build, channel: channel, variant: variant)
        guard let until = defaults.object(forKey: key) as? Date else { return false }
        return until > now
    }

    private static func snooze(_ item: OTAReleaseManifest) {
        UserDefaults.standard.set(
            Date().addingTimeInterval(24 * 3600),
            forKey: snoozeKey(build: item.buildNumber, channel: item.channel,
                              variant: item.effectiveVariant))
    }

    /// Changelog lines in the app language, falling back to the
    /// other language only when the preferred one is empty.
    /// Traditional Chinese converts the Simplified lines.
    static func changelogLines(_ changelog: OTAChangelog,
                               chinese: Bool, traditional: Bool) -> [String] {
        let preferred = chinese ? changelog.zh : changelog.en
        let fallback = chinese ? changelog.en : changelog.zh
        let lines = preferred.isEmpty ? fallback : preferred
        guard traditional, chinese, !changelog.zh.isEmpty else { return lines }
        return lines.map {
            $0.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? $0
        }
    }

    private func check() async {
        guard center.store.autoCheckEnabled else { return }
        // Waits for any in-flight check instead of reading a
        // stale manifest (see OTAUpdateCenter.checkForUpdates).
        await center.checkForUpdates()
        presentIfNeeded()
    }

    private func presentIfNeeded() {
        guard !LilaUITesting.isActive else { return }
        guard !center.isChecking, !closingForHandoff, !pendingShowSigning else { return }
        guard let item = manifest else {
            presented = nil
            return
        }
        guard presented != item else { return }
        presented = Self.isSnoozed(build: item.buildNumber, channel: item.channel,
                                   variant: item.effectiveVariant,
                                   defaults: .standard, now: Date()) ? nil : item
    }

    private var updateButtonTitle: String {
        switch center.transferPhase {
        case .paused, .interrupted:
            return LilaCopy.localized("继续更新", "Resume update")
        case .waitingForWiFi:
            return LilaCopy.localized("连接 Wi-Fi 后继续", "Resume on Wi-Fi")
        case .completed:
            return LilaCopy.localized("去签名安装", "Sign and Install")
        default:
            return LilaCopy.localized("立即更新", "Update now")
        }
    }

    private var updateButtonDisabled: Bool {
        if center.isDownloading { return true }
        switch center.transferPhase {
        case .checkingNetwork, .pausing, .verifying, .reconnecting:
            return true
        default:
            return false
        }
    }

    private func prompt(_ item: OTAReleaseManifest) -> some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent(LilaCopy.localized("新版本", "New version"),
                                   value: "\(item.version) (\(item.buildNumber))")
                    LabeledContent(LilaCopy.localized("当前版本", "Current"),
                                   value: "\(center.currentVersionString) (\(center.currentBuild))")
                    LabeledContent(LilaCopy.localized("大小", "Size"),
                                   value: ByteCountFormatter.string(
                                       fromByteCount: item.fileSize, countStyle: .file))
                }
                Section(LilaCopy.localized("更新说明", "What's new")) {
                    let lines = Self.changelogLines(
                        item.changelog,
                        chinese: LilaLanguage.isChinese,
                        traditional: LilaLanguage.isTraditional)
                    if lines.isEmpty {
                        Text(LilaCopy.localized("暂无更新说明。", "No release notes."))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(lines, id: \.self) { line in
                            Text(line)
                        }
                    }
                }
                if center.isDownloading {
                    Section {
                        ProgressView(value: center.downloadProgress?.fraction ?? 0)
                        Text(LilaCopy.localized("正在下载并校验…", "Downloading and verifying…"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if center.transferPhase == .paused
                            || center.transferPhase == .interrupted {
                    Section {
                        Text(LilaCopy.localized("下载已暂停，点「继续更新」接着下载，不用从头开始。",
                                                "Download paused. Resume to continue where it left off."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if center.transferPhase == .waitingForWiFi {
                    Section {
                        Text(LilaCopy.localized("当前设置仅 Wi-Fi 下载，且未连接 Wi-Fi。连接 Wi-Fi 后点「连接 Wi-Fi 后继续」，或到更新设置里关闭仅 Wi-Fi 下载。",
                                                "Downloads are Wi-Fi only and no Wi-Fi is connected. Join Wi-Fi and resume, or turn off Wi-Fi-only downloads in update settings."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error = center.lastError {
                    Section { Text(error).foregroundStyle(.red) }
                }
                if importRejected, !signingCenter.message.isEmpty {
                    Section { Text(signingCenter.message).foregroundStyle(.red) }
                }
                if importRejected, let handoffError = signingCenter.lastHandoffError {
                    Section {
                        InstallSiteUpdateFallback(center: center, reason: handoffError)
                    }
                }
                if let rejection = center.lastHandoffRejection {
                    Section {
                        InstallSiteUpdateFallback(center: center, reason: rejection)
                    }
                }
            }
            .navigationTitle(LilaCopy.localized("发现新版本", "Update available"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LilaCopy.localized("稍后", "Later")) {
                        Self.snooze(item)
                        presented = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(updateButtonTitle) {
                        Task {
                            importRejected = false
                            // Paused / waiting / interrupted
                            // transfers resume; a completed one
                            // goes straight to re-verification.
                            if center.transferPhase.canResume {
                                await center.resumeDownload()
                            } else if center.transferPhase != .completed {
                                await center.downloadLatest()
                            }
                            // Re-verify signature, revocation and
                            // bytes, then hand the package to the
                            // signing center's OTA handoff entry
                            // with its one-time credential, exactly
                            // like the software update page does:
                            // success closes the prompt and opens
                            // the signing page; rejection stays
                            // here and shows the signing center's
                            // own reason instead of dead-ending.
                            if center.transferPhase == .completed,
                               let handoff = await center.packageForInstallerWithHandoff() {
                                if await SigningCenter.shared.importOTAUpdate(
                                    url: handoff.url, credential: handoff.credential) {
                                    pendingShowSigning = true
                                    closingForHandoff = true
                                    presented = nil
                                } else {
                                    importRejected = true
                                }
                            }
                        }
                    }
                    .disabled(updateButtonDisabled)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
