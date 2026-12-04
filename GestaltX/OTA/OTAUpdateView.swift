// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// 软件更新页：展示当前版本与更新状态、更新日志、通道与偏好设置、
/// 下载进度，以及下载完成后的签名安装说明与历史版本列表。
/// 本页只呈现 `OTAUpdateCenter` 的状态并转发用户操作，不自行联网。
struct OTAUpdateView: View {
    @ObservedObject private var center = OTAUpdateCenter.shared

    /// 更新日志语言：false 显示中文，true 显示英文。
    @State private var changelogEnglish = false
    /// 是否呈现系统分享面板（分享已下载的 IPA 文件）。
    private struct InstallerPackage: Identifiable {
        let url: URL
        var id: URL { url }
    }
    @State private var installerPackage: InstallerPackage?

    // MARK: - 偏好设置绑定（经由 center.store 读写）

    private var autoCheckBinding: Binding<Bool> {
        Binding(get: { center.store.autoCheckEnabled },
                set: { center.store.autoCheckEnabled = $0 })
    }

    private var wifiOnlyBinding: Binding<Bool> {
        Binding(get: { center.store.wifiOnlyDownloads },
                set: { center.store.wifiOnlyDownloads = $0 })
    }

    private var statisticsBinding: Binding<Bool> {
        Binding(get: { center.store.statisticsOptIn },
                set: { center.store.statisticsOptIn = $0 })
    }

