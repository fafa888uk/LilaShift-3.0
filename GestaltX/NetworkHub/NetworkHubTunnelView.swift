// SPDX-License-Identifier: GPL-3.0-only
import NetworkExtension
import NetworkHubCore
import Observation
import SwiftUI

@MainActor @Observable
private final class NetworkHubTunnelController {
    var status: NEVPNStatus = .invalid
    var error: String?
    var busy = false
    var uploaded: UInt64?
    var downloaded: UInt64?
    private var manager: NETunnelProviderManager?

    static var providerIdentifier: String? {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return nil }
        let extensionURL = plugins.appending(path: "LilaShiftPacketTunnel.appex")
        return Bundle(url: extensionURL)?.bundleIdentifier
    }

    func load() async {
        guard let identifier = Self.providerIdentifier else { return }
        do {
            manager = try await NETunnelProviderManager.loadAllFromPreferences().first {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier
            }
            updateStatus()
        } catch {
            self.error = hubText("无法读取 VPN 设置。请检查签名和 VPN 权限。", "VPN settings could not be read. Check the signature and VPN capability.")
        }
    }

    func updateStatus() {
        status = manager?.connection.status ?? .invalid
        if status != .connected {
            uploaded = nil
            downloaded = nil
        }
    }

    func start(mode: HubTunnelMode, node: HubNode?, dns: HubTunnelDNS, rules: String) async {
        guard !busy, let identifier = Self.providerIdentifier else { return }
        busy = true
        error = nil
        defer { busy = false }
        let configuration: Data
        do { configuration = try HubTunnelConfiguration.make(mode: mode, node: node, dns: dns, customRules: rules) }
        catch { self.error = error.localizedDescription; return }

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
        guard status == .connected, let session = manager?.connection as? NETunnelProviderSession else { return }
        let data: Data? = await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data([1])) { continuation.resume(returning: $0) }
            } catch {
                continuation.resume(returning: nil)
            }
        }
        guard status == .connected, let data, let counts = try? JSONDecoder().decode([UInt64].self, from: data),
              counts.count == 2 else { return }
        uploaded = counts[0]
        downloaded = counts[1]
    }
}

struct NetworkHubTunnelView: View {
    let model: NetworkHubModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tunnel = NetworkHubTunnelController()
    @State private var mode = HubTunnelMode.rules
    @State private var nodeID: UUID?
    @State private var dns = HubTunnelDNS.https
    @AppStorage("LilaShift.NetworkHub.CustomRules.v1") private var rules = ""

    var body: some View {
        Form {
            Section(hubText("系统 VPN", "System VPN")) {
                LabeledContent(hubText("状态", "Status"), value: status)
                if canConnect {
                    Picker(hubText("模式", "Mode"), selection: $mode) {
                        Text(hubText("智能分流", "Rules")).tag(HubTunnelMode.rules)
                        Text(hubText("全局代理", "Global proxy")).tag(HubTunnelMode.proxy)
                        Text(hubText("全局直连", "Global direct")).tag(HubTunnelMode.direct)
                    }
                    Picker(hubText("加密 DNS", "Encrypted DNS"), selection: $dns) {
                        ForEach(HubTunnelDNS.allCases) { transport in Text(transport.label).tag(transport) }
                    }
                    if mode != .direct {
                        Picker(hubText("节点", "Node"), selection: $nodeID) {
                            Text(hubText("请选择", "Select a node")).tag(nil as UUID?)
                            ForEach(model.nodes) { node in Text(node.displayName).tag(Optional(node.id)) }
                        }
                    }
                    Button(hubText("连接", "Connect"), systemImage: "power") {
                        Task { await tunnel.start(mode: mode, node: model.nodes.first { $0.id == nodeID }, dns: dns, rules: rules) }
                    }.disabled(tunnel.busy || (nodeID == nil && mode != .direct))
                } else {
                    Button(hubText("断开", "Disconnect"), systemImage: "stop.circle") { tunnel.stop() }
                        .disabled(tunnel.status == .disconnecting)
                }
                if tunnel.busy { ProgressView() }
                if let error = tunnel.error { Text(error).foregroundStyle(.secondary) }
            }
            if mode == .rules, canConnect {
                Section(hubText("优先规则", "Priority rules")) {
                    TextEditor(text: $rules).frame(minHeight: 110)
                        .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel(hubText("自定义规则", "Custom rules"))
                    Text("DOMAIN-SUFFIX, example.net, DIRECT\nIP-CIDR6, fd00::/8, DIRECT")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(hubText("按行依次匹配，支持 DOMAIN、DOMAIN-SUFFIX、IP-CIDR 和 IP-CIDR6。动作可选 DIRECT、PROXY 或 REJECT。",
                                 "Matches in order. Use DOMAIN, DOMAIN-SUFFIX, IP-CIDR or IP-CIDR6 with DIRECT, PROXY or REJECT."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if tunnel.status == .connected {
                Section(hubText("本次连接的隧道流量", "Tunnel traffic this session")) {
                    if let bytes = tunnel.uploaded { LabeledContent(hubText("上传", "Upload"), value: formatted(bytes)) }
                    if let bytes = tunnel.downloaded { LabeledContent(hubText("下载", "Download"), value: formatted(bytes)) }
                }
            }
            Text(hubText("完整模式需要获授权的网络扩展描述文件。域名解析可能联系 Cloudflare，智能分流使用可识别的域名和地址。",
                         "Full mode requires authorized Network Extension provisioning. DNS resolution can contact Cloudflare. Rules use observable domains and addresses."))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .navigationTitle(hubText("代理连接", "Proxy connection"))
        .task { await tunnel.load() }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in tunnel.updateStatus() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { tunnel.updateStatus() } }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await tunnel.readTraffic()
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
            }
        }
    }

    static var providerIsEmbedded: Bool { NetworkHubTunnelController.providerIdentifier != nil }

    private var canConnect: Bool { tunnel.status == .invalid || tunnel.status == .disconnected }

    private var status: String {
        switch tunnel.status {
        case .invalid: hubText("未配置", "Not configured")
        case .disconnected: hubText("已断开", "Disconnected")
        case .connecting: hubText("连接中", "Connecting")
        case .connected: hubText("已连接", "Connected")
        case .reasserting: hubText("恢复中", "Reconnecting")
        case .disconnecting: hubText("断开中", "Disconnecting")
        @unknown default: hubText("未知", "Unknown")
        }
    }

    private func formatted(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .binary)
    }
}
