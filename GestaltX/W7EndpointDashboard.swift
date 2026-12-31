// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@MainActor
struct W7EndpointDashboard: View {
    @StateObject private var path = W5ReachabilityMonitor()
    @Environment(\.scenePhase) private var scenePhase
    @State private var ticket = ProbeRunTicket()
    @State private var snapshot = W7ProbeSnapshot()
    @State private var task: Task<Void, Never>?
    @State private var changed = false
    @State private var stopped = false
    @State private var revealAddresses = false
    @State private var onlyOutstanding = false
    @State private var measuredAt: Date?
    private let jobs = W7Endpoint.jobs
    private var running: Bool { ticket.isRunning }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LilaSignatureBanner(title: LilaCopy.localized("端点检查", "Endpoint checks") + " · " + path.interfaceName,
                                value: headline, detail: summary, symbol: "network.badge.shield.half.filled")
            controls
            if running || snapshot.completed > 0 {
                lane(LilaCopy.localized("出口观测", "Egress"), "globe",
                     [.egress] + W7EgressProbe.traceHosts.map(W7Endpoint.trace))
                lane("QUIC · UDP 443", "bolt.horizontal", W7EgressProbe.quicHosts.map(W7Endpoint.quic))
                lane(LilaCopy.localized("HTTPS 与证书信任", "HTTPS and trust"), "lock.shield",
                     W7EgressProbe.tlsHosts.map(W7Endpoint.tls))
            }
            DisclosureGroup(LilaCopy.localized("如何判断结果？", "What do these results mean?")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(LilaCopy.localized("出口来自独立 HTTPS 观察点。不同出口可能是 IPv4、IPv6 或分流导致，并非路由跳点。",
                                            "HTTPS observations are not hops. Dual stack and split routes can show different addresses."))
                    Text(LilaCopy.localized("QUIC 超时可能与 UDP 受限或端点状态有关；不等于 HTTPS 故障。可切换网络后重测。",
                                            "QUIC timeouts can be caused by UDP restrictions or an endpoint. They do not establish an HTTPS failure. Test another network."))
                    Text(LilaCopy.localized("TLS 只看系统信任与握手结果。HTTP 4xx 或 5xx 代表收到响应，不保证业务正常。证书名称提示仅供核对。",
                                            "A 4xx or 5xx response can follow a valid TLS handshake. It does not prove service availability. Certificate hints need further review."))
                    Text(L("The probe only measures what this app can reach. It does not read system proxy settings and cannot judge Fake-IP addresses."))
                }
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            }.padding(.horizontal, 8)
        }
        .padding(.bottom, 20)
        .onAppear { path.start() }
        .onChange(of: path.pathRevision) { _, _ in
            guard path.hasChecked else { return }
            changed = running || snapshot.completed > 0
            FeatureReadings.shared.clear("page.egressProbe")
            reset()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { revealAddresses = false }
            if phase == .background {
                FeatureReadings.shared.clear("page.egressProbe")
                changed = false
                reset()
            }
        }
        .onDisappear { reset(); path.stop() }
    }

    private var headline: String {
        if path.hasChecked && !path.isOnline { return LilaCopy.localized("等待网络", "Waiting for network") }
        if changed { return LilaCopy.localized("网络已切换", "Network changed") }
        if stopped { return LilaCopy.localized("已停止", "Stopped") }
        if running { return "\(snapshot.completed) / \(jobs.count)" }
        if snapshot.completed == 0 { return LilaCopy.localized("准备检测", "Ready to check") }
        return LilaCopy.localized("已确认 \(snapshot.confirmed) 项", "\(snapshot.confirmed) confirmed")
    }

    private var summary: String {
        if path.hasChecked && !path.isOnline { return LilaCopy.localized("连接 Wi-Fi 或蜂窝网络后再开始。", "Connect to Wi-Fi or cellular data first.") }
        if changed { return LilaCopy.localized("旧结果已清除，请重新检测。", "Previous results cleared. Run the check again.") }
        if snapshot.completed == 0 && !running {
            return LilaCopy.localized("出口、QUIC 握手与 HTTPS 证书 · 共 \(jobs.count) 项",
                                      "Egress, QUIC handshakes and HTTPS trust · \(jobs.count) checks")
        }
        let review = snapshot.completed - snapshot.confirmed
        let progress = LilaCopy.localized("已确认 \(snapshot.confirmed) · 待核对 \(review) · 未完成 \(jobs.count - snapshot.completed)",
                                          "\(snapshot.confirmed) confirmed · \(review) to review · \(jobs.count - snapshot.completed) unfinished")
        if snapshot.distinctExits > 1 {
            return progress + LilaCopy.localized("。观察到多个出口。", ". Multiple exits observed.")
        }
        return progress
    }

    private var controls: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: 12) {
                if running {
                    ProgressView(value: Double(snapshot.completed), total: Double(jobs.count))
                        .accessibilityLabel(LilaCopy.localized("已完成", "Completed"))
                    Text(LilaCopy.localized("检测中，结果会陆续显示。离开本页即停止。", "Showing results as they arrive. Leaving stops the check."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let measuredAt {
                    LabeledContent(LilaCopy.localized("完成时间", "Finished")) { Text(measuredAt, style: .time) }
                        .font(.subheadline)
                } else if !stopped {
                    Text(LilaCopy.localized("开始后将连接外部服务，对方可看到出口 IP。地址在此页默认隐藏。",
                                            "The services contacted will see your public IP. Addresses are hidden here by default."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    if running { stop() } else { start() }
                } label: {
                    Label(running ? L("Stop") : L("Run the probe"), systemImage: running ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!running && path.hasChecked && !path.isOnline)
                .accessibilityIdentifier("endpoint-run")
                if snapshot.completed > 0 {
                    Toggle(LilaCopy.localized("显示出口地址", "Show addresses"), isOn: $revealAddresses)
                    if !running && !snapshot.pendingOrUnconfirmed.isEmpty {
                        Toggle(LilaCopy.localized("只看待核对与未完成项", "Only items to review or finish"), isOn: $onlyOutstanding)
                    }
                }
            }.font(.subheadline)
        }
    }

    @ViewBuilder private func lane(_ title: String, _ icon: String, _ endpoints: [W7Endpoint]) -> some View {
        let shown = endpoints.filter { !onlyOutstanding || snapshot.observations[$0]?.confirmed != true }
        let good = endpoints.filter { snapshot.observations[$0]?.confirmed == true }.count
        if !shown.isEmpty {
            LilaGlassCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label(title, systemImage: icon).font(.headline)
                        Spacer()
                        Text("\(good)/\(endpoints.count)").font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(LilaColors.brand)
                            .accessibilityLabel(LilaCopy.localized("已确认 \(good)/\(endpoints.count)", "Confirmed \(good) of \(endpoints.count)"))
                    }
                    ForEach(shown, id: \.self) { endpoint in
                        Divider()
                        row(endpoint)
                    }
                }
            }
        }
    }

    private func row(_ endpoint: W7Endpoint) -> some View {
        let result = snapshot.observations[endpoint]
        let ok = result?.confirmed == true
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: result == nil ? "circle.dotted" : (ok ? "checkmark.circle.fill" : "exclamationmark.circle"))
                .foregroundStyle(result == nil ? Color.secondary : (ok ? Color.green : Color.orange))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(name(endpoint)).font(.subheadline.weight(.medium))
                if let result {
                    description(result)
                } else {
                    Text(running ? LilaCopy.localized("待返回", "Pending") : LilaCopy.localized("未完成", "Not completed"))
                }
            }
            .font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }

    private func name(_ endpoint: W7Endpoint) -> String {
        switch endpoint {
        case .egress: return L("Egress ASN / BGP")
        case .quic(let host), .tls(let host), .trace(let host): return host
        }
    }

    @ViewBuilder private func description(_ item: W7Observation) -> some View {
        switch item {
        case let .issue(reason): Text(reason)
        case let .egress(value):
            address(value.publicIP)
            if revealAddresses, let prefix = value.prefix { address(prefix) }
            if value.origins.isEmpty { Text(L("No origin ASN reported for this IP.")) }
            ForEach(value.origins, id: \.asn) { origin in
                Text("AS\(String(origin.asn)) · \(origin.holder ?? L("Holder unknown"))")
            }
        case let .trace(result):
            if let ip = result.ip { address(ip) }
            if let country = result.country { Text(country) }
            if let error = result.error { Text(error) }
        case let .quic(result):
            switch result.outcome {
            case .connected:
                Text(L("Connected") + (result.elapsed.map { " · " + W5NetworkProbeFormatting.milliseconds($0) } ?? ""))
            case .timeout: Text(L("Timeout"))
            case .cancelled: Text(AL("Probe cancelled"))
            case .failed(let error): Text(error)
            }
        case let .tls(result):
            tlsDescription(result)
        }
    }

    @ViewBuilder private func tlsDescription(_ result: W7TLSResult) -> some View {
        if result.trusted == false {
            Text(LilaCopy.localized("证书未通过系统信任核验", "System trust check failed"))
        } else if result.possibleMitM {
            Text(LilaCopy.localized("证书名称需核对", "Review certificate name"))
        } else if result.trusted == true {
            Text(LilaCopy.localized("系统信任链通过", "System trust verified"))
        } else {
            Text(LilaCopy.localized("尚未取得证书信任结果", "No trust result"))
        }
        if let status = result.statusCode {
            Text("HTTP \(String(status))" + (result.elapsed.map { " · " + W5NetworkProbeFormatting.milliseconds($0) } ?? ""))
                .monospacedDigit()
        }
        if let leaf = result.certificates.first {
            Text(leaf.subject + " · " + (leaf.issuer ?? L("Unknown"))).font(.caption)
        }
        if let error = result.error { Text(error).foregroundStyle(LilaColors.error) }
    }

    @ViewBuilder private func address(_ value: String) -> some View {
        if revealAddresses { Text(value).monospaced().textSelection(.enabled).privacySensitive() }
        else { Text(LilaCopy.localized("已获取 · 地址已隐藏", "Observed · Address hidden")) }
    }

    private func start() {
        reset()
        changed = false
        FeatureReadings.shared.clear("page.egressProbe")
        let run = ticket.begin()
        task = Task {
            await W7ProbeBatch.run(jobs: jobs, publish: { endpoint, value in
                guard !Task.isCancelled, ticket.accepts(run) else { return }
                snapshot.observations[endpoint] = value
            })
            guard !Task.isCancelled, ticket.finish(run) else { return }
            task = nil
            measuredAt = Date()
            let label = LilaCopy.localized("上次确认 \(snapshot.confirmed)/\(jobs.count)", "Last: \(snapshot.confirmed)/\(jobs.count) confirmed")
            FeatureReadings.shared.record("page.egressProbe", label,
                                          snapshot.confirmed == jobs.count ? .enabled : .needsVerification, seconds: 90)
        }
    }

    private func stop() {
        stopped = running
        ticket.cancel()
        task?.cancel()
        task = nil
    }

    private func reset() {
        stop()
        stopped = false
        snapshot = W7ProbeSnapshot()
        measuredAt = nil
        revealAddresses = false
        onlyOutstanding = false
    }
}