    // MARK: - 格式化工具

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// 把预计剩余秒数格式化为简体中文时长文案。
    private static func formatRemaining(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded())
        if total < 60 { return "约 \(total) 秒" }
        let minutes = total / 60
        let rest = total % 60
        if minutes < 60 {
            return rest == 0 ? "约 \(minutes) 分钟" : "约 \(minutes) 分 \(rest) 秒"
        }
        let hours = minutes / 60
        let restMinutes = minutes % 60
        return restMinutes == 0 ? "约 \(hours) 小时" : "约 \(hours) 小时 \(restMinutes) 分钟"
    }

    /// 清单中的日期为 ISO8601 字符串，解析后按本地格式展示，解析失败时原样显示。
    private static func displayDate(_ isoString: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: isoString) else { return isoString }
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
        .navigationTitle("软件更新")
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
                Text(verbatim: GestaltBrand.displayName).font(LilaTypography.sectionTitle)
            }
            .padding(.vertical, LilaSpacing.xSmall)
            LabeledContent("当前版本", value: center.currentVersionString)
                .accessibilityLabel("当前版本 \(center.currentVersionString)")
            LabeledContent("构建号", value: "\(center.currentBuild)")
                .accessibilityLabel("当前构建号 \(center.currentBuild)")
            LabeledContent("设备系统", value: "iOS \(deviceIOSVersion)")
                .accessibilityLabel("设备系统版本 iOS \(deviceIOSVersion)")
            if let lastCheckDate = center.lastCheckDate {
                LabeledContent("最后检查") {
                    Text(lastCheckDate, format: .dateTime.year().month().day().hour().minute())
                }
                .accessibilityLabel("最后检查时间 \(lastCheckDate.formatted(date: .abbreviated, time: .shortened))")
            } else {
                LabeledContent("最后检查", value: "尚未检查")
                    .accessibilityLabel("尚未检查更新")
            }
        } header: {
            Text("当前版本")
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
                        Text("当前版本已被撤回")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(GlassTokens.dangerColor)
                        Text("此版本存在已知严重问题，请尽快更新到可用版本或回退到上一个稳定版本。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("警告：当前版本已被撤回，请尽快处理")
            }

            statusContent

            if let error = center.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(GlassTokens.warningColor)
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("检查更新出错：\(error)")
            }
        } header: {
            Text("更新状态")
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        switch center.updateStatus {
        case .upToDate:
            Label("已是最新版本", systemImage: "checkmark.circle.fill")
                .foregroundStyle(GlassTokens.successColor)
                .accessibilityLabel("已是最新版本")
        case .updateAvailable(let forced):
            VStack(alignment: .leading, spacing: 6) {
                Label(forced ? "有必须安装的重要更新" : "有新版本可用",
                      systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(Color.gestaltAccent)
                    .font(.subheadline.weight(.semibold))
                if let manifest = center.latestManifest {
                    manifestSummary(manifest)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(forced ? "有必须安装的重要更新" : "有新版本可用")
        case .revokedWarning:
            // 警告条已在上方展示，这里补充最新可用版本信息（若有）。
            if let manifest = center.latestManifest {
                manifestSummary(manifest)
            }
        case .incompatibleDevice:
            VStack(alignment: .leading, spacing: 4) {
                Label("新版本与本机不兼容", systemImage: "iphone.slash")
                    .foregroundStyle(GlassTokens.warningColor)
                    .font(.subheadline.weight(.semibold))
                Text("最新版本要求的系统版本高于本机当前系统，请先升级 iOS 后再检查更新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let manifest = center.latestManifest {
                    LabeledContent("最新版本", value: manifest.version)
                    LabeledContent("最低系统要求", value: "iOS \(manifest.minimumIOS)")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("新版本与本机不兼容")
        case .ignored:
            Label("已忽略此版本", systemImage: "eye.slash")
                .foregroundStyle(.secondary)
                .accessibilityLabel("已忽略此版本，再次手动检查可重新获取")
            if let manifest = center.latestManifest {
                LabeledContent("被忽略的版本", value: manifest.version)
                    .accessibilityLabel("被忽略的版本 \(manifest.version)")
            }
        case .rolloutExcluded:
            Label("本次灰度未包含本机", systemImage: "person.crop.circle.badge.clock")
                .foregroundStyle(.secondary)
                .accessibilityLabel("本次灰度发布未包含本机，正式推送后将自动获取")
            Text("新版本正在分批推送，本机暂不在本批次内，正式推送后即可更新。")
                .font(.caption)
                .foregroundStyle(.secondary)
        case nil:
            Label("尚未检查更新", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
                .accessibilityLabel("尚未检查更新")
        }
    }

    /// 有更新时展示的最新版本摘要信息。
    private func manifestSummary(_ manifest: OTAReleaseManifest) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("最新版本", value: manifest.version)
                .accessibilityLabel("最新版本 \(manifest.version)")
            LabeledContent("构建号", value: "\(manifest.buildNumber)")
                .accessibilityLabel("最新构建号 \(manifest.buildNumber)")
            LabeledContent("发布通道", value: manifest.channel.displayName)
                .accessibilityLabel("发布通道 \(manifest.channel.displayName)")
            LabeledContent("发布时间", value: Self.displayDate(manifest.releaseDate))
                .accessibilityLabel("发布时间 \(Self.displayDate(manifest.releaseDate))")
            LabeledContent("安装包大小", value: Self.formatBytes(manifest.fileSize))
                .accessibilityLabel("安装包大小 \(Self.formatBytes(manifest.fileSize))")
            LabeledContent("最低系统要求", value: "iOS \(manifest.minimumIOS)")
                .accessibilityLabel("最低系统要求 iOS \(manifest.minimumIOS)")
            LabeledContent("灰度比例", value: "\(manifest.rolloutPercentage)%")
                .accessibilityLabel("灰度推送比例百分之 \(manifest.rolloutPercentage)")
        }
        .font(.subheadline)
    }

    // MARK: - ③ 更新日志

    private func changelogSection(_ manifest: OTAReleaseManifest) -> some View {
        Section {
            Picker("更新日志语言", selection: $changelogEnglish) {
                Text("中文").tag(false)
                Text("English").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("切换更新日志语言")

            let entries = changelogEnglish ? manifest.changelog.en : manifest.changelog.zh
            if entries.isEmpty {
                Text("暂无更新日志")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("暂无更新日志")
            } else {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .foregroundStyle(Color.gestaltAccent)
                            .accessibilityHidden(true)
                        Text(entry)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(entry)
                }
            }
        } header: {
            Text("更新日志")
        }
    }

    // MARK: - ④ 通道与偏好

    private var channelSection: some View {
        Section {
            Picker("更新通道", selection: $center.channel) {
                ForEach([OTAChannel.stable, .beta, .nightly], id: \.self) { channel in
                    Text(channel.displayName).tag(channel)
                }
            }
            .accessibilityLabel("选择更新通道")
            .onChange(of: center.channel) { _, _ in
                // 切换通道后立即按新通道强制重新检查。
                Task { await center.checkForUpdates(force: true) }
            }

            Toggle("自动检查更新", isOn: autoCheckBinding)
                .accessibilityLabel("自动检查更新")
            Toggle("仅在 Wi-Fi 下下载", isOn: wifiOnlyBinding)
                .accessibilityLabel("仅在 Wi-Fi 下下载更新")
            Toggle("匿名使用统计", isOn: statisticsBinding)
                .accessibilityLabel("匿名使用统计")
        } header: {
            Text("通道与偏好")
        } footer: {
            Text("匿名统计默认关闭。开启后仅发送匿名的版本计数，不包含任何设备标识或个人信息。")
        }
    }

    // MARK: - ⑤ 操作

    private var actionsSection: some View {
        Section {
            Button {
                Task { await center.checkForUpdates(force: true) }
            } label: {
                HStack {
                    if center.isChecking {
                        ProgressView()
                            .accessibilityHidden(true)
                    }
                    Text(center.isChecking ? "正在检查…" : "检查更新")
                }
            }
            .disabled(center.isChecking)
            .accessibilityLabel(center.isChecking ? "正在检查更新" : "检查更新")

            if hasUpdate {
                Button {
                    Task { await center.downloadLatest() }
                } label: {
                    Label("下载更新", systemImage: "arrow.down.to.line")
                }
                .disabled(center.isDownloading)
                .accessibilityLabel("下载更新")

                Button("忽略此版本") {
                    center.ignoreLatest()
                }
                .accessibilityLabel("忽略此版本，不再提示本次更新")
            }

            if let progress = center.downloadProgress {
                downloadProgressView(progress)
            }
        } header: {
            Text("操作")
        }
    }

    private func downloadProgressView(_ progress: OTADownloadProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: progress.fraction)
                .tint(Color.gestaltAccent)
                .accessibilityLabel("下载进度 \(Int((progress.fraction * 100).rounded()))%")
            HStack {
                Text("\(Self.formatBytes(progress.bytesWritten)) / \(Self.formatBytes(progress.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Self.formatBytes(Int64(progress.speedBytesPerSecond)))/s")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("已下载 \(Self.formatBytes(progress.bytesWritten))，共 \(Self.formatBytes(progress.totalBytes))，速度每秒 \(Self.formatBytes(Int64(progress.speedBytesPerSecond)))")
            if let remaining = Self.formatRemaining(progress.estimatedRemainingSeconds) {
                Text("预计剩余 \(remaining)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("预计剩余时间 \(remaining)")
            }
            HStack(spacing: 16) {
                if center.isDownloading {
                    Button("暂停") { center.pauseDownload() }
                        .accessibilityLabel("暂停下载")
                } else {
                    Button("继续") {
                        Task { await center.resumeDownload() }
                    }
                    .accessibilityLabel("继续下载")
                }
                Button("取消", role: .destructive) { center.cancelDownload() }
                    .accessibilityLabel("取消下载")
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 4)
    }

    // MARK: - ⑥ 下载完成

    private var downloadedSection: some View {
        Section {
            if let url = center.downloadedFileURL {
                LabeledContent("已下载文件", value: url.lastPathComponent)
                    .accessibilityLabel("已下载文件 \(url.lastPathComponent)")
            }
            Button {
                Task {
                    if let url = await center.packageForInstaller() {
                        installerPackage = InstallerPackage(url: url)
                    }
                }
            } label: {
                Label("分享安装包", systemImage: "square.and.arrow.up")
            }
            .accessibilityLabel("分享已下载的安装包")
            Text("请将已校验的 IPA 导入签名工具。覆盖升级需要沿用旧版的实际应用身份及兼容的签名权限，并在安装器中确认。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("可通过上方分享按钮将 IPA 交给安装工具，或先存储到“文件”。")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("下载完成")
        }
    }

    // MARK: - ⑦ 历史版本

    private var historySection: some View {
        Section {
            if center.history.isEmpty {
                Text("暂无历史版本记录")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("暂无历史版本记录")
            } else {
                ForEach(Array(center.history.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("版本 \(entry.version)")
                                .font(.subheadline.weight(.semibold))
                            if isRevokedEntry(entry) {
                                GlassStatusBadge(text: "已撤回", tint: GlassTokens.dangerColor)
                            } else if isIncompatibleEntry(entry) {
                                GlassStatusBadge(text: "不兼容", tint: GlassTokens.warningColor)
                            }
                            Spacer()
                            if let downloadURL = URL(string: entry.downloadURL) {
                                Link("下载", destination: downloadURL)
                                    .font(.subheadline.weight(.semibold))
                                    .accessibilityLabel("下载历史版本 \(entry.version)")
                            }
                        }
                        Text("构建号 \(entry.buildNumber) · \(Self.displayDate(entry.releaseDate)) · \(Self.formatBytes(entry.fileSize))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("历史版本 \(entry.version)，构建号 \(entry.buildNumber)，大小 \(Self.formatBytes(entry.fileSize))\(isRevokedEntry(entry) ? "，已撤回" : "")")
                }
            }
        } header: {
            Text("历史版本")
        }
    }

    /// 历史条目与当前最新清单为同一版本且该清单已被撤回时，标注已撤回。
    private func isRevokedEntry(_ entry: OTAHistoryEntry) -> Bool {
        guard let manifest = center.latestManifest, manifest.revoked else { return false }
        return entry.version == manifest.version && entry.buildNumber == manifest.buildNumber
    }

    /// 历史条目与当前最新清单为同一版本且当前状态为设备不兼容时，标注不兼容。
    private func isIncompatibleEntry(_ entry: OTAHistoryEntry) -> Bool {
        guard case .incompatibleDevice = center.updateStatus,
              let manifest = center.latestManifest else { return false }
        return entry.version == manifest.version && entry.buildNumber == manifest.buildNumber
    }
}

/// 系统分享面板封装：把已下载的 IPA 文件交给系统分享/存储流程。
/// 命名带 OTA 前缀，避免与 ContentView 中已有的 ShareSheet 重名冲突。
private struct OTAShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
