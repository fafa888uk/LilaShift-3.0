// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Launch / foreground OTA prompt: when a newer signed manifest is
/// available, offer 立即更新 (existing download + verify + share-to-
/// signer flow) or 稍后 (snoozed per build for 24 hours).
struct OTAUpdatePrompt: ViewModifier {
    @ObservedObject private var center = OTAUpdateCenter.shared
    @State private var presentedBuild: Int?
    @State private var shareURL: URL?
    @State private var pendingShareURL: URL?
    @State private var closingForShare = false

    private var manifest: OTAReleaseManifest? {
        guard case .updateAvailable? = center.updateStatus else { return nil }
        return center.latestManifest
    }

    private var promptBinding: Binding<OTAReleaseManifest?> {
        Binding(
            get: { presentedBuild.flatMap { _ in manifest } },
            set: { newValue in
                // Swipe-to-dismiss counts as 稍后： snooze this
                // build instead of re-prompting on every
                // foreground. Closing to hand off to the share
                // sheet is not a dismissal.
                if newValue == nil {
                    if !closingForShare, let build = presentedBuild {
                        Self.snooze(build: build)
                    }
                    presentedBuild = nil
                }
            }
        )
    }

    private var shareBinding: Binding<ShareItem?> {
        Binding(
            get: { shareURL.map(ShareItem.init) },
            set: { shareURL = $0?.url }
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
            .onChange(of: center.updateStatus) { _, _ in
                presentIfNeeded()
            }
            .sheet(item: promptBinding, onDismiss: {
                // Present the share sheet only after the prompt
                // sheet has fully dismissed; setting both in the
                // same update dropped the share sheet.
                closingForShare = false
                if let pendingShareURL {
                    shareURL = pendingShareURL
                    self.pendingShareURL = nil
                }
            }) { item in
                prompt(item)
            }
            .sheet(item: shareBinding) { item in
                OTAShareSheet(items: [item.url])
            }
    }

    private struct ShareItem: Identifiable {
        let url: URL
        var id: URL { url }
    }

    static func snoozeKey(build: Int) -> String {
        "LilaShift.ota.promptSnooze.\(build)"
    }

    private static func snooze(build: Int) {
        UserDefaults.standard.set(
            Date().addingTimeInterval(24 * 3600),
            forKey: snoozeKey(build: build))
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
        guard center.store.autoCheckEnabled, presentedBuild == nil,
              let item = manifest else { return }
        if let until = UserDefaults.standard.object(
            forKey: Self.snoozeKey(build: item.buildNumber)) as? Date,
           until > Date() { return }
        presentedBuild = item.buildNumber
    }

    private var updateButtonTitle: String {
        switch center.transferPhase {
        case .paused, .interrupted:
            return LilaCopy.localized("继续更新", "Resume update")
        case .waitingForWiFi:
            return LilaCopy.localized("连接 Wi-Fi 后继续", "Resume on Wi-Fi")
        case .completed:
            return LilaCopy.localized("分享安装包", "Share package")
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
            }
            .navigationTitle(LilaCopy.localized("发现新版本", "Update available"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LilaCopy.localized("稍后", "Later")) {
                        Self.snooze(build: item.buildNumber)
                        presentedBuild = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(updateButtonTitle) {
                        Task {
                            // Paused / waiting / interrupted
                            // transfers resume; a completed one
                            // goes straight to re-verification.
                            if center.transferPhase.canResume {
                                await center.resumeDownload()
                            } else if center.transferPhase != .completed {
                                await center.downloadLatest()
                            }
                            // Re-verify signature, revocation
                            // and bytes before handing the
                            // package to the share sheet; on
                            // failure stay here and show the
                            // error instead of sharing stale
                            // bytes.
                            if let url = await center.packageForInstaller() {
                                pendingShareURL = url
                                closingForShare = true
                                presentedBuild = nil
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
