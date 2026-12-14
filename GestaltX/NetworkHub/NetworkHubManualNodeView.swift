// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI

struct NetworkHubManualNodeView: View {
    let model: NetworkHubModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = HubManualNode()
    @State private var submitted: UUID?

    var body: some View {
        Form {
            Section {
                Picker(hubText("代理协议", "Protocol", localizationKey: "Network Protocol Label"), selection: $draft.kind) {
                    ForEach(HubManualProtocol.allCases) { kind in Text(kind.label).tag(kind) }
                }
                TextField(hubText("名称", "Name"), text: $draft.name)
                TextField(hubText("服务器地址", "Server address"), text: $draft.server)
                    .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                TextField(hubText("端口", "Port"), text: $draft.port).keyboardType(.numberPad)
            }
            Section(hubText("身份验证", "Authentication")) {
                if draft.kind.requiresUUID { SecureField("UUID", text: $draft.uuid) }
                if draft.kind == .http || draft.kind == .socks {
                    TextField(hubText("用户名（可选）", "Username (optional)"), text: $draft.username)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                if draft.kind != .vless && draft.kind != .vmess {
                    SecureField(hubText("密码", "Password"), text: $draft.password)
                }
                if draft.kind == .shadowsocks {
                    Picker(hubText("加密方式", "Cipher"), selection: $draft.cipher) {
                        ForEach(["aes-128-gcm", "aes-256-gcm", "chacha20-ietf-poly1305",
                                 "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305"],
                                id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            if draft.kind.supportsTransport {
                Section(hubText("传输", "Transport")) {
                    Picker(hubText("类型", "Type", localizationKey: "Network Type Label"), selection: $draft.transport) {
                        Text("TCP").tag("tcp")
                        Text("WebSocket").tag("ws")
                        Text("gRPC").tag("grpc")
                        Text("HTTP/2").tag("http")
                    }
                    if draft.transport != "tcp" {
                        TextField(draft.transport == "grpc" ? "gRPC Service Name" : "Path", text: $draft.transportPath)
                        if draft.transport != "grpc" { TextField("Host", text: $draft.transportHost) }
                    }
                }
            }
            if draft.kind != .socks && draft.kind != .shadowsocks {
                Section("TLS") {
                    if !draft.kind.requiresTLS { Toggle(hubText("使用 TLS", "Use TLS"), isOn: $draft.tlsEnabled) }
                    if draft.tlsEnabled || draft.kind.requiresTLS {
                        TextField("SNI", text: $draft.sni)
                        TextField("ALPN", text: $draft.alpn)
                        TextField(LilaCopy.localized("uTLS 指纹", "uTLS Fingerprint"), text: $draft.fingerprint)
                        Text(hubText("启用服务器身份验证。", "Server identity verification is enabled."))
                            .foregroundStyle(LilaColors.muted)
                        if draft.kind == .vless {
                            TextField(LilaCopy.localized("Reality 公钥", "Reality Public Key"), text: $draft.realityKey)
                            TextField(LilaCopy.localized("Reality Short ID", "Reality Short ID"), text: $draft.shortID)
                            Toggle("XTLS Vision", isOn: $draft.vision)
                        }
                    }
                }.textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .privacySensitive()
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("手动添加节点", "Add node manually"))
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(hubText("保存", "Save")) { save() }.disabled(model.busy || draft.server.isEmpty)
            }
        }
        .onChange(of: model.lastSuccessfulOperationID) { _, id in
            if let submitted, id == submitted { dismiss() }
        }
        .modifier(HubFeedback(model: model))
    }

    private func save() {
        do {
            let data = try draft.encoded()
            submitted = model.importText(String(decoding: data, as: UTF8.self), remote: false, name: draft.name)
        } catch {
            model.error = (error as? HubError ?? .invalidNode).userFacingMessage
        }
    }
}
