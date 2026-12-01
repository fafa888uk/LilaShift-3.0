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
            }
            ForEach(HubService.catalog) { service in
                Section(service.name) {
                    LabeledContent(hubText("检测端点", "Endpoint"), value: service.endpoint.host ?? "")
                    if let result = model.serviceResults[service.id] {
                        if let code = result.code {
                            LabeledContent("HTTPS", value: "HTTP " + String(code))
                        }
                        if let reason = result.failure { LabeledContent(hubText("失败原因", "Failure"), value: hubFailure(reason)) }
                        LabeledContent(hubText("请求耗时", "Request time"), value: metric(result.milliseconds))
                        LabeledContent("DNS", value: metric(result.dns))
                        LabeledContent("TCP", value: metric(result.tcp))
                        LabeledContent("TLS", value: metric(result.tls))
                        LabeledContent(hubText("检测时间", "Checked"), value: result.date.formatted(date: .abbreviated, time: .standard))
                    }
                    Button(hubText("检测此服务", "Check this service")) { model.checkServices([service]) }.disabled(model.busy)
                }
            }
        }
        .navigationTitle(hubText("AI 与服务检测", "AI and service checks"))
        .modifier(HubFeedback(model: model))
    }

    private func metric(_ value: Double?) -> String {
        value.map(hubMilliseconds) ?? hubText("无可用计时", "No timing available")
    }
}

struct NetworkHubIPView: View {
    let model: NetworkHubModel

    var body: some View {
        List {
            Section(hubText("公网出口", "Public egress")) {
                Text(hubText("查询会向 ipify.org 与 ipinfo.io 发送请求，对方可以看到此次请求的出口 IP。", "Checking sends requests to ipify.org and ipinfo.io. These providers can see the request’s egress IP."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("查询 IPv4 和 IPv6", "Check IPv4 and IPv6"), systemImage: "globe") { model.checkIP() }
                    .disabled(model.busy)
                LabeledContent("IPv4", value: model.publicIPv4?.address ?? unknown).privacySensitive()
                LabeledContent("IPv6", value: model.publicIPv6?.address ?? unknown).privacySensitive()
                LabeledContent(hubText("国家或地区", "Country or region"), value: model.publicIPv4?.region ?? unknown)
                LabeledContent("ASN", value: model.publicIPv4?.asn ?? unknown)
                LabeledContent(hubText("网络组织", "Network organization"), value: model.publicIPv4?.network ?? unknown)
                if let time = model.ipCheckedAt {
                    LabeledContent(hubText("检测时间", "Checked"), value: time.formatted(date: .abbreviated, time: .standard))
                }
            }
            Section(hubText("本次会话的网络变化", "Network changes this session")) {
                ForEach(Array(model.pathChanges.enumerated()), id: \.offset) { _, change in Text(change) }
            }
        }
        .navigationTitle(hubText("公网 IP 与网络", "Public IP and network"))
        .modifier(HubFeedback(model: model))
    }

    private var unknown: String { hubText("未知", "Unknown") }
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
    @State private var picker = false
    @State private var confirmsClear = false
    @State private var confirmsRestore = false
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
                Button(hubText("恢复备份", "Restore backup"), systemImage: "arrow.clockwise") { confirmsRestore = true }
                    .disabled(model.busy || recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section(hubText("本地隐私", "Local privacy")) {
                Text(hubText("节点、订阅地址与测速历史使用本地 AES-GCM 加密。设备钥匙串保存加密密钥。日志只保存事件类型、计数和时间。", "AES-GCM encrypts nodes, subscription URLs and measurement history locally. The device Keychain holds the encryption key. Activity stores event types, counts and times."))
                Button(hubText("清除全部网络中心数据", "Erase all Network Hub data"), role: .destructive) { confirmsClear = true }
                    .disabled(model.busy)
            }
        }
        .navigationTitle(hubText("备份与隐私", "Backup and privacy"))
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data]) { result in
            if let url = try? result.get() {
                model.restoreBackup(url, recoveryKey: recoveryKey.trimmingCharacters(in: .whitespacesAndNewlines))
                recoveryKey = ""
            }
        }
        .confirmationDialog(hubText("恢复备份将替换当前网络中心数据。", "Restoring replaces current Network Hub data."), isPresented: $confirmsRestore) {
            Button(hubText("选择备份文件", "Choose backup file")) { picker = true }
        }
        .confirmationDialog(hubText("永久清除网络中心数据？", "Permanently erase Network Hub data?"), isPresented: $confirmsClear) {
            Button(hubText("永久清除", "Erase permanently"), role: .destructive) { model.clearLibrary() }
        }
        .modifier(HubExportSheet(model: model))
        .modifier(HubFeedback(model: model))
    }
}

func hubMilliseconds(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...1))) + " ms"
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
