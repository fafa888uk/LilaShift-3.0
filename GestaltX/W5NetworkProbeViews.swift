// SPDX-License-Identifier: GPL-3.0-only
// W5 network probe card (LilaShift 5.0.0, Wave 1: ip-tools) —
// SwiftUI display for the probe engine in W5NetworkProbe.swift:
// ping with a live RTT chart, traceroute, and egress ASN / BGP
// information from RIPEstat.
//
// The card only shows measured values. Timeouts are shown as
// timeouts (a "×" slot in the chart, never a bar), statistics
// are dashes when no reply arrived, and the ASN section states
// its online/offline state up front: offline it shows only the
// local ping/traceroute results. No full BGP AS-path map is
// built here — that is ip-tools' BGPFeature scope and is out of
// scope for this card; the egress ASN and its announced prefix
// are the honest, checkable subset.
//
// Wiring note: this card is not referenced by ContentView or
// FeatureCatalog yet. `W5Registration.swift` carries the
// directory metadata; the coordinator wires it in.
import SwiftUI
import Combine
import Network

/// An NWPath carries estimates and a changing list of *available* interfaces. Only
/// a change to the transport in use should invalidate a measurement. Gateways are
/// compared locally as an unordered set; their values are never displayed or logged.
struct W5ProbeRoute: Equatable, Sendable {
    enum Link: Equatable, Sendable { case offline, wifi, cellular, wired, other }
    let link: Link
    let tunnel: Bool
    let ipv4: Bool
    let ipv6: Bool
    let gateways: Set<NWEndpoint>

    init(link: Link, tunnel: Bool = false, ipv4: Bool = true, ipv6: Bool = true,
         gateways: Set<NWEndpoint> = []) {
        self.link = link
        self.tunnel = link != .offline && tunnel
        self.ipv4 = link != .offline && ipv4
        self.ipv6 = link != .offline && ipv6
        self.gateways = link == .offline ? [] : gateways
    }

    init(_ path: Network.NWPath) {
        let link: Link
        if path.status != .satisfied { link = .offline }
        else if path.usesInterfaceType(.wiredEthernet) { link = .wired }
        else if path.usesInterfaceType(.wifi) { link = .wifi }
        else if path.usesInterfaceType(.cellular) { link = .cellular }
        else { link = .other }
        self.init(link: link, tunnel: path.usesInterfaceType(.other), ipv4: path.supportsIPv4,
                  ipv6: path.supportsIPv6, gateways: Set(path.gateways))
    }

    var title: String {
        switch link {
        case .offline: return LilaCopy.localized("暂无可用路径", "No available path")
        case .wifi: return "Wi-Fi"
        case .cellular: return LilaCopy.localized("蜂窝网络", "Cellular")
        case .wired: return LilaCopy.localized("有线网络", "Ethernet")
        case .other: return LilaCopy.localized("其他网络路径", "Other network path")
        }
    }
}

struct W5ProbePath: Equatable, Sendable {
    let route: W5ProbeRoute
    var constrained = false
    var expensive = false
}

struct W5PathGate {
    struct Reading: Equatable {
        var path: W5ProbePath?
        var revision: UInt = 0
    }
    private(set) var reading = Reading()
    private(set) var pending: W5ProbePath?
    private(set) var token: UUID?

    /// Repeated callbacks must not keep extending a pending transition. A→B→A
    /// before the settling period is a transient observation, not a user stop.
    mutating func observe(_ path: W5ProbePath) {
        if let previous = reading.path?.route, previous != path.route {
            if pending?.route != path.route { token = UUID() }
            pending = path
        } else {
            pending = nil
            token = nil
            reading.path = path
        }
    }

    mutating func confirm(_ id: UUID) {
        guard token == id, let pending else { return }
        reading = Reading(path: pending, revision: reading.revision &+ 1)
        self.pending = nil
        token = nil
    }
}

@MainActor
final class W5ReachabilityMonitor: ObservableObject {
    @Published private var current = W5PathGate.Reading()
    private var gate = W5PathGate()
    private var monitor: NWPathMonitor?
    private var settle: Task<Void, Never>?
    private let queue = DispatchQueue(label: "com.lilashift.w5-reachability")

