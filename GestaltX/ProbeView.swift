// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Probe mode page (checklist items 19-22, 23-152, 153-160).
///
/// Directory entries are probe targets only: nothing is presented as
/// supported before a scan produces a verified hit on device.
/// Sub-path C lives in its own section and is labelled as guessed
/// writes that are not guaranteed to take effect.
struct ProbeModeView: View {
    @ObservedObject private var hotUpdate = ProbeHotUpdateStore.shared
    @State private var selected: ProbeAppEntry?
    @State private var hits: [ProbeHit] = []
    @State private var status: String = ""
    @State private var busy = false
    @State private var customFile = ""
    @State private var customKey = ""
    @State private var customValue = true
    /// Set once a scan actually read the selected app's
    /// container in this session: the measured proof that the
    /// file channel works on this device, whatever the build
    /// table infers.
    @State private var channelProven = false

    /// The build table says this build blocks the legacy file
    /// channel. Write entries stay disabled while that is the
    /// only evidence; a successful scan (a real read of the
    /// container) proves the channel and re-enables them.
    private var buildBlocked: Bool {
        if case .blocked = VersionSentinel.state(forBuild: SystemDeviceIdentitySource().osBuild) { return true }
        return false
    }
    private var supportBlocked: Bool { buildBlocked && !channelProven }

    private var visibleApps: [ProbeAppEntry] {
        let hidden = hotUpdate.hiddenBundleIDs
        return (ProbeCatalog.apps + hotUpdate.extraApps).filter { !hidden.contains($0.bundleID) }
    }

