// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI

struct NetworkHubDNSView: View {
    private struct Measurement {
        let resolver: String
        let question: HubDNSQuestion
        let reply: HubDNSReply
        let milliseconds: Double
        let date: Date
    }

    private struct BenchmarkRow: Identifiable, Sendable {
        let provider: HubTunnelDNSProvider
        let milliseconds: Double?
        var id: String { provider.rawValue }
    }

    let model: NetworkHubModel
    let tunnel: NetworkHubTunnelController

    @State private var resolver: HubTunnelDNSProvider? = .cloudflare
    @State private var custom = ""
    @State private var domain = ""
    @State private var type = HubDNSRecordType.a
    @State private var work: Task<Void, Never>?
    @State private var lastStart: ContinuousClock.Instant?
    @State private var result: Measurement?
    @State private var error: String?
    @State private var leakTask: Task<Void, Never>?
    @State private var assessment: HubDNSLeakCheck.Assessment?
    @State private var benchmarkTask: Task<Void, Never>?
    @State private var benchmark: [BenchmarkRow]?
    @State private var benchmarkAt: Date?
    @State private var appliedProvider: HubTunnelDNSProvider?

    var body: some View {
        Form {
            leakCheckSection
            benchmarkSection
            Section(hubText("DNS over HTTPS", "DNS over HTTPS")) {
                Picker(hubText("服务器", "Resolver"), selection: $resolver) {
                    ForEach(HubTunnelDNSProvider.allCases) { option in
                        Text(option.rawValue).tag(Optional(option))
                    }
                    Text(hubText("自定义", "Custom")).tag(Optional<HubTunnelDNSProvider>.none)
                }
                if resolver == nil {
                    TextField("https://", text: $custom)
                        .textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL).privacySensitive()
                }
                TextField(hubText("域名", "Domain"), text: $domain)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL).privacySensitive()
                Picker(hubText("记录类型", "Record type"), selection: $type) {
                    ForEach(HubDNSRecordType.allCases, id: \.rawValue) { record in Text(record.title).tag(record) }
                }
                Text(hubText("选定的服务会收到域名及当前请求的出口 IP。此操作只发送一次检测请求。", "The chosen resolver receives the domain and this request’s source IP. Each check sends one query."))
                    .font(.footnote).foregroundStyle(LilaColors.muted)
                if work != nil {
                    HStack {
                        ProgressView()
                        Button(hubText("取消", "Cancel")) { work?.cancel() }
                    }
                } else {
                    Button(hubText("查询解析结果", "Query DNS"), systemImage: "magnifyingglass") { query() }
                        .disabled(domain.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(LilaColors.muted) }
            }
            if let result {
                Section(hubText("解析结果", "DNS answer")) {
                    HubFact(result.resolver, result.question.domain).privacySensitive()
                    HubFact(hubText("记录类型", "Record type"), result.question.type.title)
                    LabeledContent(hubText("DNS 响应码", "DNS response code"), value: String(result.reply.code))
                    HubFact(LilaCopy.localized("DNS over HTTPS 请求耗时", "DNS over HTTPS request time"),
                            hubMilliseconds(result.milliseconds))
                    HubFact(hubText("查询时间", "Checked"), result.date.formatted(date: .abbreviated, time: .standard))
                    if result.reply.addresses.isEmpty {
                        Text(LilaCopy.localized("响应未返回此类型的地址。", "No addresses of this type were returned."))
                            .font(.footnote).foregroundStyle(LilaColors.muted)
                    }
                    ForEach(Array(result.reply.addresses.enumerated()), id: \.offset) { _, address in
                        Text(address).font(.body.monospaced()).privacySensitive()
                    }
                }
            }
            Text(hubText("上方查询测试的是独立请求路径；隧道内的实际 DNS 走向请用本页顶部「DNS 防泄漏自检」核对。", "The query above tests an independent request path; for the actual in-tunnel DNS path use the DNS leak self-check at the top of this page."))
                .font(.footnote).foregroundStyle(LilaColors.muted)
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("DNS 解析检测", "DNS resolver checks"))
        .onChange(of: domain) { _, _ in invalidateResult() }
        .onChange(of: resolver) { _, _ in invalidateResult() }
        .onChange(of: custom) { _, _ in invalidateResult() }
        .onChange(of: type) { _, _ in invalidateResult() }
        .onDisappear { work?.cancel(); leakTask?.cancel(); benchmarkTask?.cancel() }
    }

    // MARK: - DNS leak self-check (item 27)

    private var leakCheckSection: some View {
        Section {
            if leakTask != nil {
                HStack {
                    ProgressView()
                    Text(hubText("正在测量公网出口并核对 DNS 配置…", "Measuring the public egress and checking the DNS configuration…"))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button(hubText("取消", "Cancel")) { leakTask?.cancel() }
                }
            } else {
                Button(hubText("开始自检", "Run self-check"), systemImage: "shield.lefthalf.filled") {
                    runLeakCheck()
                }
            }
            if let assessment {
                Label(leakVerdictTitle(assessment.verdict),
                      systemImage: leakVerdictSymbol(assessment.verdict))
                    .font(.headline)
                    .foregroundStyle(leakVerdictColor(assessment.verdict))
                ForEach(leakEvidence(assessment), id: \.self) { line in
                    Text(line).font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
            Text(hubText("自检依据：隧道实时状态、本次连接的 DNS 配置（生成的隧道配置会劫持 53 端口 DNS，代理模式下最终解析器经节点转发）与一次真实公网出口测量。不抓包、不上传数据。",
                         "Evidence: the live tunnel state, this connection's DNS configuration (the generated tunnel configuration hijacks port-53 DNS; in proxy modes the final resolver detours through the node), and one real public-egress measurement. No packet capture, nothing uploaded."))
                .font(.footnote).foregroundStyle(LilaColors.muted)
        } header: {
            Text(hubText("DNS 防泄漏自检", "DNS leak self-check"))
        }
    }

    private func leakVerdictTitle(_ verdict: HubDNSLeakCheck.Verdict) -> String {
        switch verdict {
        case .throughTunnel: hubText("DNS 经隧道", "DNS goes through the tunnel")
        case .suspectedLeak: hubText("疑似泄漏", "Possible leak")
        case .notConnected: hubText("未连接，无法检测", "Not connected — cannot check")
        }
    }

    private func leakVerdictSymbol(_ verdict: HubDNSLeakCheck.Verdict) -> String {
        switch verdict {
        case .throughTunnel: "checkmark.shield"
        case .suspectedLeak: "exclamationmark.shield"
        case .notConnected: "shield.slash"
        }
    }

    private func leakVerdictColor(_ verdict: HubDNSLeakCheck.Verdict) -> Color {
        switch verdict {
        case .throughTunnel: .green
        case .suspectedLeak: .orange
        case .notConnected: .secondary
        }
    }

    private func leakEvidence(_ assessment: HubDNSLeakCheck.Assessment) -> [String] {
        var lines: [String] = []
        lines.append(hubText("隧道状态：\(tunnel.statusText)", "Tunnel state: \(tunnel.statusText)"))
        guard assessment.verdict != .notConnected else { return lines }
        let settings = tunnel.activeSettings ?? tunnel.settings
        if assessment.directModeByDesign {
            lines.append(hubText("当前为全局直连模式：最终解析器按设计走直连加密 DNS，不经过隧道节点。",
                                 "Global-direct mode: the final resolver uses direct encrypted DNS by design and never enters the tunnel."))
        } else {
            lines.append(hubText("最终解析器：\(settings.proxyDNS.rawValue)（加密 DNS，经节点转发）",
                                 "Final resolver: \(settings.proxyDNS.rawValue) (encrypted DNS, detoured through the node)"))
        }
        lines.append(assessment.settingsVerifiedActive
            ? hubText("DNS 配置来自本次正在运行的连接。", "The DNS configuration comes from the connection that is actually up.")
            : hubText("DNS 配置来自已保存的连接设置（应用重启后读回，未逐项核对本次连接）。",
                      "The DNS configuration comes from the saved connection settings (read back after a relaunch, not re-verified against this connection)."))
        if assessment.egressMeasured, let egress = model.publicIPv4?.address {
            lines.append(hubText("公网出口 IPv4：\(egress)", "Public egress IPv4: \(egress)"))
        } else {
            lines.append(hubText("公网出口测量未取得结果，无法确认流量走向。", "The egress measurement returned nothing, so the traffic path cannot be confirmed."))
        }
        if let matches = assessment.egressMatchesNode {
            lines.append(matches
                ? hubText("出口地址与所选节点地址一致。", "The egress address matches the selected node's address.")
                : hubText("出口地址与所选节点地址不一致：流量可能绕过了隧道。", "The egress address differs from the selected node's address: traffic may be bypassing the tunnel."))
        }
        return lines
    }

    private func runLeakCheck() {
        guard leakTask == nil else { return }
        assessment = nil
        let settings = tunnel.activeSettings ?? tunnel.settings
        let verified = tunnel.activeSettings != nil
        guard tunnel.state == .connected else {
            assessment = HubDNSLeakCheck.assess(
                state: tunnel.state, settings: settings,
                settingsVerifiedActive: verified, egressIPv4: nil, nodeHost: nil)
            return
        }
        leakTask = Task { @MainActor in
            defer { leakTask = nil }
            // Fresh egress through the existing probe; a stale
            // pre-check value must not stand in for this run.
            let previous = model.ipCheckedAt
            model.checkIP()
            for _ in 0..<20 {
                if Task.isCancelled { return }
                if let checked = model.ipCheckedAt, checked != previous { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            if Task.isCancelled { return }
            let fresh = model.ipCheckedAt != nil && model.ipCheckedAt != previous && !model.ipTracker.isStale
            let egress = fresh ? model.publicIPv4?.address : nil
            let node = (settings.mode != .direct && !settings.automatic)
                ? model.nodes.first { $0.id == settings.nodeID } : nil
            assessment = HubDNSLeakCheck.assess(
                state: tunnel.state, settings: settings,
                settingsVerifiedActive: verified, egressIPv4: egress, nodeHost: node?.host)
        }
    }

    // MARK: - DNS benchmark and one-tap apply (item 27)

    private var benchmarkSection: some View {
        Section {
            if benchmarkTask != nil {
                HStack {
                    ProgressView()
                    Text(hubText("正在逐个实测各公共 DNS 的 DoH 延迟…", "Measuring each public resolver's DoH latency…"))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                    Button(hubText("取消", "Cancel")) { benchmarkTask?.cancel() }
                }
            } else {
                Button(hubText("测速全部公共 DNS", "Benchmark all public resolvers"), systemImage: "gauge.with.dots.needle.33percent") {
                    runBenchmark()
                }
            }
            if let benchmark {
                ForEach(benchmark) { row in
                    HStack {
                        Text(row.provider.rawValue)
                        Spacer()
                        if let milliseconds = row.milliseconds {
                            Text(hubMilliseconds(milliseconds))
                                .font(.body.monospacedDigit()).foregroundStyle(LilaColors.muted)
                            Button(hubText("应用", "Apply")) { applyBenchmark(row.provider) }
                                .buttonStyle(.borderless)
                                .disabled(appliedProvider == row.provider && tunnel.settings.proxyDNS == row.provider)
                        } else {
                            Text(hubText("无法连接", "Unreachable")).foregroundStyle(.orange)
                        }
                    }
                }
                if let benchmarkAt {
                    Text(hubText("测量时间：\(benchmarkAt.formatted(date: .abbreviated, time: .standard))。每次对每个解析器真实发送一次 DoH 查询（example.com A 记录），对方会看到本次请求的出口 IP。",
                                 "Measured \(benchmarkAt.formatted(date: .abbreviated, time: .standard)). Each resolver receives one real DoH query (example.com, A record); it sees this request's egress IP."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                if let appliedProvider {
                    Text(hubText("已把 \(appliedProvider.rawValue) 设为代理 DNS（已保存的连接设置）。当前连接不会中途变更，下次连接生效。",
                                 "\(appliedProvider.rawValue) is now the proxy DNS in the saved connection settings. A live connection is not changed mid-flight; it applies on the next connect."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
        } header: {
            Text(hubText("DNS 优选", "Resolver benchmark"))
        } footer: {
            Text(hubText("只展示实测结果与一键应用，不自动更改你的配置。", "Results and one-tap apply only — your configuration is never changed automatically."))
        }
    }

    private func runBenchmark() {
        guard benchmarkTask == nil else { return }
        benchmarkTask = Task { @MainActor in
            defer { benchmarkTask = nil }
            guard let question = try? HubDNSQuestion(domain: "example.com", type: .a) else { return }
            var rows: [BenchmarkRow] = []
            await withTaskGroup(of: BenchmarkRow.self) { group in
                for provider in HubTunnelDNSProvider.allCases {
                    group.addTask {
                        guard let endpoint = try? HubSubscriptionParser.subscriptionURL(provider.httpsURL) else {
                            return BenchmarkRow(provider: provider, milliseconds: nil)
                        }
                        let measured = try? await NetworkHubRequests.dnsOverHTTPS(endpoint, question: question)
                        return BenchmarkRow(provider: provider, milliseconds: measured?.milliseconds)
                    }
                }
                for await row in group { rows.append(row) }
            }
            if Task.isCancelled { return }
            rows.sort {
                switch ($0.milliseconds, $1.milliseconds) {
                case let (a?, b?): a < b
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): $0.provider.rawValue < $1.provider.rawValue
                }
            }
            benchmark = rows
            benchmarkAt = Date()
        }
    }

    /// One-tap apply writes only the saved connection settings
    /// through the controller's own remember path — the same store
    /// the tunnel page edits — and never touches a live connection.
    private func applyBenchmark(_ provider: HubTunnelDNSProvider) {
        var updated = tunnel.settings
        updated.proxyDNS = provider
        tunnel.remember(updated)
        appliedProvider = provider
        resolver = provider
    }

    private func invalidateResult() {
        work?.cancel()
        result = nil
        error = nil
    }

    private func query() {
        guard work == nil else { return }
        result = nil
        guard lastStart.map({ $0.duration(to: .now) >= .seconds(2) }) ?? true else {
            error = hubText("请间隔至少 2 秒再检测。", "Wait at least two seconds between queries.")
            return
        }
        let endpoint: URL
        let question: HubDNSQuestion
        do {
            endpoint = try HubSubscriptionParser.subscriptionURL(resolver?.httpsURL ?? custom)
            question = try HubDNSQuestion(domain: domain, type: type)
        } catch {
            self.error = hubText("请输入有效的 HTTPS 地址和域名。", "Enter a valid HTTPS resolver URL and domain.")
            return
        }
        let name = resolver?.rawValue ?? hubText("自定义", "Custom")
        lastStart = .now
        error = nil
        work = Task {
            defer { work = nil }
            do {
                let measurement = try await NetworkHubRequests.dnsOverHTTPS(endpoint, question: question)
                try Task.checkCancellation()
                result = Measurement(resolver: name, question: question, reply: measurement.reply,
                                     milliseconds: measurement.milliseconds, date: Date())
            } catch {
                if !Task.isCancelled {
                    self.error = hubText("解析器返回错误或无法连接。", "The resolver returned an error or could not be reached.")
                }
            }
        }
    }
}