    var isOnline: Bool { current.path.map { $0.route.link != .offline } ?? false }
    var hasChecked: Bool { current.path != nil }
    var pathRevision: UInt { current.revision }
    var interfaceName: String { current.path?.route.title ?? "—" }
    var constrained: Bool { current.path?.constrained ?? false }
    var permitsRetry: Bool { isOnline && !constrained && current.path?.expensive == false }

    func start() {
        guard monitor == nil else { return }
        let created = NWPathMonitor()
        created.pathUpdateHandler = { [weak self, weak created] path in
            let value = W5ProbePath(route: W5ProbeRoute(path), constrained: path.isConstrained, expensive: path.isExpensive)
            DispatchQueue.main.async { [weak self, weak created] in
                guard let self, let created, self.monitor === created else { return }
                self.observe(value)
            }
        }
        monitor = created
        created.start(queue: queue)
    }

    private func observe(_ path: W5ProbePath) {
        let previousToken = gate.token
        gate.observe(path)
        if current != gate.reading { current = gate.reading }
        guard gate.token != previousToken else { return }
        settle?.cancel()
        settle = nil
        guard let token = gate.token else { return }
        settle = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            guard let self, self.gate.token == token, self.monitor != nil else { return }
            self.gate.confirm(token)
            self.current = self.gate.reading
            self.settle = nil
        }
    }

    func stop() {
        settle?.cancel()
        settle = nil
        monitor?.cancel()
        monitor = nil
        gate = W5PathGate()
        if current != gate.reading { current = gate.reading }
    }
}

struct W5TraceHopRow: Identifiable {
    let ttl: Int
    var results: [Int: W5ProbeResult]

    var id: Int { ttl }

    /// The address of the first answering probe, or `nil` when
    /// every probe timed out.
    var address: W5IPAddress? {
        results.values.compactMap(\.address).first
    }

    var reachedDestination: Bool {
        results.values.contains { $0.reachedDestination }
    }
}

enum W5PingRetry {
    static func allows(target: String, running: Bool, alreadyRetried: Bool, permitsRetry: Bool) -> Bool {
        // Never replay a custom or LAN target on a different network.
        running && !alreadyRetried && permitsRetry && target == "1.1.1.1"
    }
}

/// A cancelled run must not publish results or clear the busy state of a newer run.
struct ProbeRunTicket {
    private var current: UUID?
    var isRunning: Bool { current != nil }

    mutating func begin() -> UUID {
        let id = UUID()
        current = id
        return id
    }

    func accepts(_ id: UUID) -> Bool { current == id }

    @discardableResult mutating func finish(_ id: UUID) -> Bool {
        guard accepts(id) else { return false }
        current = nil
        return true
    }

    mutating func cancel() { current = nil }
}

/// The network probe card: ping, traceroute and egress ASN/BGP.
struct NetworkProbeCard: View {
    @StateObject private var reachability = W5ReachabilityMonitor()
    @Environment(\.scenePhase) private var scenePhase

    @State private var pingTarget = "1.1.1.1"
    @State private var pingCount = 4
    @State private var pingSamples: [W5PingSample] = []
    @State private var pingError: String?
    @State private var pingRun = ProbeRunTicket()
    @State private var pingCancelled = false
    @State private var routeNotice = false
    @State private var retriedDefault = false
    private var pingRunning: Bool { pingRun.isRunning }
    @State private var pingTask: Task<Void, Never>?

    @State private var traceTarget = "1.1.1.1"
    @State private var traceHops: [W5TraceHopRow] = []
    @State private var traceCompletion: W5TraceCompletion?
    @State private var traceError: String?
    @State private var traceRun = ProbeRunTicket()
    @State private var traceCancelled = false
    private var traceRunning: Bool { traceRun.isRunning }
    @State private var traceTask: Task<Void, Never>?

    @State private var egressInfo: W5EgressInfo?
    @State private var egressError: String?
    @State private var egressRun = ProbeRunTicket()
    @State private var egressCancelled = false
    private var egressLoading: Bool { egressRun.isRunning }
    @State private var egressTask: Task<Void, Never>?