    var body: some View {
        List {
            Section {
                Text(LilaCopy.localized("探查只读取目标应用自己的配置文件，寻找与液态玻璃相关的键名。命中前不代表已支持；只有实际扫描命中并翻转验证后才算数。",
                                        "Probe mode only reads a target app's own config files looking for liquid-glass related key names. Nothing counts as supported before a scan hit is verified on device."))
                    .font(.footnote).foregroundStyle(.secondary)
                LabeledContent(LilaCopy.localized("远程配置", "Remote config"), value: hotUpdate.status)
                Button(LilaCopy.localized("检查热更新", "Check for config updates")) {
                    Task { await hotUpdate.refresh() }
                }
                if let announcement = hotUpdate.config.announcement {
                    Text(announcement).font(.footnote)
                }
            }
            if !status.isEmpty {
                Section { Text(status).font(.footnote) }
            }
            Section(LilaCopy.localized("探查目录", "Probe directory")) {
                ForEach(visibleApps) { app in
                    Button {
                        selected = app
                        hits = []
                        status = ""
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name)
                                Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                                if app.officialAdaptation == .documented {
                                    Text(LilaCopy.localized("官方已适配：效果来自应用官方，与本工具无关，命中与否另行实测。",
                                                            "Officially adapted by the vendor: any effect is the vendor's own, not this tool's result."))
                                        .font(.caption2).foregroundStyle(.secondary)
                                } else if app.officialAdaptation == .possible {
                                    Text(LilaCopy.localized("可能官方已适配，待目视确认。",
                                                            "Possibly adapted by the vendor; needs visual confirmation."))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                if let hint = app.scanHint {
                                    Text(hint).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if selected?.bundleID == app.bundleID {
                                Image(systemName: "checkmark.circle.fill")
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            if let app = selected {
                Section(LilaCopy.localized("只读扫描与命中翻转", "Read-only scan and hit flipping")) {
                    Button {
                        runScan(app)
                    } label: {
                        Label(LilaCopy.localized("扫描 \(app.name)", "Scan \(app.name)"), systemImage: "magnifyingglass")
                    }
                    .disabled(busy)
                    ForEach(hits) { hit in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.displayKeyPath).font(.caption).lineLimit(2)
                                Text(hit.relativePath).font(.caption2).foregroundStyle(.secondary)
                                Text(hit.preview).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if hit.isFlippable {
                                Button(hit.boolValue == true
                                       ? LilaCopy.localized("关", "Off")
                                       : LilaCopy.localized("开", "On")) {
                                    runFlip(app, hit)
                                }
                                .buttonStyle(.bordered)
                                .disabled(busy || supportBlocked)
                            } else if hit.byteOffset != nil {
                                Text(LilaCopy.localized("原始字节命中，只读", "Raw byte hit, read-only"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            } else {
                                Text(LilaCopy.localized("仅展示", "Display only"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section(LilaCopy.localized("自定义键（仅既有文件）", "Custom key (existing files only)")) {
                    TextField(LilaCopy.localized("相对路径，如 Library/Preferences/example.plist", "Relative path, e.g. Library/Preferences/example.plist"), text: $customFile)
                        .font(.caption)
                    TextField(LilaCopy.localized("键路径，用 . 分隔", "Key path, dot separated"), text: $customKey)
                        .font(.caption)
                    Toggle(LilaCopy.localized("布尔值", "Boolean value"), isOn: $customValue)
                    Button(LilaCopy.localized("写入自定义键", "Write custom key")) {
                        runCustomKey(app)
                    }
                    .disabled(busy || supportBlocked || customFile.isEmpty || customKey.isEmpty)
                }
                Section {
                    Text(LilaCopy.localized("猜测写、未保证生效：把候选键批量写进该应用的偏好文件，键名来自命名规律推导，没有实证。可能无效，也可能影响底栏类界面；写入前会自动备份。与上面的扫描翻转是两条独立路径。",
                                            "Guessed writes, not guaranteed to take effect: candidate keys derived from naming patterns are batch-written to the app's preferences file without verification. They may do nothing or affect bar-style UI; a backup is taken first. This is a separate path from scan flipping above."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let scheme = hotUpdate.scheme(for: app.bundleID) {
                        Text(LilaCopy.localized("实验方案（experimental）：\(scheme.keys?.count ?? 0) 个键，与该应用的探查条目合并管理，不单列为已支持。",
                                                "Experimental scheme: \(scheme.keys?.count ?? 0) keys, managed together with this app's probe entry, never listed as supported."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if supportBlocked {
                        Text(LilaCopy.localized("本机构建在构建表上封堵了文件通道，写入入口已禁用：先对该应用做一次扫描实测，扫描能真实读到容器文件后写入会放行；读不到时以扫描结果为准，不要反复点写入。",
                                                "This build is listed as blocking the file channel, so the write entries are disabled: run a scan for this app first — once a scan really reads the container files the writes unlock; if it cannot read, the scan result governs and retrying the write will not help."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(LilaCopy.localized("实验写入候选键", "Write candidate keys experimentally")) {
                        runExperiment(app)
                    }
                    .disabled(busy || supportBlocked)
                    if ProbeStore.floatingPlayerBundleIDs.contains(app.bundleID) {
                        Button(LilaCopy.localized("修复底部播放栏（只删本工具写过的冲突键）", "Repair bottom player bar (removes only conflict keys written by this tool)")) {
                            runRepair(app)
                        }
                        .disabled(busy || supportBlocked)
                    }
                } header: {
                    Text(LilaCopy.localized("实验猜测写", "Experimental guessed writes"))
                }
            }
        }
        // No automatic refresh on entry (audit P2-8): the
        // remote config file is not published yet, so an
        // automatic fetch on every visit was a guaranteed
        // failure request. The manual "检查热更新" button in
        // the first section is the only fetch path until the
        // file actually goes live.
    }

    private func runScan(_ app: ProbeAppEntry) {
        busy = true
        Task {
            let deadline = ContinuousClock.now + .seconds(60)
            let result = await Task.detached(priority: .userInitiated) {
                try? ProbeStore.scan(bundleID: app.bundleID)
            }.value
            busy = false
            if let result, ContinuousClock.now <= deadline {
                channelProven = true
                hits = result.hits
                status = LilaCopy.localized("扫描完成：\(result.filesScanned) 个文件，命中 \(result.hits.count) 条\(result.truncated ? "（已截断）" : "")。",
                                            "Scan done: \(result.filesScanned) files, \(result.hits.count) hits\(result.truncated ? " (truncated)" : "").")
            } else {
                status = LilaCopy.localized("扫描失败或超时：容器不可用或身份校验未通过，详情见所选应用的访问状态。",
                                            "Scan failed or timed out: the container is unavailable or identity verification did not pass.")
            }
        }
    }

    private func runFlip(_ app: ProbeAppEntry, _ hit: ProbeHit) {
        busy = true
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                do {
                    return try ProbeStore.flip(bundleID: app.bundleID, hit: hit)
                } catch {
                    return LilaCopy.localized("翻转失败，已保持原文件不变。原因：\(error.localizedDescription)", "Flip failed; the original file was left unchanged. Reason: \(error.localizedDescription)")
                }
            }.value
            busy = false
            status = message
        }
    }

    private func runCustomKey(_ app: ProbeAppEntry) {
        busy = true
        let file = customFile, keyText = customKey, value = customValue
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                let path = keyText.split(separator: ".").map { ProbeKeyComponent.key(String($0)) }
                do {
                    return try ProbeStore.setCustomKey(bundleID: app.bundleID, relativePath: file,
                                                       keyPath: path, newValue: .bool(value))
                } catch {
                    return LilaCopy.localized("写入失败。原因：\(error.localizedDescription)", "Write failed. Reason: \(error.localizedDescription)")
                }
            }.value
            busy = false
            status = message
        }
    }

    private func runExperiment(_ app: ProbeAppEntry) {
        busy = true
        let remoteKeys = hotUpdate.remoteKeys(for: app.bundleID)
        let exclusions = hotUpdate.extraExclusions
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                do {
                    return try ProbeStore.applyExperiment(bundleID: app.bundleID, remoteKeys: remoteKeys, extraExclusions: exclusions)
                } catch {
                    return LilaCopy.localized("实验写入失败，已保持原文件不变。原因：\(error.localizedDescription)", "Experimental write failed; the original file was left unchanged. Reason: \(error.localizedDescription)")
                }
            }.value
            busy = false
            status = message
        }
    }

    private func runRepair(_ app: ProbeAppEntry) {
        busy = true
        let remoteKeys = hotUpdate.remoteKeys(for: app.bundleID)
        Task {
            let message = await Task.detached(priority: .userInitiated) {
                (try? ProbeStore.repairFloatingPlayer(bundleID: app.bundleID, remoteKeys: remoteKeys))
                    ?? LilaCopy.localized("修复失败，已保持原文件不变。", "Repair failed; the original file was left unchanged.")
            }.value
            busy = false
            status = message
        }
    }
}
