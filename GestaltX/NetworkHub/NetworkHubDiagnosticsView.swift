// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI
import UniformTypeIdentifiers

struct NetworkHubServicesView: View {
    let model: NetworkHubModel

    var body: some View {
        List {
            Section {
                Text(hubText("检测向公开端点发送无账号的 HTTPS 请求。响应只反映当前设备网络路径上的端点可达性。", "Checks send unauthenticated HTTPS requests to public endpoints. Results describe endpoint reachability on the device’s current network path."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Button(hubText("检测全部服务", "Check all services"), systemImage: "waveform.path.ecg") {
                    model.checkServices(HubService.catalog)
                }.disabled(model.busy)
                .accessibilityIdentifier("network-services-start")
                if model.serviceTracker.isRunning {
                    HStack {
                        ProgressView()
                        Text(hubText("检测中", "Checking")
                             + (model.serviceTracker.progressText.map { " \($0)" } ?? ""))
                    }
                    Button(hubText("取消检测", "Cancel check"), role: .cancel) { model.cancel() }
                }
                if let success = model.serviceTracker.lastSuccessAt {
                    LabeledContent(
                        model.serviceTracker.isStale
                            ? hubText("历史结果（最近成功）", "Historical results (last success)")
                            : hubText("最近成功", "Last success"),
                        value: success.formatted(date: .abbreviated, time: .standard))
                }
                if model.serviceTracker.isStale && !model.serviceTracker.isRunning {
                    Text(hubText("网络已变化，下方为历史结果，不代表当前网络。",
                                 "The network changed; results below are historical and do not describe the current network."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button(hubText("重新检测当前网络", "Re-check current network")) {
                        model.checkServices(HubService.catalog, retry: true)
                    }.disabled(model.busy)
                } else if model.serviceTracker.lastOutcomeFailed && !model.serviceTracker.isRunning {
                    Button(hubText("重试检测", "Retry check")) {
                        model.checkServices(HubService.catalog, retry: true)
                    }.disabled(model.busy)
                }
            }
            ForEach(HubService.catalog) { service in
                Section(service.name) {
                    LabeledContent(hubText("检测端点", "Endpoint"), value: service.endpoint.host ?? "")
                    if let result = model.serviceResults[service.id] {
                        if let code = result.code {
                            LabeledContent("HTTPS", value: "HTTP " + String(code))
                        }
                        if let reason = result.failure { LabeledContent(hubText("失败原因", "Failure"), value: hubFailure(reason)) }
                        HubFact(LilaCopy.localized("HTTPS 请求耗时", "HTTPS request time"), metric(result.milliseconds))
                        HubFact(LilaCopy.localized("DNS 解析", "DNS lookup"), metric(result.dns))
                        HubFact(LilaCopy.localized("TCP 建连", "TCP connection"), metric(result.tcp))
                        HubFact(LilaCopy.localized("TLS 握手", "TLS handshake"), metric(result.tls))
                        LabeledContent(hubText("检测时间", "Checked"), value: result.date.formatted(date: .abbreviated, time: .standard))
                    }
                    Button(hubText("检测此服务", "Check this service")) { model.checkServices([service]) }.disabled(model.busy)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("AI 与服务检测", "AI and service checks"))
        .modifier(HubFeedback(model: model))
    }

    private func metric(_ value: Double?) -> String {
        value.map(hubMilliseconds) ?? hubText("无可用计时", "No timing available")
    }
}

struct NetworkHubBandwidthView: View {
    @State private var upload: (value: NetworkHubRequests.Bandwidth, date: Date)?
    @State private var download: (value: NetworkHubRequests.Bandwidth, date: Date)?
    @State private var task: Task<Void, Never>?
    @State private var generation = 0
    @State private var failed = false
    @State private var failedUploading: Bool?

    var body: some View {
        List {
            Section {
                Text(hubText("每次测试与 speed.cloudflare.com 传输 1 MB 应用数据，另有协议开销。对方可看到本次测试的出口 IP。结果反映当前系统路径的短时 HTTPS 吞吐量。",
                             "Each test transfers 1 MB of application data with speed.cloudflare.com, plus protocol overhead. Cloudflare sees the egress IP. The result samples HTTPS throughput on the current system path."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Button(hubText("测试下载 · 1 MB", "Test download · 1 MB"), systemImage: "arrow.down") {
                    run(uploading: false)
                }.disabled(task != nil)
                Button(hubText("测试上传 · 1 MB", "Test upload · 1 MB"), systemImage: "arrow.up") {
                    run(uploading: true)
                }.disabled(task != nil)
                if task != nil {
                    ProgressView()
                    Button(hubText("取消", "Cancel")) {
                        generation += 1
                        task?.cancel()
                        task = nil
                    }
                }
                if failed, let failedUploading {
                    Button(hubText("重试", "Retry")) { run(uploading: failedUploading) }
                        .disabled(task != nil)
                }
            }
            if upload != nil || download != nil || failed {
                Section(failed
                        ? hubText("历史测量（最近成功）", "Historical measurements (last success)")
                        : hubText("本次测量", "Current measurements")) {
                    if let download { result(hubText("下载", "Download"), download) }
                    if let upload { result(hubText("上传", "Upload"), upload) }
                    if failed {
                        Text(hubText("请求失败或超时，已保留上次成功结果（历史）。可重试。",
                                     "The request failed or timed out; the last successful result is kept as history. You can retry."))
                            .foregroundStyle(LilaColors.muted)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("HTTPS 带宽测试", "HTTPS bandwidth"))
        .onDisappear {
            generation += 1
            task?.cancel()
            task = nil
        }
    }

    private func run(uploading: Bool) {
        failed = false
        failedUploading = nil
        // Previous results stay visible until the new run succeeds;
        // the generation token stops a cancelled or superseded run
        // from overwriting newer state or clearing the new task.
        generation += 1
        let token = generation
        task = Task {
            do {
                let value = try await NetworkHubRequests.bandwidth(upload: uploading)
                try Task.checkCancellation()
                guard token == generation else { return }
                if uploading { upload = (value, Date()) } else { download = (value, Date()) }
            } catch {
                guard token == generation, !Task.isCancelled else { return }
                failed = true
                failedUploading = uploading
            }
            if token == generation { task = nil }
        }
    }

    private func result(
        _ label: String, _ measured: (value: NetworkHubRequests.Bandwidth, date: Date)
    ) -> some View {
        let formatted = measured.value.megabitsPerSecond
            .formatted(.number.precision(.fractionLength(0...2))) + " Mbps"
        return VStack(alignment: .leading, spacing: 2) {
            LabeledContent(label, value: formatted)
            Text(hubText("最近成功", "Last success") + " "
                 + measured.date.formatted(date: .abbreviated, time: .standard))
                .font(.caption).foregroundStyle(LilaColors.muted)
        }
    }
}

struct NetworkHubIPView: View {
    let model: NetworkHubModel
    @State private var torTask: Task<Void, Never>?
    @State private var torGeneration = 0
    @State private var torResult: (address: String, listed: Bool, date: Date)?
    @State private var torFailed = false

    var body: some View {
        List {
            Section(hubText("公网出口", "Public egress")) {
                Text(hubText("查询会向 ipify.org 与 ipinfo.io 发送请求，对方可以看到此次请求的出口 IP。", "Checking sends requests to ipify.org and ipinfo.io. These providers can see the request’s egress IP."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Button(hubText("查询 IPv4 和 IPv6", "Check IPv4 and IPv6"), systemImage: "globe") { model.checkIP() }
                    .disabled(model.busy)
                if model.ipTracker.isRunning {
                    HStack { ProgressView(); Text(hubText("查询中", "Checking")) }
                    Button(hubText("取消查询", "Cancel check"), role: .cancel) { model.cancel() }
                }
                if model.ipTracker.isStale && !model.ipTracker.isRunning {
                    Text(hubText("网络已变化，下方为历史结果，不代表当前出口。",
                                 "The network changed; results below are historical and do not describe the current egress."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button(hubText("重新查询当前网络", "Re-check current network")) {
                        model.checkIP(retry: true)
                    }.disabled(model.busy)
                } else if model.ipTracker.lastOutcomeFailed && !model.ipTracker.isRunning {
                    Button(hubText("重试查询", "Retry check")) { model.checkIP(retry: true) }
                        .disabled(model.busy)
                }
                HubFact("IPv4", model.addressText(for: model.publicIPv4)).privacySensitive()
                HubFact("IPv6", model.addressText(for: model.publicIPv6)).privacySensitive()
                if model.ipCheckedAt != nil, let route = model.publicIPv4 {
                    if let region = route.region {
                        HubFact(hubText("国家或地区", "Country or region"), region).privacySensitive()
                    }
                    if let asn = route.asn { HubFact("ASN", asn).privacySensitive() }
                    if let network = route.network {
                        HubFact(hubText("网络组织", "Network organization"), network).privacySensitive()
                    }
                }
                if let time = model.ipCheckedAt {
                    LabeledContent(
                        model.ipTracker.isStale
                            ? hubText("历史结果（最近成功）", "Historical result (last success)")
                            : hubText("最近成功", "Last success"),
                        value: time.formatted(date: .abbreviated, time: .standard))
                }
            }
            Section(hubText("Tor 出口名录", "Tor exit list")) {
                Text(hubText("此操作从 Tor Project 下载公开名录，并在设备上比较已测得的 IPv4 地址。该站点可看到此次 HTTPS 请求的出口。",
                             "This downloads the public Tor Project list and compares it locally with the measured IPv4 address. Tor Project can see the egress IP of the download."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                Button(hubText("核对公开名录", "Check the public list")) {
                    if let address = model.publicIPv4?.address { checkTor(address) }
                }
                .disabled(model.publicIPv4 == nil || model.busy || torTask != nil)
                if torTask != nil {
                    HStack { ProgressView(); Text(hubText("核对中", "Checking")) }
                    Button(hubText("取消核对", "Cancel check"), role: .cancel) {
                        torGeneration += 1
                        torTask?.cancel()
                        torTask = nil
                    }
                }
                if torFailed, let address = model.publicIPv4?.address {
                    Button(hubText("重试核对", "Retry check")) { checkTor(address) }
                        .disabled(model.busy || torTask != nil)
                }
                if let result = torResult, result.address == model.publicIPv4?.address {
                    LabeledContent(hubText("Tor Project IPv4", "Tor Project IPv4"),
                                   value: result.listed ? hubText("名录中列出", "Listed") : hubText("本次名录未列出", "Absent from this snapshot"))
                    Text(result.date.formatted(date: .abbreviated, time: .standard)).font(.caption)
                }
                if torFailed {
                    Text(hubText("未能读取 Tor 名录（失败或超时），已保留上次结果（如有，历史）。",
                                 "Unable to read the Tor list (failure or timeout); the previous result is kept as history."))
                        .foregroundStyle(LilaColors.muted)
                }
            }
            Section(hubText("本次会话的网络变化", "Network changes this session")) {
                ForEach(Array(model.pathChanges.enumerated()), id: \.offset) { _, change in Text(change) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("公网 IP 与网络", "Public IP and network"))
        .modifier(HubFeedback(model: model))
        .onDisappear {
            torGeneration += 1
            torTask?.cancel()
            torTask = nil
        }
    }

    private func checkTor(_ address: String) {
        torFailed = false
        torGeneration += 1
        let token = torGeneration
        torTask = Task {
            do {
                let listed = try await NetworkHubRequests.torExitStatus(address)
                try Task.checkCancellation()
                guard token == torGeneration else { return }
                torResult = (address, listed, Date())
            } catch {
                guard token == torGeneration, !Task.isCancelled else { return }
                torFailed = true
            }
            if token == torGeneration { torTask = nil }
        }
    }

}

struct NetworkHubEventView: View {
    let model: NetworkHubModel
    @State private var query = ""
    @State private var errorsOnly = false
    @State private var clear = false

    var body: some View {
        List {
            Section {
                Toggle(hubText("仅异常", "Errors only"), isOn: $errorsOnly)
                if model.library.events.isEmpty {
                    ContentUnavailableView(hubText("暂无记录", "No activity yet"), systemImage: "list.bullet.rectangle")
                }
                ForEach(model.library.events.reversed().filter(matches)) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(label(event.kind) + (event.count.map { " · \($0)" } ?? ""))
                        Text(event.date, format: .dateTime.month().day().hour().minute().second())
                            .font(.caption).foregroundStyle(LilaColors.muted)
                    }
                }
            }
        }
        .searchable(text: $query)
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("网络日志", "Network activity"))
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(hubText("导出诊断", "Export diagnostics"), systemImage: "square.and.arrow.up") { model.exportDiagnostics() }
                Button(hubText("清理日志", "Clear activity"), systemImage: "trash") { clear = true }
            }
        }
        .confirmationDialog(hubText("清除网络日志？", "Clear Network Hub activity?"), isPresented: $clear) {
            Button(hubText("清除", "Clear"), role: .destructive) { model.clearEvents() }
        }
        .modifier(HubExportSheet(model: model))
        .modifier(HubFeedback(model: model))
    }

    private func matches(_ event: HubEvent) -> Bool {
        let error = [HubEvent.Kind.refreshFailed, .importsRejected, .invalidReality].contains(event.kind)
        return (!errorsOnly || error) && (query.isEmpty || label(event.kind).localizedCaseInsensitiveContains(query))
    }

    private func label(_ kind: HubEvent.Kind) -> String {
        switch kind {
        case .imported: hubText("导入节点", "Imported nodes")
        case .refreshed: hubText("已更新订阅", "Refreshed subscription")
        case .refreshFailed: hubText("订阅更新失败", "Subscription refresh failed")
        case .importsRejected: hubText("跳过无效记录", "Skipped invalid entries")
        case .invalidReality: hubText("跳过无效 Reality 参数", "Skipped invalid Reality parameters")
        case .probeFinished: hubText("完成服务器 TCP 测速", "TCP measurements finished")
        case .storageRestored: hubText("已恢复备份", "Restored backup")
        }
    }
}

struct NetworkHubBackupView: View {
    let model: NetworkHubModel
    let stopTunnel: () -> Void
    @State private var picker = false
    @State private var confirmsClear = false
    @State private var recoveryKey = ""
    @State private var confirmsRestore = false
    @State private var removing: NetworkHubVault.SafetyCopy?
    @State private var copies: [NetworkHubVault.SafetyCopy]?
    @State private var listFailed = false
    @State private var retryList = 0

    var body: some View {
        Form {
            Section(hubText("访问控制", "Access control")) {
                NetworkHubProtectionToggle()
            }
            Section(hubText("配置备份", "Configuration backup")) {
                Button(hubText("创建加密备份", "Create encrypted backup"), systemImage: "lock.doc") { model.exportBackup() }
                    .disabled(model.busy || !model.loaded)
                SecureField(hubText("备份恢复密钥", "Backup recovery key"), text: $recoveryKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(model.busy || model.pendingRestore != nil)
                Button(hubText("选择并检查备份", "Choose and check backup"), systemImage: "doc.badge.magnifyingglass") {
                    picker = true
                }
                    .disabled(model.busy || model.pendingRestore != nil ||
                              recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let preview = model.pendingRestore {
                Section(LilaCopy.localized("恢复预览", "Restore preview")) {
                    if let metadata = preview.metadata {
                        LabeledContent(hubText("备份格式 / 数据版本", "Format / schema"),
                                       value: "\(metadata.formatVersion) / \(metadata.dataSchemaVersion)")
                        LabeledContent(hubText("创建版本", "Created with"),
                                       value: "\(metadata.appVersion) (\(metadata.buildNumber))")
                        LabeledContent(hubText("创建时间", "Created"), value: metadata.createdAt.formatted())
                        Text(hubText("SHA-256（备份内容）", "SHA-256 (backup contents)"))
                            .font(.caption)
                        Text(verbatim: metadata.sha256)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    } else if let copy = preview.safetyCopy {
                        LabeledContent(LilaCopy.localized("本机安全副本", "Local safety copy"),
                                       value: copy.date.formatted(date: .abbreviated, time: .standard))
                    } else {
                        Text(hubText("旧格式未记录创建时间或应用版本。", "This legacy format does not record a creation date or app version."))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                    Text(LilaCopy.localized("当前资料 → 备份内容", "Current library → backup"))
                        .font(.subheadline.weight(.semibold))
                    change(hubText("订阅", "Subscriptions"), preview.before.subscriptions, preview.subscriptionCount)
                    change(hubText("节点", "Nodes", localizationKey: "Network Nodes Label"),
                           preview.before.nodes, preview.nodeCount)
                    change(hubText("记录", "Activity records"), preview.before.events, preview.eventCount)
                    Text(LilaCopy.localized("核对后再确认。恢复会替换网络资料，并在内容变化前保留一份加密副本。",
                                            "Review before confirming. Restoring replaces your network library and saves an encrypted copy before changes."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button(hubText("恢复已检查的备份", "Restore checked backup"), role: .destructive) {
                        confirmsRestore = true
                    }
                    .disabled(model.busy)
                    Button(hubText("取消", "Cancel"), role: .cancel) { model.discardBackupPreview() }
                }
            }
            if model.pendingRestore == nil { safetyCopiesSection }
            Section(hubText("本地隐私", "Local privacy")) {
                Text(hubText("节点、订阅地址与测速历史使用本地 AES-GCM 加密。设备钥匙串保存加密密钥。日志只保存事件类型、计数和时间。", "AES-GCM encrypts nodes, subscription URLs and measurement history locally. The device Keychain holds the encryption key. Activity stores event types, counts and times."))
                Button(hubText("清除全部网络中心数据", "Erase all Network Hub data"), role: .destructive) { confirmsClear = true }
                    .disabled(model.busy)
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("备份与隐私", "Backup and privacy"))
        .task(id: ListRefresh(change: model.changeToken, retry: retryList, busy: model.busy)) {
            guard !model.busy else { return }
            do {
                let result = try await model.safetyCopies()
                try Task.checkCancellation()
                copies = result
                listFailed = false
            } catch {
                if Task.isCancelled { return }
                listFailed = true
                copies = nil
            }
        }
        .confirmationDialog(LilaCopy.localized("替换当前网络资料？", "Replace the current network library?"),
                            isPresented: $confirmsRestore, titleVisibility: .visible) {
            Button(LilaCopy.localized("确认恢复", "Restore"), role: .destructive) { model.restorePreparedBackup() }
        }
        .confirmationDialog(LilaCopy.localized("永久删除这份安全副本？", "Permanently delete this safety copy?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { copy in
            Button(LilaCopy.localized("永久删除", "Delete permanently"), role: .destructive) {
                model.removeSafetyCopy(copy)
            }
        }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                model.previewBackup(url, recoveryKey: recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines))
                recoveryKey = ""
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    model.error = LilaCopy.localized("无法打开所选文件，请检查权限并重试。",
                                                     "Cannot open the selected file. Check access and try again.")
                }
            }
        }
        .onDisappear {
            model.discardBackupPreview()
            recoveryKey = ""
        }
        .confirmationDialog(hubText("永久清除网络中心数据？", "Permanently erase Network Hub data?"), isPresented: $confirmsClear) {
            Button(hubText("永久清除", "Erase permanently"), role: .destructive) {
                stopTunnel()
                model.clearLibrary()
            }
        } message: {
            Text(LilaCopy.localized("本机网络资料及恢复前的安全副本都会删除。已导出到“文件”的备份将保留。",
                                    "The on-device network library and its safety copies will be deleted. Backups exported to Files will remain."))
        }
        .modifier(HubExportSheet(model: model))
        .modifier(HubFeedback(model: model))
    }

    private struct ListRefresh: Equatable {
        let change: Int
        let retry: Int
        let busy: Bool
    }

    private var safetyCopiesSection: some View {
        Section {
            if listFailed {
                Text(LilaCopy.localized("无法读取本机安全副本。", "Could not load local safety copies."))
                    .foregroundStyle(LilaColors.error)
                Button(LilaCopy.localized("重试", "Try again")) { retryList &+= 1 }
            } else if let copies {
                if copies.isEmpty {
                    Text(LilaCopy.localized("暂无安全副本", "No safety copies yet"))
                        .foregroundStyle(LilaColors.muted)
                }
                ForEach(copies) { copy in
                    HStack {
                        Button {
                            recoveryKey = ""
                            model.previewSafetyCopy(copy)
                        } label: {
                            VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                                Text(copy.date.formatted(date: .abbreviated, time: .standard))
                                Text(ByteCountFormatter.string(fromByteCount: Int64(copy.size), countStyle: .file))
                                    .font(.footnote).foregroundStyle(LilaColors.muted)
                            }
                            .frame(maxWidth: .infinity, minHeight: LilaSpacing.minTapTarget, alignment: .leading)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityHint(LilaCopy.localized("核对这份副本与当前资料", "Compare this copy to the current library"))
                        Button(role: .destructive) { removing = copy } label: {
                            Image(systemName: "trash")
                                .frame(width: LilaSpacing.minTapTarget, height: LilaSpacing.minTapTarget)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(LilaCopy.localized("删除安全副本", "Delete safety copy"))
                        .accessibilityValue(copy.date.formatted(date: .abbreviated, time: .standard))
                    }
                }
            } else {
                ProgressView(LilaCopy.localized("读取安全副本", "Loading safety copies"))
            }
        } header: {
            Text(LilaCopy.localized("恢复前的本机安全副本", "Local copies saved before restore"))
        } footer: {
            Text(LilaCopy.localized("点按日期可预览。副本依赖当前安装环境的本机密钥。卸载或更换签名前，请导出加密备份并另存恢复密钥。",
                                    "Tap a date to preview. Local copies depend on this installation’s key. Export an encrypted backup and keep its recovery key separately before uninstalling or changing signing identity."))
        }
        .disabled(model.busy)
    }

    private func change(_ title: String, _ current: Int, _ incoming: Int) -> some View {
        LabeledContent(title, value: current.formatted() + " → " + incoming.formatted())
            .accessibilityValue(LilaCopy.localized("当前", "Current") + " " + current.formatted()
                                + LilaCopy.localized("，备份", ", backup") + " " + incoming.formatted())
    }
}

func hubMilliseconds(_ value: Double) -> String {
    guard value.isFinite && value >= 0 else { return hubText("无可用计时", "No timing available") }
    return value.formatted(.number.precision(.fractionLength(0...1))) + " ms"
}

func hubFailure(_ failure: HubProbeFailure?) -> String {
    switch failure {
    case .timeout: hubText("超时", "Timed out")
    case .dns: hubText("DNS 失败", "DNS failed")
    case .refused: hubText("连接被拒绝", "Connection refused")
    case .unreachable: hubText("网络不可达", "Unreachable")
    case .tls: hubText("TLS 失败", "TLS failed")
    case .unsupportedProtocol: hubText("协议不支持", "Protocol not supported")
    case .other: hubText("连接失败", "Connection failed")
    case nil: hubText("未测", "Untested")
    }
}
