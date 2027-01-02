// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// 软件更新页：展示当前版本与更新状态、更新日志、通道与偏好设置、
/// 下载进度，以及下载完成后的签名安装说明与历史版本列表。
/// 本页只呈现 `OTAUpdateCenter` 的状态并转发用户操作，不自行联网。
struct OTAUpdateView: View {
    @ObservedObject private var center = OTAUpdateCenter.shared
    @Environment(\.sideloadDestination) private var sideloadDestination
    @Environment(\.signingDestination) private var signingDestination
    /// 「去签名安装」把包送进签名中心后，置真跳到签名页。
    @State private var showSigning = false
    /// 签名中心状态：导入被拒时就地显示它给出的原因。
    @ObservedObject private var signingCenter = SigningCenter.shared
    /// 最近一次「去签名安装」的导入是否被签名中心拒绝。
    @State private var importRejected = false
    /// The "Sign and Install" tap produced no handoff at all
    /// (re-verification failed): the centre's lastError is
    /// shown in place so the tap is never left unanswered.
    @State private var handoffUnavailable = false

    /// 更新日志语言：false 显示中文，true 显示英文。
    @State private var changelogEnglish = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") != true
    /// 是否呈现系统分享面板（分享已下载的 IPA 文件）。
    private struct InstallerPackage: Identifiable {
        let url: URL
        var id: URL { url }
    }
    @State private var installerPackage: InstallerPackage?

    // MARK: - 偏好设置绑定（经由 center.store 读写）

    private var autoCheckBinding: Binding<Bool> {
        Binding(get: { center.store.autoCheckEnabled },
                set: { center.setAutomaticChecks($0) })
    }

    private var wifiOnlyBinding: Binding<Bool> {
        Binding(get: { center.store.wifiOnlyDownloads },
                set: { center.setWiFiOnly($0) })
    }

    // MARK: - 格式化工具

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func formatRemaining(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        formatter.calendar = calendar
        formatter.allowedUnits = seconds < 60 ? [.second] : [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds.rounded())
    }

