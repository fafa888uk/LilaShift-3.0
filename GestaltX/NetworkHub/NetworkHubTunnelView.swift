// SPDX-License-Identifier: GPL-3.0-only
import Charts
import NetworkExtension
import NetworkHubCore
import Observation
import SwiftUI

struct HubTrafficSample: Identifiable {
    let id = UUID()
    let date: Date
    let uploadPerSecond: Double
    let downloadPerSecond: Double
}

struct HubProxyMeasurement: Decodable {
    let address: String
    let milliseconds: Double
}

private struct HubPacketTraffic: Decodable {
    let uploaded: UInt64
    let downloaded: UInt64
    let residentMemory: UInt64?
    let routes: HubRouteTraffic?
}

struct HubRouteTraffic: Decodable {
    let directUpload: UInt64
    let directDownload: UInt64
    let proxyUpload: UInt64
    let proxyDownload: UInt64
    let routeMatches: UInt64
}

@MainActor @Observable
final class NetworkHubTunnelController {
    var status: NEVPNStatus = .invalid
    var error: String?
    var busy = false
    var measuring = false
    var measurement: HubProxyMeasurement?
    var hasMeasurementError = false
    var uploaded: UInt64?
    var downloaded: UInt64?
    var residentMemory: UInt64?
    var routeTraffic: HubRouteTraffic?
    var samples: [HubTrafficSample] = []
    var connectedAt: Date?
    private var lastSample: ContinuousClock.Instant?
    private var manager: NETunnelProviderManager?

    static var providerIdentifier: String? {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let extensionURL = plugins.appending(path: "LilaShiftPacketTunnel.appex")
        return Bundle(url: extensionURL)?.bundleIdentifier
    }

    func load() async {
        guard !busy, let identifier = Self.providerIdentifier else { return }
        busy = true
        defer { busy = false }
        do {
            manager = try await NETunnelProviderManager.loadAllFromPreferences().first {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier
            }
            updateStatus()
        } catch {
            self.error = hubText("无法读取 VPN 设置。请检查签名和 VPN 权限。", "VPN settings could not be read. Check the signature and VPN capability.")
        }
    }

    var statusText: String {
        switch status {
        case .invalid: hubText("未配置", "Not configured")
        case .disconnected: hubText("已断开", "Disconnected")
        case .connecting: hubText("连接中", "Connecting")
        case .connected: hubText("已连接", "Connected")
        case .reasserting: hubText("恢复中", "Reconnecting")
        case .disconnecting: hubText("断开中", "Disconnecting")
        @unknown default: hubText("未知", "Unknown")
        }
    }

    func updateStatus() {
        status = manager?.connection.status ?? .invalid
        connectedAt = manager?.connection.connectedDate
        if status != .connected {
            uploaded = nil
            downloaded = nil
            residentMemory = nil
            routeTraffic = nil
            lastSample = nil
            samples = []
            measurement = nil
            hasMeasurementError = false
        }
    }

