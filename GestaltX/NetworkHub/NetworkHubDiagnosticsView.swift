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
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("检测全部服务", "Check all services"), systemImage: "waveform.path.ecg") {
                    model.checkServices(HubService.catalog)
                }.disabled(model.busy)
                .accessibilityIdentifier("network-services-start")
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
    @State private var upload: NetworkHubRequests.Bandwidth?
    @State private var download: NetworkHubRequests.Bandwidth?
    @State private var task: Task<Void, Never>?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                Text(hubText("每次测试与 speed.cloudflare.com 传输 1 MB 应用数据，另有协议开销。对方可看到本次测试的出口 IP。结果反映当前系统路径的短时 HTTPS 吞吐量。",
                             "Each test transfers 1 MB of application data with speed.cloudflare.com, plus protocol overhead. Cloudflare sees the egress IP. The result samples HTTPS throughput on the current system path."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("测试下载 · 1 MB", "Test download · 1 MB"), systemImage: "arrow.down") {
                    run(uploading: false)
                }.disabled(task != nil)
                Button(hubText("测试上传 · 1 MB", "Test upload · 1 MB"), systemImage: "arrow.up") {
                    run(uploading: true)
                }.disabled(task != nil)
                if task != nil {
                    ProgressView()
                    Button(hubText("取消", "Cancel")) { task?.cancel() }
                }
            }
            if upload != nil || download != nil || failed {
                Section(hubText("本次测量", "Current measurements")) {
                    if let download { result(hubText("下载", "Download"), download) }
                    if let upload { result(hubText("上传", "Upload"), upload) }
                    if failed {
                        Text(hubText("请求失败或服务未返回完整传输计时。", "The request failed or complete transfer timing was unavailable."))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("HTTPS 带宽测试", "HTTPS bandwidth"))
        .onDisappear { task?.cancel() }
    }

    private func run(uploading: Bool) {
        failed = false
        if uploading { upload = nil } else { download = nil }
        task = Task {
            defer { task = nil }
            do {
                let value = try await NetworkHubRequests.bandwidth(upload: uploading)
                try Task.checkCancellation()
                if uploading { upload = value } else { download = value }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private func result(_ label: String, _ value: NetworkHubRequests.Bandwidth) -> some View {
        let formatted = value.megabitsPerSecond.formatted(.number.precision(.fractionLength(0...2))) + " Mbps"
        return LabeledContent(label, value: formatted)
    }
}

struct NetworkHubIPView: View {
    let model: NetworkHubModel
    @State private var torTask: Task<Void, Never>?
    @State private var torResult: (address: String, listed: Bool, date: Date)?
    @State private var torFailed = false

    var body: some View {
        List {
            Section(hubText("公网出口", "Public egress")) {
                Text(hubText("查询会向 ipify.org 与 ipinfo.io 发送请求，对方可以看到此次请求的出口 IP。", "Checking sends requests to ipify.org and ipinfo.io. These providers can see the request’s egress IP."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("查询 IPv4 和 IPv6", "Check IPv4 and IPv6"), systemImage: "globe") { model.checkIP() }
                    .disabled(model.busy)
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
                    LabeledContent(hubText("检测时间", "Checked"), value: time.formatted(date: .abbreviated, time: .standard))
                }
            }
            Section(hubText("Tor 出口名录", "Tor exit list")) {
                Text(hubText("此操作从 Tor Project 下载公开名录，并在设备上比较已测得的 IPv4 地址。该站点可看到此次 HTTPS 请求的出口。",
                             "This downloads the public Tor Project list and compares it locally with the measured IPv4 address. Tor Project can see the egress IP of the download."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("核对公开名录", "Check the public list")) {
                    if let address = model.publicIPv4?.address { checkTor(address) }
                }
                .disabled(model.publicIPv4 == nil || model.busy || torTask != nil)
                if torTask != nil { ProgressView() }
                if let result = torResult, result.address == model.publicIPv4?.address {
                    LabeledContent(hubText("Tor Project IPv4", "Tor Project IPv4"),
                                   value: result.listed ? hubText("名录中列出", "Listed") : hubText("本次名录未列出", "Absent from this snapshot"))
                    Text(result.date.formatted(date: .abbreviated, time: .standard)).font(.caption)
                }
                if torFailed { Text(hubText("未能读取 Tor 名录", "Unable to read the Tor list")).foregroundStyle(.secondary) }
            }
            Section(hubText("本次会话的网络变化", "Network changes this session")) {
                ForEach(Array(model.pathChanges.enumerated()), id: \.offset) { _, change in Text(change) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("公网 IP 与网络", "Public IP and network"))
        .modifier(HubFeedback(model: model))
        .onDisappear { torTask?.cancel() }
    }

    private func checkTor(_ address: String) {
        torResult = nil
        torFailed = false
        torTask = Task {
            defer { torTask = nil }
            do {
                let listed = try await NetworkHubRequests.torExitStatus(address)
                try Task.checkCancellation()
                torResult = (address, listed, Date())
            } catch {
                if !Task.isCancelled { torFailed = true }
            }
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
                            .font(.caption).foregroundStyle(.secondary)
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
                Button(hubText("选择并检查备份", "Choose and check backup"), systemImage: "doc.badge.magnifyingglass") { picker = true }
                    .disabled(model.busy || recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let preview = model.pendingRestore {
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
                    } else {
                        Text(hubText("旧格式未记录创建时间或应用版本。", "This legacy format does not record a creation date or app version."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(LilaCopy.localized("当前资料 → 备份内容", "Current library → backup"))
                        .font(.subheadline.weight(.semibold))
                    change(hubText("订阅", "Subscriptions"), preview.before.subscriptions, preview.subscriptionCount)
                    change(hubText("节点", "Nodes", localizationKey: "Network Nodes Label"),
                           preview.before.nodes, preview.nodeCount)
                    change(hubText("记录", "Activity records"), preview.before.events, preview.eventCount)
                    Text(hubText("已用恢复密钥验证此文件。请确认这些数据来自您信任的备份。继续将替换网络资料，并保留当前资料的加密安全副本。", "This file authenticated with the recovery key. Continue only if you trust the backup. Restoring replaces the library after keeping an encrypted safety copy."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(hubText("恢复已检查的备份", "Restore checked backup"), role: .destructive) {
                        model.restorePreparedBackup()
                    }
                    .disabled(model.busy)
                    Button(hubText("取消", "Cancel"), role: .cancel) { model.discardBackupPreview() }
                }
            }
            Section(hubText("本地隐私", "Local privacy")) {
                Text(hubText("节点、订阅地址与测速历史使用本地 AES-GCM 加密。设备钥匙串保存加密密钥。日志只保存事件类型、计数和时间。", "AES-GCM encrypts nodes, subscription URLs and measurement history locally. The device Keychain holds the encryption key. Activity stores event types, counts and times."))
                Button(hubText("清除全部网络中心数据", "Erase all Network Hub data"), role: .destructive) { confirmsClear = true }
                    .disabled(model.busy)
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("备份与隐私", "Backup and privacy"))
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
        }
        .modifier(HubExportSheet(model: model))
        .modifier(HubFeedback(model: model))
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
    case .other: hubText("连接失败", "Connection failed")
    case nil: hubText("未测", "Untested")
    }
}