    /// 清单中的日期为 ISO8601 字符串，解析后按本地格式展示，解析失败时原样显示。
    private static func displayDate(_ isoString: String) -> String {
        guard let date = OTADateFormatting.date(from: isoString) else { return isoString }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private var deviceIOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    private var hasUpdate: Bool {
        if case .updateAvailable = center.updateStatus { return true }
        return false
    }

    private var isRevokedWarning: Bool {
        if case .revokedWarning = center.updateStatus { return true }
        return false
    }

    // MARK: - 主体

    var body: some View {
        List {
            currentVersionSection
            if let sideloadDestination {
                Section {
                    NavigationLink { sideloadDestination() } label: {
                        Label(AL("tracker.title"), systemImage: "square.and.arrow.down.on.square")
                    }
                }
            }
            statusSection
            if let manifest = center.latestManifest {
                changelogSection(manifest)
            }
            channelSection
            actionsSection
            if center.downloadedFileURL != nil {
                downloadedSection
            }
            historySection
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(AL("Software Update"))
        .navigationDestination(isPresented: $showSigning) {
            if let signingDestination { signingDestination() }
        }
        .task { await center.loadHistory() }
        .sheet(item: $installerPackage) { package in
            OTAShareSheet(items: [package.url])
        }
    }

    // MARK: - ① 当前版本

    private var currentVersionSection: some View {
        Section {
            HStack(spacing: LilaSpacing.medium) {
                BrandMark(size: 44).accessibilityHidden(true)
                Text(verbatim: GestaltBrand.productTitle).font(LilaTypography.sectionTitle)
            }
            .padding(.vertical, LilaSpacing.xSmall)
            LabeledContent(AL("Current Version"), value: center.currentVersionString)
            LabeledContent(AL("Build Number"), value: "\(center.currentBuild)")
            LabeledContent(AL("Device OS"), value: "iOS \(deviceIOSVersion)")
            if let lastCheckDate = center.lastCheckDate {
                LabeledContent(AL("Last Checked")) {
                    Text(lastCheckDate, format: .dateTime.year().month().day().hour().minute())
                }
            } else {
                LabeledContent(AL("Last Checked"), value: AL("Never Checked"))
            }
        } header: {
            Text(AL("Current Version"))
        }
    }

    // MARK: - ② 状态

    @ViewBuilder
    private var statusSection: some View {
        Section {
            if isRevokedWarning {
                // 已撤回版本持续警告条：红色样式，不随检查状态消失。
                HStack(alignment: .top, spacing: GlassTokens.rowSpacing) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(GlassTokens.dangerColor)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AL("This Version Has Been Revoked"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(GlassTokens.dangerColor)
                        Text(AL("This build has a known serious issue. Update to an available version or return to the previous stable version."))
                            .font(.caption)
                            .foregroundStyle(LilaColors.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }

            statusContent

            if let error = center.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(GlassTokens.warningColor)
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(LilaColors.muted)
                }
                .accessibilityElement(children: .combine)
                if let rejection = center.lastHandoffRejection {
                    InstallSiteUpdateFallback(center: center, reason: rejection)
                }
            }
        } header: {
            Text(AL("Update Status"))
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        switch center.updateStatus {
        case .upToDate:
            Label(AL("Up to Date"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(GlassTokens.successColor)
        case .updateAvailable(let forced):
            VStack(alignment: .leading, spacing: 6) {
                Label(forced ? AL("Important Update Required") : AL("Update Available"),
                      systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(Color.gestaltAccent)
                    .font(.subheadline.weight(.semibold))
                if let manifest = center.latestManifest {
                    manifestSummary(manifest)
                }
            }
            .accessibilityElement(children: .combine)
        case .revokedWarning:
            // 警告条已在上方展示，这里补充最新可用版本信息（若有）。
            if let manifest = center.latestManifest {
                manifestSummary(manifest)
            }
        case .incompatibleDevice:
            VStack(alignment: .leading, spacing: 4) {
                Label(AL("Update Is Incompatible"), systemImage: "iphone.slash")
                    .foregroundStyle(GlassTokens.warningColor)
                    .font(.subheadline.weight(.semibold))
                Text(AL("Install a newer iOS version before checking again."))
                    .font(.caption)
                    .foregroundStyle(LilaColors.muted)
                Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
                    Label(LilaCopy.localized("打开系统设置去更新 iOS", "Open Settings to update iOS"),
                          systemImage: "gearshape")
                }
                .font(.caption)
                if let manifest = center.latestManifest {
                    LabeledContent(AL("Latest Version"), value: manifest.version)
                    LabeledContent(AL("Minimum OS"), value: "iOS \(manifest.minimumIOS)")
                }
            }
            .accessibilityElement(children: .combine)
        case .ignored:
            Label(AL("Update Ignored"), systemImage: "eye.slash")
                .foregroundStyle(LilaColors.muted)
            if let manifest = center.latestManifest {
                LabeledContent(AL("Ignored Version"), value: manifest.version)
            }
        case .variantMismatch:
            VStack(alignment: .leading, spacing: 4) {
                Label(LilaCopy.localized("更新包类型不一致", "Package Type Mismatch"),
                      systemImage: "shippingbox.and.arrow.backward")
                    .foregroundStyle(GlassTokens.warningColor)
                    .font(.subheadline.weight(.semibold))
                Text(LilaCopy.localized("服务器提供的更新包与当前安装包类型（Free / Full）不一致，已拦截，不会下载。", "The update offered by the server does not match the installed package type (Free / Full) and was blocked. Nothing will be downloaded."))
                    .font(.caption)
                    .foregroundStyle(LilaColors.muted)
                InstallSiteUpdateFallback(center: center, reason: .variantMismatch)
            }
            .accessibilityElement(children: .combine)
        case .rolloutExcluded:
            Label(AL("Device Outside Current Rollout"), systemImage: "person.crop.circle.badge.clock")
                .foregroundStyle(LilaColors.muted)
            Text(AL("The update is rolling out in batches. Check again when it is available to more devices."))
                .font(.caption)
                .foregroundStyle(LilaColors.muted)
        case nil:
            Label(AL("Updates Have Not Been Checked"), systemImage: "minus.circle")
                .foregroundStyle(LilaColors.muted)
        }
    }

    /// 有更新时展示的最新版本摘要信息。
    private func manifestSummary(_ manifest: OTAReleaseManifest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(AL("Latest Version"), value: manifest.version)
            LabeledContent(AL("Build Number"), value: "\(manifest.buildNumber)")
            LabeledContent(AL("Release Channel"), value: manifest.channel.displayName)
            LabeledContent(LilaCopy.localized("包类型", "Package Type"),
                           value: manifest.effectiveVariant.displayName)
            LabeledContent(AL("Release Date"), value: Self.displayDate(manifest.releaseDate))
            LabeledContent(AL("Package Size"), value: Self.formatBytes(manifest.fileSize))
            LabeledContent(AL("Minimum OS"), value: "iOS \(manifest.minimumIOS)")
            LabeledContent(AL("Rollout"), value: "\(manifest.rolloutPercentage)%")
        }
        .font(.subheadline)
    }

    // MARK: - ③ 更新日志

    private func changelogSection(_ manifest: OTAReleaseManifest) -> some View {
        Section {
            Picker(AL("Release Notes Language"), selection: $changelogEnglish) {
                Text(verbatim: "中文").tag(false)
                Text("English").tag(true)
            }
            .pickerStyle(.segmented)

            let entries = changelogEnglish ? manifest.changelog.en : manifest.changelog.zh
            if entries.isEmpty {
                Text(AL("No Release Notes"))
                    .foregroundStyle(LilaColors.muted)
            } else {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .foregroundStyle(Color.gestaltAccent)
                            .accessibilityHidden(true)
                        Text(verbatim: entry)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(entry)
                }
            }
        } header: {
            Text(AL("Release Notes"))
        }
    }

    // MARK: - ④ 通道与偏好

    private var channelSection: some View {
        Section {
            Picker(AL("Update Channel"), selection: $center.channel) {
                ForEach(center.channel == .nightly ? OTAChannel.allCases : [OTAChannel.stable, .beta], id: \.self) { channel in
                    Text(channel.displayName).tag(channel)
                }
            }
            .disabled(center.isDownloading)
            .onChange(of: center.channel) { _, _ in
                // 切换通道后立即按新通道强制重新检查。
                Task { await center.checkForUpdates(force: true) }
            }

            if center.isDownloading {
                Text(AL("Pause or cancel the current download before changing channels."))
            }
            if center.channel == .nightly {
                Text(AL("No update has been published to this Aurora channel."))
            }
            ForEach(center.ignoredBuilds, id: \.self) { label in
                LabeledContent(label) {
                    Button(AL("Stop Ignoring")) { center.restoreIgnoredBuild(label) }
                }
            }
            Toggle(AL("Check Automatically"), isOn: autoCheckBinding)
            Toggle(AL("Download Only on Wi-Fi"), isOn: wifiOnlyBinding)

        } header: {
            Text(AL("Channel and Preferences"))
        } footer: {
            Text(AL("LilaShift collects no update statistics: checking and downloading talk only to the update channel, and nothing about this device is reported."))
        }
    }

    // MARK: - ⑤ 操作

    private var actionsSection: some View {
        Section {
            if !center.remoteFeatureEnabled(OTAFeatureFlagKey.updateCenter) {
                Text(LilaCopy.localized("软件更新已被远程停用，暂时无法检查或下载更新。", "Software update has been remotely disabled; checking and downloading updates is unavailable."))
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { await center.checkForUpdates(force: true) }
            } label: {
                HStack {
                    if center.isChecking {
                        ProgressView()
                            .accessibilityHidden(true)
                    }
                    Text(center.isChecking ? AL("Checking…") : AL("Check for Updates"))
                }
            }
            .disabled(center.isChecking || !center.remoteFeatureEnabled(OTAFeatureFlagKey.updateCenter))

            if hasUpdate && center.transferPhase.allowsStart {
                Button {
                    Task { await center.downloadLatest() }
                } label: {
                    Label(AL("Download Update"), systemImage: "arrow.down.to.line")
                }
                .disabled(center.isDownloading || !center.remoteFeatureEnabled(OTAFeatureFlagKey.updateCenter))

                Button(AL("Ignore This Version")) {
                    center.ignoreLatest()
                }
            }

            if let progress = center.downloadProgress, center.transferPhase == .downloading {
                downloadProgressView(progress)
            } else if center.transferPhase == .downloading {
                // 阶段已是下载中但进度对象还没回来（传输刚
                // 开始、或认领的后台任务还没报进度）：显示
                // 不确定进度，不让整行凭空消失。
                ProgressView(AL("Downloading…"))
            }
            if center.transferPhase == .checkingNetwork {
                ProgressView(AL("Checking the connection…"))
            } else if center.transferPhase == .reconnecting {
                ProgressView(AL("Reconnecting…"))
            } else if center.transferPhase == .pausing {
                ProgressView(AL("Pausing…"))
            } else if center.transferPhase == .cancelled {
                Text(AL("Download Canceled"))
            } else if center.transferPhase == .waitingForWiFi {
                Text(AL("Download paused until Wi-Fi is available."))
            } else if center.transferPhase == .verifying {
                ProgressView(AL("Verifying Package…"))
            } else if center.transferPhase == .paused {
                Text(AL("Download Paused"))
            }
            if center.transferPhase == .downloading {
                Button(AL("Pause")) { center.pauseDownload() }
            } else if center.transferPhase.canResume {
                Button(center.transferPhase == .interrupted ? AL("Retry Download") : AL("Resume")) {
                    Task { await center.resumeDownload() }
                }
            }
            if center.transferPhase.canResume || center.transferPhase == .downloading {
                Button(AL("Cancel"), role: .destructive) { center.cancelDownload() }
            }
        } header: {
            Text(AL("Update Actions"))
        }
    }

    private func downloadProgressView(_ progress: OTADownloadProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: progress.fraction)
                .tint(Color.gestaltAccent)
            HStack {
                Text("\(Self.formatBytes(progress.bytesWritten)) / \(Self.formatBytes(progress.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(LilaColors.muted)
                Spacer()
                Text("\(Self.formatBytes(Int64(progress.speedBytesPerSecond)))/s")
                    .font(.caption)
                    .foregroundStyle(LilaColors.muted)
            }
            .accessibilityElement(children: .combine)
            if let remaining = Self.formatRemaining(progress.estimatedRemainingSeconds) {
                remainingTimeView(remaining)
            }
        }
        .padding(.vertical, 4)
    }

    private func remainingTimeView(_ remaining: String) -> some View {
        let title: String = AL("Estimated Time Remaining")
        let line: String = "\(title) \(remaining)"
        return Text(line)
            .font(.caption)
            .foregroundStyle(LilaColors.muted)
    }

    // MARK: - ⑥ 下载完成

    private var downloadedSection: some View {
        Section {
            if let url = center.downloadedFileURL {
                LabeledContent(AL("Downloaded File"), value: url.lastPathComponent)
            }
            if signingDestination != nil {
                // 主按钮：复验全链通过后连同一次性移交凭据
                // 把包送进签名中心的移交入口，导入成功才跳
                // 到签名页接着签名安装；包的身份与校验与
                // 分享路径完全同一套（packageForInstaller）。
                // 凭据核对或团队/延寿/组件任一校验被拒时
                // 不跳转、不吞结果：签名中心给出的原因就地
                // 显示在本区，用户点明了才知道为何没跳过去。
                Button {
                    Task {
                        if let handoff = await center.packageForInstallerWithHandoff() {
                            if await SigningCenter.shared.importOTAUpdate(
                                url: handoff.url, credential: handoff.credential) {
                                importRejected = false
                                showSigning = true
                            } else {
                                importRejected = true
                            }
                        } else {
                            // The re-verification itself failed:
                            // say so on the spot (the centre's
                            // own reason) instead of leaving the
                            // tap unanswered.
                            handoffUnavailable = true
                        }
                    }
                } label: {
                    Label(AL("Sign and Install"), systemImage: "signature")
                }
                if importRejected, !signingCenter.message.isEmpty {
                    Text(signingCenter.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if handoffUnavailable, let error = center.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if importRejected, let handoffError = signingCenter.lastHandoffError {
                    InstallSiteUpdateFallback(center: center, reason: handoffError)
                }
            }
            Button {
                Task {
                    if let url = await center.packageForInstaller() {
                        installerPackage = InstallerPackage(url: url)
                    }
                }
            } label: {
                Label(AL("Share Package"), systemImage: "square.and.arrow.up")
            }
            Text(AL("The download is verified. Sign and install it with the built-in signing center, or share the package to another signing tool."))
                .font(.caption)
                .foregroundStyle(LilaColors.muted)
        } header: {
            Text(AL("Download Complete"))
        }
    }

    // MARK: - ⑦ 历史版本

    private var historySection: some View {
        Section {
            switch center.historyState {
            case .loading, .idle:
                ProgressView(LilaCopy.localized("正在读取版本记录", "Loading release history"))
            case .loaded:
                if center.history.isEmpty {
                    Text(AL("No Version History"))
                        .foregroundStyle(LilaColors.muted)
                }
            case .unavailable, .incompatible, .partial:
                Label(historyMessage, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                if !center.history.isEmpty && center.historyState != .partial {
                    Text(LilaCopy.localized("下方显示上次成功读取的记录。", "Showing the last successful result below."))
                        .font(.footnote)
                        .foregroundStyle(LilaColors.muted)
                }
                Button(AL("Read Again"), systemImage: "arrow.clockwise") {
                    Task { await center.loadHistory(force: true) }
                }
                .frame(minHeight: LilaSpacing.minTapTarget)
                .accessibilityIdentifier("aurora-history-retry")
            }
            if !center.history.isEmpty {
                ForEach(center.history) { entry in
                    historyRow(entry)
                }
            }
        } header: {
            Text(AL("Version History"))
        }
    }

    private func historyRow(_ entry: OTAHistoryEntry) -> some View {
        let versionTitle: String = AL("Version")
        let versionLine: String = "\(versionTitle) \(entry.version)"
        let buildTitle: String = AL("Build Number")
        let buildNumber: String = String(entry.buildNumber)
        let releaseDate: String = Self.displayDate(entry.releaseDate)
        let fileSize: String = Self.formatBytes(entry.fileSize)
        let buildLine: String = "\(buildTitle) \(buildNumber) · \(releaseDate) · \(fileSize)"
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(versionLine)
                    .font(.subheadline.weight(.semibold))
                if isRevokedEntry(entry) {
                    GlassStatusBadge(text: AL("Revoked"), tint: GlassTokens.dangerColor)
                } else if isIncompatibleEntry(entry) {
                    GlassStatusBadge(text: AL("Incompatible"), tint: GlassTokens.warningColor)
                }
            }
            Text(buildLine)
                .font(.caption)
                .foregroundStyle(LilaColors.muted)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var historyMessage: String {
        switch center.historyState {
        case .incompatible: return LilaCopy.localized("当前版本无法读取这份历史记录。", "This version cannot read the history format.")
        case .partial: return LilaCopy.localized("部分记录无效或重复，已保留其余记录。", "Some entries are invalid or repeated. Other entries are shown.")
        default: return LilaCopy.localized("未能读取版本记录，请检查网络后重试。", "History could not be read. Check your connection and retry.")
        }
    }

    /// 历史条目与当前最新清单为同一版本且该清单已被撤回时，标注已撤回。
    private func isRevokedEntry(_ entry: OTAHistoryEntry) -> Bool {
        guard let manifest = center.latestManifest, manifest.revoked else { return false }
        return entry.version == manifest.version && entry.buildNumber == manifest.buildNumber
            && entry.effectiveVariant.accepts(installed: manifest.effectiveVariant)
    }

    /// 历史条目与当前最新清单为同一版本且当前状态为设备不兼容时，标注不兼容。
    private func isIncompatibleEntry(_ entry: OTAHistoryEntry) -> Bool {
        guard case .incompatibleDevice = center.updateStatus,
              let manifest = center.latestManifest else { return false }
        return entry.version == manifest.version && entry.buildNumber == manifest.buildNumber
            && entry.effectiveVariant.accepts(installed: manifest.effectiveVariant)
    }
}

/// 系统分享面板封装：把已下载的 IPA 文件交给系统分享/存储流程。
/// 命名带 OTA 前缀，避免与 ContentView 中已有的 ShareSheet 重名冲突。
struct OTAShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