    private var pingStatistics: W5PingStatistics {
        W5PingStatistics(samples: pingSamples.sorted { $0.sequence < $1.sequence })
    }

    private var quality: W5LinkQuality? {
        guard !pingRunning, !pingCancelled, pingError == nil else { return nil }
        return W5LinkQuality(samples: pingSamples, expected: pingCount)
    }

    private var headline: String {
        if !reachability.hasChecked { return LilaCopy.localized("读取网络路径…", "Reading network path…") }
        if !reachability.isOnline { return LilaCopy.localized("等待网络", "Waiting for network") }
        if pingRunning { return "\(pingSamples.count) / \(pingCount)" }
        if let quality { return "\(quality.score) / 100" }
        if routeNotice { return LilaCopy.localized("网络已切换", "Network switched") }
        if pingCancelled { return LilaCopy.localized("检测已停止", "Test stopped") }
        if pingError != nil || !pingSamples.isEmpty { return LilaCopy.localized("样本不足", "Insufficient data") }
        return LilaCopy.localized("网络已接入", "Network available")
    }

    private var guidance: String {
        if !reachability.hasChecked || !reachability.isOnline {
            return LilaCopy.localized("检查 Wi-Fi 或蜂窝数据，再测量实际连接。", "Check Wi-Fi or cellular service, then measure the connection.")
        }
        if pingRunning && retriedDefault {
            return LilaCopy.localized("连接已稳定，正在新路径上重新测量。", "Connection settled. Retesting on the new path.")
        }
        if pingRunning { return LilaCopy.localized("正在测量往返延迟与回包率。", "Measuring round trips and replies.") }
        if routeNotice { return LilaCopy.localized("已清除上一网络的结果，点「开始」重新测量。", "Old results cleared. Start a new measurement.") }
        if pingCancelled { return LilaCopy.localized("你已停止测量。点「开始」即可复测。", "You stopped the test. Tap Start to retry.") }
        if let quality {
            let target = String(pingTarget.prefix(64))
            let summary: String
            if quality.replyScore < 100 { summary = LilaCopy.localized("有未回包，建议增加次数复测", "Missing replies. Repeat with more samples") }
            else if quality.score >= 85 { summary = LilaCopy.localized("响应平稳", "Steady replies") }
            else if quality.stabilityScore < quality.latencyScore { summary = LilaCopy.localized("延迟波动较大", "Variable latency") }
            else { summary = LilaCopy.localized("往返延迟较高", "High round-trip time") }
            return summary + " · " + target
        }
        return LilaCopy.localized("接入不等于互联网畅通。点下方「开始」测量到目标的连接质量。", "A path is not proof of internet access. Tap Start to measure quality to this host.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let detail = reachability.constrained
                ? LilaCopy.localized("低数据模式 · ", "Low Data Mode · ") + guidance : guidance
            LilaSignatureBanner(title: LilaCopy.localized("连接质量", "Link quality") + " · " + reachability.interfaceName,
                                value: headline, detail: detail, symbol: "waveform.path.ecg")
            LilaGlassCard { pingSection }
            LilaGlassCard {
                NetworkEnvironmentSection()
                    .environment(\.lilaProbePathRevision, reachability.pathRevision)
                    .environment(\.lilaProbeOffline, reachability.hasChecked && !reachability.isOnline)
            }
            LilaGlassCard { traceSection }
            LilaGlassCard { egressSection }
            DisclosureGroup(LilaCopy.localized("测量范围与权限", "Measurement scope and permissions")) {
                honestyNote.padding(.top, 8)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 20)
        }
        .onChange(of: pingTarget) { _, _ in resetPing() }
        .onChange(of: pingCount) { _, _ in resetPing() }
        .onChange(of: traceTarget) { _, _ in
            stopTrace()
            traceCancelled = false
            traceError = nil
            traceHops = []
            traceCompletion = nil
        }
        .onAppear { reachability.start() }
        .onDisappear {
            invalidatePathResults()
            reachability.stop()
        }
        .onChange(of: reachability.pathRevision) { _, _ in
            // Inactive is not offline: a real change behind a system sheet
            // still invalidates old results. Only a visible page may retry.
            guard reachability.hasChecked else { return }
            let hadPing = pingRunning || !pingSamples.isEmpty || pingError != nil
            let retry = W5PingRetry.allows(target: pingTarget, running: pingRunning,
                                          alreadyRetried: retriedDefault, permitsRetry: scenePhase == .active && reachability.permitsRetry)
            FeatureReadings.shared.clear("page.networkProbe")
            invalidatePathResults()
            if retry {
                startPing(retrying: true)
            } else {
                routeNotice = hadPing
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { FeatureReadings.shared.clear("page.networkProbe"); invalidatePathResults() }
        }
    }

    // MARK: - Ping

    private var pingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LilaCopy.localized("快速测量 · Ping", "Quick measurement · Ping"))
                .font(.headline)
                .foregroundStyle(.primary)
            HStack(spacing: 8) {
                TextField(L("Host or IP address"), text: $pingTarget)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .disabled(pingRunning)
                    .submitLabel(.go)
                    .onSubmit { if !pingRunning && !pingTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { startPing() } }
                if pingRunning {
                    Button(L("Stop")) { stopPing() }
                        .font(.subheadline)
                } else {
                    Button(L("Start")) { startPing() }
                        .font(.subheadline)
                        .buttonStyle(.borderedProminent)
                        .disabled(pingTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Picker(L("Count"), selection: $pingCount) {
                Text("4").tag(4)
                Text("10").tag(10)
                Text("20").tag(20)
            }
            .pickerStyle(.segmented)
            .disabled(pingRunning)
            if let quality { qualityDetail(quality) }
            if pingRunning {
                ProgressView(value: Double(pingSamples.count), total: Double(pingCount))
                    .accessibilityLabel(LilaCopy.localized("收到测量结果", "Measurements received"))
            }
            if !pingSamples.isEmpty {
                W5RTTChartView(samples: pingSamples.sorted { $0.sequence < $1.sequence })
                if quality == nil && !pingRunning && !pingCancelled {
                    Text(LilaCopy.localized("完整测量需至少 3 个有效回复且没有发送错误。目标可能限制 ICMP，请换目标复测。", "A score needs at least three replies and no send errors. The target may restrict ICMP; try another host."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                DisclosureGroup(LilaCopy.localized("测量明细", "Measurements")) {
                    pingStatisticsGrid.padding(.vertical, 8)
                    ForEach(pingSamples.sorted { $0.sequence < $1.sequence }) { sample in
                        pingSampleRow(sample)
                    }
                }
                .padding(.top, 6)
            } else if pingRunning {
                Text(L("Waiting for replies…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if pingCancelled {
                Text(AL("Probe cancelled")).font(.caption).foregroundStyle(.secondary)
            }
            if let pingError {
                Text(pingError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func qualityDetail(_ quality: W5LinkQuality) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            qualityRow(LilaCopy.localized("中位延迟", "Median RTT"), quality.latencyScore,
                       String(format: "%.1f ms", quality.medianMS))
            qualityRow(L("Jitter"), quality.stabilityScore, String(format: "%.1f ms", quality.jitterMS))
            qualityRow(LilaCopy.localized("回包率", "Replies"), quality.replyScore, "\(quality.replyScore)%")
            DisclosureGroup(LilaCopy.localized("质量分怎么算？", "How is quality scored?")) {
                Text(LilaCopy.localized(
                    "质量分越高越好，仅代表本次目标。中位延迟 30 ms 内满分，之后每 3 ms 扣 1 分。按发送顺序计算有效回复的相邻延迟差均值，5 ms 内满分，之后每 1 ms 扣 2 分，最低 0 分。两项按 6:4 加权，再乘回包率。小样本仅供参考，不代表带宽或安全性。",
                    "Higher is better for this target only. Median RTT starts at 100 and loses one point per 3 ms above 30 ms. Mean absolute changes between replies in send order lose two points per ms above 5 ms, down to zero. We weight these 60:40 and multiply by reply rate. Small samples do not measure bandwidth or security."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 4)
            }.font(.subheadline)
        }.padding(.top, 12)
    }

    private func qualityRow(_ title: String, _ points: Int, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: value).font(.subheadline.monospacedDigit())
            ProgressView(value: Double(points), total: 100)
                .tint(points >= 80 ? LilaColors.brand : Color.orange)
                .accessibilityHidden(true)
        }.accessibilityElement(children: .combine)
    }

    private var pingStatisticsGrid: some View {
        let statistics = pingStatistics
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                pingStat(label: L("Min"), value: statistics.min)
                pingStat(label: L("Avg"), value: statistics.avg)
                pingStat(label: L("Max"), value: statistics.max)
            }
            HStack(spacing: 8) {
                pingStat(label: L("Jitter"), value: statistics.jitter)
                Text(L("Received") + ": \(statistics.received)/\(statistics.sent)")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Text(L("Loss") + ": \(Int((statistics.lossFraction * 100).rounded()))%")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            if statistics.received == 0, statistics.sent > 0 {
                Text(L("No replies received: no latency can be reported."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func pingStat(label: String, value: TimeInterval?) -> some View {
        HStack(spacing: 4) {
            Text(label + ":")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value.map { W5NetworkProbeFormatting.milliseconds($0) } ?? "—")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func pingSampleRow(_ sample: W5PingSample) -> some View {
        HStack(spacing: 8) {
            Text("#\(sample.sequence + 1)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
            switch sample.outcome {
            case let .reply(rtt, bytes, ttl, from):
                Text(W5NetworkProbeFormatting.milliseconds(rtt))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("\(bytes) " + L("bytes"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let ttl {
                    Text("ttl=\(ttl)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(from.description)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            case .timeout:
                Text(L("Timeout"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case let .unreachable(code, from):
                Text(L("Unreachable") + " (\(code))")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                Text(from.description)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            case let .error(error):
                Text(error.localizedDescription)
                    .font(.subheadline)
                    .foregroundStyle(.red)
            }
        }
    }

    private func resetPing() {
        stopPing()
        pingSamples = []
        pingError = nil
        pingCancelled = false
        routeNotice = false
        retriedDefault = false
    }

    private func startPing(retrying: Bool = false) {
        FeatureReadings.shared.clear("page.networkProbe")
        resetPing()
        retriedDefault = retrying
        let ticket = pingRun.begin()
        let host = pingTarget
        let count = pingCount
        pingTask = Task {
            defer { if pingRun.finish(ticket) { pingTask = nil } }
            do {
                let target = try await AsyncWorkDeadline.run(seconds: 6) {
                    try W5TargetResolver.resolveFirst(host: host)
                }
                try Task.checkCancellation()
                guard pingRun.accepts(ticket) else { return }
                let options = W5PingOptions(count: count, interval: 1.0, timeout: 2.0, payloadSize: 56)
                for try await sample in W5Pinger().ping(target, options: options) {
                    guard !Task.isCancelled, pingRun.accepts(ticket) else { return }
                    pingSamples.append(sample)
                }
                if !Task.isCancelled, pingRun.accepts(ticket), let result = W5LinkQuality(samples: pingSamples, expected: count) {
                    let title = LilaCopy.localized("上次连接质量 \(result.score)/100", "Last link score \(result.score)/100")
                    FeatureReadings.shared.record("page.networkProbe", title, result.score >= 80 ? .enabled : .needsVerification, seconds: 90)
                }
            } catch {
                guard !Task.isCancelled, pingRun.accepts(ticket) else { return }
                pingError = error.localizedDescription
            }
        }
    }

    private func stopPing() {
        if pingRun.isRunning { pingCancelled = true }
        pingRun.cancel()
        pingTask?.cancel()
        pingTask = nil
    }

    // MARK: - Traceroute

    private var traceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Traceroute"))
                .font(.headline)
                .foregroundStyle(.primary)
            HStack(spacing: 8) {
                TextField(L("Host or IP address"), text: $traceTarget)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .disabled(traceRunning)
                if traceRunning {
                    Button(L("Stop")) { stopTrace() }
                        .font(.subheadline)
                } else {
                    Button(L("Start")) { startTrace() }
                        .font(.subheadline)
                        .disabled(traceTarget.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            ForEach(traceHops) { hop in
                traceHopRow(hop)
            }
            if let traceCompletion {
                Text(traceCompletionSummary(traceCompletion))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            } else if traceRunning, traceHops.isEmpty {
                Text(L("Waiting for hops…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if traceCancelled {
                Text(AL("Probe cancelled")).font(.caption).foregroundStyle(.secondary)
            }
            if let traceError {
                Text(traceError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func traceHopRow(_ hop: W5TraceHopRow) -> some View {
        HStack(spacing: 8) {
            Text("\(hop.ttl)")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
            Text(hop.address?.description ?? "*")
                .font(.caption.monospaced())
                .foregroundStyle(.primary)
            ForEach(0..<3, id: \.self) { index in
                if let result = hop.results[index] {
                    if let rtt = result.rtt {
                        Text(W5NetworkProbeFormatting.milliseconds(rtt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("*")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if hop.reachedDestination {
                Text(L("Destination"))
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
    }

    private func traceCompletionSummary(_ completion: W5TraceCompletion) -> String {
        switch completion {
        case .reachedDestination(let hops):
            return L("Reached the destination in") + " \(hops) " + L("hops.")
        case .unreachable(let hop, let code):
            return L("Destination unreachable at hop") + " \(hop)" + " (\(code))."
        case .maxHopsExceeded:
            return L("Maximum hops reached without arriving at the destination.")
        }
    }

    private func startTrace() {
        stopTrace()
        traceHops = []
        traceCompletion = nil
        traceError = nil
        traceCancelled = false
        let ticket = traceRun.begin()
        let host = traceTarget
        traceTask = Task {
            defer { if traceRun.finish(ticket) { traceTask = nil } }
            do {
                let target = try await AsyncWorkDeadline.run(seconds: 6) {
                    try W5TargetResolver.resolveFirst(host: host)
                }
                try Task.checkCancellation()
                guard traceRun.accepts(ticket) else { return }
                let options = W5TraceOptions(maxHops: 30, probesPerHop: 3, timeout: 2.0)
                for try await event in W5Tracer().trace(target, options: options) {
                    guard !Task.isCancelled, traceRun.accepts(ticket) else { return }
                    switch event {
                    case let .probe(ttl, index, result):
                        if let rowIndex = traceHops.firstIndex(where: { $0.ttl == ttl }) {
                            traceHops[rowIndex].results[index] = result
                        } else {
                            traceHops.append(W5TraceHopRow(ttl: ttl, results: [index: result]))
                        }
                    case .hopFinished:
                        break
                    case let .finished(completion):
                        traceCompletion = completion
                    }
                }
            } catch {
                guard !Task.isCancelled, traceRun.accepts(ticket) else { return }
                traceError = error.localizedDescription
            }
        }
    }

    private func stopTrace() {
        if traceRun.isRunning { traceCancelled = true }
        traceRun.cancel()
        traceTask?.cancel()
        traceTask = nil
    }

    // MARK: - Egress ASN / BGP

    private var egressSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(L("Egress ASN / BGP"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text(egressOnlineLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(reachability.isOnline ? .green : .secondary)
            }
            Text(L("Your public IP and the network (ASN) that announces it, from RIPEstat. Online only."))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button(egressLoading ? L("Stop") : L("Look Up Egress Info")) {
                    if egressLoading { stopEgress() } else { fetchEgress() }
                }
                .font(.subheadline)
                .disabled(!egressLoading && reachability.hasChecked && !reachability.isOnline)
                if egressLoading { ProgressView().controlSize(.small) }
                if let info = egressInfo {
                    Text(L("Updated") + ": " + info.fetchedAt.formatted(date: .omitted, time: .standard))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if reachability.hasChecked, !reachability.isOnline {
                Text(L("Offline: only local ping and traceroute results are shown."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let info = egressInfo {
                egressRow(label: L("Public IP"), value: info.publicIP, monospaced: true)
                if let prefix = info.prefix {
                    egressRow(label: L("Announced Prefix"), value: prefix, monospaced: true)
                }
                if info.origins.isEmpty {
                    Text(LilaCopy.localized("已收到 HTTPS 出口响应，ASN 暂未确认。", "HTTPS egress responded. ASN not yet confirmed."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(info.origins, id: \.asn) { origin in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text("AS\(origin.asn)")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(origin.holder ?? L("Holder unknown"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            if let announced = origin.announced {
                                Text(announced ? L("Announced in BGP") : L("Not announced in BGP"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if !egressLoading, !egressCancelled, egressError == nil {
                Text(L("No egress information yet."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if egressCancelled {
                Text(AL("Probe cancelled")).font(.caption).foregroundStyle(.secondary)
            }
            if let egressError {
                Text(egressError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var egressOnlineLabel: String {
        guard reachability.hasChecked else { return L("Checking…") }
        return reachability.isOnline ? LilaCopy.localized("已接入", "Path available") : L("Offline")
    }

    private func egressRow(label: String, value: String, monospaced: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label + ":")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .subheadline.monospaced() : .subheadline)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
    }

    private func fetchEgress() {
        stopEgress()
        egressInfo = nil
        egressError = nil
        egressCancelled = false
        let ticket = egressRun.begin()
        egressTask = Task {
            defer { if egressRun.finish(ticket) { egressTask = nil } }
            do {
                let info = try await W5DiagnosticEgress.read()
                guard !Task.isCancelled, egressRun.accepts(ticket) else { return }
                egressInfo = info
            } catch {
                guard !Task.isCancelled, egressRun.accepts(ticket) else { return }
                egressError = error.localizedDescription
            }
        }
    }

    private func stopEgress() {
        if egressRun.isRunning { egressCancelled = true }
        egressRun.cancel()
        egressTask?.cancel()
        egressTask = nil
    }

    private func invalidatePathResults() {
        stopProbes()
        routeNotice = false
        pingCancelled = false
        traceCancelled = false
        egressCancelled = false
        // Keep the chosen targets and counts, not results from a different
        // network. A new path never silently starts a user-initiated probe.
        pingSamples = []
        traceHops = []
        traceCompletion = nil
        egressInfo = nil
        pingError = nil
        traceError = nil
        egressError = nil
    }

    private func stopProbes() {
        stopPing()
        stopTrace()
        stopEgress()
    }

    // MARK: - Honesty note

    private var honestyNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Unprivileged ICMP needs no entitlement, but whether the iOS sandbox allows it on this iOS version must be verified on a real device. Timeouts and failures are shown as-is."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(L("Pinging a LAN address may ask for local-network permission. A full BGP AS-path map is not part of this card."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - RTT chart

/// A bar chart of ping round-trip times. One bar per reply,
/// scaled to the largest reply in the run; a timeout is a "×"
/// slot with no bar, so a lost probe can never be mistaken for
/// a fast one. The chart shows at most the latest 50 samples.
struct W5RTTChartView: View {
    let samples: [W5PingSample]

    private var shown: [W5PingSample] { Array(samples.suffix(50)) }

    private var maxRTT: TimeInterval {
        shown.compactMap(\.rtt).max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(shown) { sample in
                    if let rtt = sample.rtt {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(rttColor(rtt))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(4, CGFloat(rtt / max(maxRTT, 0.000001)) * 64))
                    } else {
                        Text("×")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .frame(height: 64, alignment: .bottom)
                    }
                }
            }
            .frame(height: 64)
            HStack(spacing: 8) {
                Text(L("RTT chart"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if maxRTT > 0 {
                    Text(L("Max") + ": " + W5NetworkProbeFormatting.milliseconds(maxRTT))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(LilaCopy.localized("× 未回包", "× No reply"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func rttColor(_ rtt: TimeInterval) -> Color {
        if rtt < 0.05 { return .green }
        if rtt < 0.15 { return .orange }
        return .red
    }
}

// MARK: - Formatting

/// Shared number formatting for the probe card. Kept in one
/// place so the statistics grid, sample rows and chart agree.
enum W5NetworkProbeFormatting {
    /// Seconds as milliseconds with one decimal, e.g. "12.3 ms".
    static func milliseconds(_ seconds: TimeInterval) -> String {
        String(format: "%.1f ms", seconds * 1000)
    }
}