    func start(
        mode: HubTunnelMode, node: HubNode?, dns: HubTunnelDNS, rules: String,
        filter: HubDNSFilter, automaticNodes: [HubNode], directDNS: HubTunnelDNSProvider, proxyDNS: HubTunnelDNSProvider,
        ruleSources: String
    ) async {
        guard !busy, let identifier = Self.providerIdentifier else { return }
        busy = true
        error = nil
        defer { busy = false }
        let configuration: Data
        do {
            let feeds = mode == .rules ? try await NetworkHubRequests.ruleFeeds(ruleSources) : []
            configuration = try HubTunnelConfiguration.make(
                mode: mode, node: node, dns: dns, customRules: rules, filter: filter,
                automaticNodes: automaticNodes, directResolver: directDNS, proxyResolver: proxyDNS, ruleFeeds: feeds
            )
        }
        catch {
            self.error = (error as? HubTunnelConfigurationError)?.localizedDescription ??
                (error as? HubError)?.localizedDescription ??
                hubText("无法读取规则来源或配置。", "Could not read the rule source or configuration.")
            return
        }

        // Switching nodes while connected: stop the running tunnel and
        // wait for iOS to report it down before starting with the new
        // configuration, instead of forcing a manual disconnect first.
        if let existing = manager, ![NEVPNStatus.disconnected, .invalid].contains(existing.connection.status) {
            existing.connection.stopVPNTunnel()
            for _ in 0..<50 {
                if [NEVPNStatus.disconnected, .invalid].contains(existing.connection.status) { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            updateStatus()
            guard [NEVPNStatus.disconnected, .invalid].contains(existing.connection.status) else {
                error = hubText("旧连接未能及时断开，未切换节点。请先断开后重试。",
                                "The previous connection did not stop in time, so the node was not switched. Disconnect and try again.")
                return
            }
        }

        do {
            let manager = self.manager ?? NETunnelProviderManager()
            let proto = NETunnelProviderProtocol()
            proto.providerBundleIdentifier = identifier
            proto.serverAddress = "LilaShift Network Hub"
            manager.protocolConfiguration = proto
            manager.localizedDescription = "LilaShift Network Hub"
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            guard let session = manager.connection as? NETunnelProviderSession else {
                throw HubError.unavailable
            }
            self.manager = manager
            // Credentials travel in the start message. The system preferences
            // hold only the provider identifier and connection label.
            try session.startTunnel(options: ["LilaShift.configuration": configuration as NSData])
            updateStatus()
        } catch {
            self.error = hubText("iOS 未能启动 VPN。请检查描述文件中获授权的网络扩展权限。",
                                 "iOS could not start the VPN. Check the Network Extension entitlement in the provisioning profiles.")
        }
    }

    func stop() {
        manager?.connection.stopVPNTunnel()
        updateStatus()
    }

    func readTraffic() async {
        guard status == .connected, let sessionStart = connectedAt else { return }
        let data = await message(1)
        guard status == .connected, connectedAt == sessionStart, let data,
              let snapshot = try? JSONDecoder().decode(HubPacketTraffic.self, from: data) else { return }
        let now = ContinuousClock.now
        if let last = lastSample, let uploaded, let downloaded {
            if snapshot.uploaded < uploaded || snapshot.downloaded < downloaded {
                samples = []
            } else {
                let delta = last.duration(to: now).components
                let seconds = Double(delta.seconds) + Double(delta.attoseconds) / 1e18
                if seconds > 0 {
                    samples.append(HubTrafficSample(date: Date(), uploadPerSecond: Double(snapshot.uploaded - uploaded) / seconds,
                                                    downloadPerSecond: Double(snapshot.downloaded - downloaded) / seconds))
                    if samples.count > 60 { samples.removeFirst() }
                }
            }
        }
        uploaded = snapshot.uploaded
        downloaded = snapshot.downloaded
        residentMemory = snapshot.residentMemory
        routeTraffic = snapshot.routes
        lastSample = now
    }
    func runProxyMeasurement() async {
        guard status == .connected, let sessionStart = connectedAt, !measuring else { return }
        measuring = true
        hasMeasurementError = false
        defer { measuring = false }
        guard let data = await message(2), let result = try? JSONDecoder().decode(HubProxyMeasurement.self, from: data),
              result.milliseconds.isFinite, result.milliseconds >= 0 else {
            if status == .connected, connectedAt == sessionStart { hasMeasurementError = true }
            return
        }
        if status == .connected, connectedAt == sessionStart { measurement = result }
    }

    private func message(_ kind: UInt8) async -> Data? {
        guard let session = manager?.connection as? NETunnelProviderSession else { return nil }
        return await withCheckedContinuation { continuation in
            do { try session.sendProviderMessage(Data([kind])) { continuation.resume(returning: $0) } }
            catch { continuation.resume(returning: nil) }
        }
    }

}

enum NetworkHubLocalSettings {
    static let rules = "LilaShift.NetworkHub.CustomRules.v1"
    static let dnsFilterEnabled = "LilaShift.NetworkHub.DNSFilterEnabled"
    static let dnsFilterAllow = "LilaShift.NetworkHub.DNSFilterAllow"
    static let dnsFilterDeny = "LilaShift.NetworkHub.DNSFilterDeny"

    static func eraseRoutingSettings() {
        let defaults = UserDefaults.standard
        for key in [rules, dnsFilterEnabled, dnsFilterAllow, dnsFilterDeny] {
            defaults.removeObject(forKey: key)
        }
    }
}

struct NetworkHubTunnelView: View {
    let model: NetworkHubModel
    @Environment(\.scenePhase) private var scenePhase
    let tunnel: NetworkHubTunnelController
    @State private var mode = HubTunnelMode.rules
    @State private var nodeID: UUID?
    @State private var dns = HubTunnelDNS.https
    @State private var directDNS = HubTunnelDNSProvider.cloudflare
    @State private var proxyDNS = HubTunnelDNSProvider.cloudflare
    @State private var automatic = false
    @State private var candidateIDs: Set<UUID> = []
    @State private var choosingNodes = false
    @State private var ruleSources = ""
    @AppStorage(NetworkHubLocalSettings.rules) private var rules = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterEnabled) private var filterEnabled = false
    @AppStorage(NetworkHubLocalSettings.dnsFilterAllow) private var allow = ""
    @AppStorage(NetworkHubLocalSettings.dnsFilterDeny) private var deny = ""

    var body: some View {
        Form {
            connectionSection
            priorityRulesSection
            filterSection
            trafficSection
            measurementSection
            Text(hubText("VPN 连接需要主应用与隧道扩展都用带 packet-tunnel-provider（Network Extension）权限的证书与描述文件签名，且两者的包名与描述文件一致；免费 Apple ID（Personal Team）没有该权限，无法启动内置 VPN。加密解析器可看到查询域名。用于建立连接的 DNS 查询可能联系 Cloudflare，智能分流使用可识别的域名和地址。",
                         "The VPN requires both the app and the tunnel extension to be signed with a certificate and profiles granting packet-tunnel-provider (Network Extension), with matching bundle identifiers. A free Apple ID (Personal Team) has no such entitlement and cannot start the built-in VPN. The selected resolvers see DNS names, and bootstrap queries can contact Cloudflare. Rules use observable domains and addresses."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .navigationTitle(hubText("VPN 连接", "VPN connection"))
        .sheet(isPresented: $choosingNodes) {
            HubTunnelNodePicker(nodes: model.nodes, multiple: automatic, selected: $nodeID, candidates: $candidateIDs)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await tunnel.readTraffic()
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
            }
        }
    }

    @ViewBuilder private var connectionSection: some View {
        Section(hubText("系统 VPN", "System VPN")) {
            LabeledContent(hubText("状态", "Status"), value: tunnel.statusText)
            if canConnect {
                Picker(hubText("模式", "Mode"), selection: $mode) {
                    Text(hubText("智能分流", "Rules")).tag(HubTunnelMode.rules)
                    Text(hubText("全局代理", "Global proxy")).tag(HubTunnelMode.proxy)
                    Text(hubText("全局直连", "Global direct")).tag(HubTunnelMode.direct)
                }
                Picker(hubText("加密 DNS", "Encrypted DNS"), selection: $dns) {
                    ForEach(HubTunnelDNS.allCases) { transport in Text(transport.label).tag(transport) }
                }
                if mode != .proxy {
                    dnsPicker(hubText("直连 DNS", "Direct DNS"), selection: $directDNS)
                }
                if mode != .direct {
                    dnsPicker(hubText("代理 DNS", "Proxy DNS"), selection: $proxyDNS)
                    Toggle(hubText("自动优选与故障切换", "Automatic selection and failover"), isOn: $automatic)
                    Button(automatic ? hubText("选择候选节点", "Choose candidate nodes") : hubText("选择节点", "Choose a node")) {
                        choosingNodes = true
                    }
                    if automatic {
                        Text(hubText("已选", "Selected") + " \(candidateIDs.count) / 8")
                        Text(hubText("自动模式通过候选代理访问 gstatic.com 做 HTTPS 可达性检测，比较延迟并使用 100 毫秒容差。",
                                     "Automatic mode tests HTTPS reachability through your candidate proxies at gstatic.com. It compares latency with a 100 ms tolerance."))
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let selected = model.nodes.first(where: { $0.id == nodeID }) {
                        Text(selected.displayName).privacySensitive()
                    }
                }
                Button(hubText("连接", "Connect"), systemImage: "power") {
                    Task {
                        let filter = HubDNSFilter(enabled: filterEnabled, allowedDomains: allow, blockedDomains: deny)
                        let candidates = automatic ? model.nodes.filter { candidateIDs.contains($0.id) } : []
                        await tunnel.start(mode: mode, node: model.nodes.first { $0.id == nodeID }, dns: dns, rules: rules,
                                           filter: filter, automaticNodes: candidates, directDNS: directDNS, proxyDNS: proxyDNS,
                                           ruleSources: ruleSources)
                    }
                }.disabled(tunnel.busy || (mode != .direct && (automatic ? candidateIDs.count < 2 : nodeID == nil)))
            } else {
                if tunnel.status == .connected {
                    Button(hubText("选择要切换的节点", "Choose a node to switch to")) { choosingNodes = true }
                    if let selected = model.nodes.first(where: { $0.id == nodeID }) {
                        Text(selected.displayName).privacySensitive()
                        if let latency = HubNodePresentation.tcpSample(selected) {
                            Text(latency).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button(hubText("切换节点并重新连接", "Switch node and reconnect"), systemImage: "arrow.triangle.2.circlepath") {
                        Task {
                            let filter = HubDNSFilter(enabled: filterEnabled, allowedDomains: allow, blockedDomains: deny)
                            let candidates = automatic ? model.nodes.filter { candidateIDs.contains($0.id) } : []
                            await tunnel.start(mode: mode, node: model.nodes.first { $0.id == nodeID }, dns: dns, rules: rules,
                                               filter: filter, automaticNodes: candidates, directDNS: directDNS, proxyDNS: proxyDNS,
                                               ruleSources: ruleSources)
                        }
                    }.disabled(tunnel.busy || (mode != .direct && (automatic ? candidateIDs.count < 2 : nodeID == nil)))
                }
                Button(hubText("断开", "Disconnect"), systemImage: "stop.circle") { tunnel.stop() }
                    .disabled(tunnel.status == .disconnecting)
            }
            if tunnel.busy { ProgressView() }
            if let error = tunnel.error { Text(error).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var priorityRulesSection: some View {
        if mode == .rules, canConnect {
            Section(hubText("优先规则", "Priority rules")) {
                TextEditor(text: $rules).frame(minHeight: 110)
                    .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel(hubText("自定义规则", "Custom rules"))
                Text("DOMAIN-SUFFIX, example.net, DIRECT\nIP-CIDR6, fd00::/8, DIRECT")
                    .font(.caption).foregroundStyle(.secondary)
                Text(hubText("按行匹配域名、关键词、CIDR 和规则集。用 DIRECT、PROXY 或 REJECT，FINAL 位于末尾。",
                             "Match domains, keywords, CIDRs and rule sets in order. Use DIRECT, PROXY or REJECT. FINAL goes last."))
                    .font(.footnote).foregroundStyle(.secondary)
                domainEditor(hubText("HTTPS 规则集来源", "HTTPS rule-set sources"), value: $ruleSources)
                    .privacySensitive()
                Text("feed=https://example.net/rules.json\nRULE-SET, feed, DIRECT")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Text(hubText("连接时从来源下载 sing-box JSON 规则集。GEOIP 引用 CIDR 规则集，GEOSITE 引用域名规则集。来源可看到本次请求的出口 IP。",
                             "Connect downloads these sing-box JSON rule sets. GEOIP references CIDRs and GEOSITE references domains. The source can see the request’s egress IP."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var filterSection: some View {
        if canConnect {
            Section(hubText("DNS 域名过滤", "DNS domain filtering")) {
                Toggle(hubText("启用自定义过滤", "Use custom filtering"), isOn: $filterEnabled)
                if filterEnabled {
                    domainEditor(hubText("白名单", "Allow list"), value: $allow)
                    domainEditor(hubText("黑名单", "Block list"), value: $deny)
                    Text(hubText("每行一个域名。规则匹配该域名及其子域名，白名单和关键服务优先。",
                                 "Use one domain per line. Entries match the domain and its subdomains. Allow-listed and critical services take priority."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var trafficSection: some View {
        if tunnel.status == .connected {
            Section(hubText("本次连接的隧道流量", "Tunnel traffic this session")) {
                if let bytes = tunnel.uploaded { LabeledContent(hubText("上传", "Upload"), value: formatted(bytes)) }
                if let bytes = tunnel.downloaded { LabeledContent(hubText("下载", "Download"), value: formatted(bytes)) }
                if let bytes = tunnel.residentMemory {
                    LabeledContent(hubText("扩展驻留内存", "Extension resident memory"), value: formatted(bytes))
                }
                if let routes = tunnel.routeTraffic {
                    LabeledContent(hubText("直连载荷 ↑ / ↓", "Direct payload ↑ / ↓"),
                                   value: formatted(routes.directUpload) + " / " + formatted(routes.directDownload))
                    LabeledContent(hubText("代理载荷 ↑ / ↓", "Proxy payload ↑ / ↓"),
                                   value: formatted(routes.proxyUpload) + " / " + formatted(routes.proxyDownload))
                    LabeledContent(hubText("已放行的规则命中", "Accepted rule matches"), value: routes.routeMatches.formatted())
                }
                if let since = tunnel.connectedAt {
                    LabeledContent(hubText("已连接", "Connected for")) {
                        Text(since, style: .timer).monospacedDigit()
                    }
                }
                if let latest = tunnel.samples.last {
                    LabeledContent(hubText("实时上传", "Upload rate"), value: rate(latest.uploadPerSecond))
                    LabeledContent(hubText("实时下载", "Download rate"), value: rate(latest.downloadPerSecond))
                    Chart(tunnel.samples) { point in
                        LineMark(x: .value("Time", point.date), y: .value("Bytes per second", point.uploadPerSecond))
                            .foregroundStyle(by: .value("Direction", hubText("上传", "Upload")))
                        LineMark(x: .value("Time", point.date), y: .value("Bytes per second", point.downloadPerSecond))
                            .foregroundStyle(by: .value("Direction", hubText("下载", "Download")))
                    }
                    .frame(minHeight: 150)
                    .accessibilityLabel(hubText("本次隧道流量速率图", "Tunnel traffic rates for this session"))
                }
            }
        }
    }

    @ViewBuilder private var measurementSection: some View {
        if tunnel.status == .connected {
            Section(hubText("真实代理路径", "Proxy outbound")) {
                Text(hubText("测量会通过所选代理请求 ipify.org。该服务可看到代理出口 IP。",
                             "The measurement uses the selected proxy to contact ipify.org, which can see the proxy egress IP."))
                    .font(.footnote).foregroundStyle(.secondary)
                Button(hubText("检测代理出口与耗时", "Measure proxy egress and latency")) {
                    Task { await tunnel.runProxyMeasurement() }
                }.disabled(tunnel.measuring)
                if tunnel.measuring { ProgressView() }
                if let result = tunnel.measurement {
                    LabeledContent(hubText("代理出口 IP", "Proxy egress IP"), value: result.address).privacySensitive()
                    LabeledContent(hubText("HTTPS 耗时", "HTTPS latency"), value: hubMilliseconds(result.milliseconds))
                }
                if tunnel.hasMeasurementError {
                    Text(hubText("检测未取得结果。请确认已使用代理并间隔至少 15 秒重试。",
                                 "No measurement was returned. Confirm a proxy is active and wait at least 15 seconds between checks."))
                        .font(.footnote)
                }
            }
        }
    }

    private func dnsPicker(_ label: String, selection: Binding<HubTunnelDNSProvider>) -> some View {
        Picker(label, selection: selection) {
            ForEach(HubTunnelDNSProvider.allCases) { provider in Text(provider.rawValue).tag(provider) }
        }
    }

    private func domainEditor(_ label: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.subheadline)
            TextEditor(text: value).frame(minHeight: 76)
                .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel(label)
        }
    }

    static var providerIsEmbedded: Bool { NetworkHubTunnelController.providerIdentifier != nil }

    private var canConnect: Bool { tunnel.status == .invalid || tunnel.status == .disconnected }

    private func rate(_ value: Double) -> String {
        let bounded = min(max(0, value), Double(Int64.max).nextDown)
        return formatted(UInt64(bounded)) + "/s"
    }

    private func formatted(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .binary)
    }
}


private struct HubTunnelNodePicker: View {
    let nodes: [HubNode]
    let multiple: Bool
    @Binding var selected: UUID?
    @Binding var candidates: Set<UUID>
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(nodes.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }) { node in
                    let chosen = multiple ? candidates.contains(node.id) : selected == node.id
                    Button {
                        if multiple {
                            if chosen { candidates.remove(node.id) }
                            else { candidates.insert(node.id) }
                        } else {
                            selected = node.id
                            dismiss()
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.displayName)
                                if let latency = HubNodePresentation.tcpSample(node) {
                                    Text(latency).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                    }
                    .accessibilityAddTraits(chosen ? [.isSelected] : [])
                    .disabled(multiple && !chosen && candidates.count >= 8)
                    .privacySensitive()
                }
            }
            .searchable(text: $query)
            .navigationTitle(multiple ? hubText("候选节点", "Candidate nodes") : hubText("选择节点", "Choose a node"))
            .toolbar {
                Button(hubText("完成", "Done")) { dismiss() }
            }
        }
    }
}
