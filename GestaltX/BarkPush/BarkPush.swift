// SPDX-License-Identifier: GPL-3.0-only
//
//  BarkPush.swift
//  A small sender for Bark-compatible push servers (protocol
//  after Finb/Bark, MIT — see Licenses/Bark-MIT.txt). The user
//  stores a server address (the public service or their own
//  deployment) and a device key; the page sends a test push and
//  documents the call format so the user's own scripts and
//  automations can push to the same key. Receiving pushes stays
//  with the Bark app itself — this page is the sender and the
//  reference card, and says so.
//

import Foundation
import Security
import SwiftUI

enum BarkPushStore {
    private static let service = "com.fafa.lilashift.aurora.bark"
    private static let serverAccount = "server-v1"
    private static let keyAccount = "device-key-v1"

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: false,
         kSecUseDataProtectionKeychain: true]
    }

    private static func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Writes one item atomically: update in place first,
    /// add only when missing, and verify by reading back.
    /// (The old delete-then-add sequence silently lost the
    /// stored value whenever the add failed, and never
    /// checked either status.) Returns whether the value is
    /// stored as given afterwards; an empty value deletes
    /// the item and verifies the deletion.
    @discardableResult
    private static func write(_ account: String, _ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(query(account) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let updateStatus = SecItemUpdate(query(account) as CFDictionary,
                                         [kSecValueData: data] as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var add = query(account)
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecValueData] = data
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        } else if updateStatus != errSecSuccess {
            return false
        }
        return read(account) == value
    }

    @discardableResult
    static func saveServer(_ value: String) -> Bool { write(serverAccount, value) }
    @discardableResult
    static func saveDeviceKey(_ value: String) -> Bool { write(keyAccount, value) }

    static var server: String {
        get { read(serverAccount) ?? BarkPushClient.defaultServer }
        set { write(serverAccount, newValue) }
    }

    static var deviceKey: String {
        get { read(keyAccount) ?? "" }
        set { write(keyAccount, newValue) }
    }
}

enum BarkPushClient {
    static let defaultServer = "https://api.day.app"

    enum Level: String, CaseIterable, Identifiable {
        case active, timeSensitive, critical, passive
        var id: String { rawValue }
        var label: String {
            switch self {
            case .active: return LilaCopy.localized("普通", "Active")
            case .timeSensitive: return LilaCopy.localized("时效性", "Time sensitive")
            case .critical: return LilaCopy.localized("关键警报", "Critical")
            case .passive: return LilaCopy.localized("被动", "Passive")
            }
        }
    }

    /// Normalises a user-typed server address: trims whitespace
    /// and any trailing slash. Returns nil when the result is not
    /// an http(s) URL with a host.
    static func normalizedServer(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    /// Sends one push. Returns the server's own verdict text on
    /// success; throws a plain-language error otherwise. A
    /// critical-level push is sent as a normal time-sensitive one
    /// by servers without the entitlement, which the result text
    /// states — the level is passed through untouched here.
    static func send(server: URL, deviceKey: String, title: String,
                     body: String, group: String, level: Level) async throws -> String {
        var payload: [String: String] = ["device_key": deviceKey, "title": title,
                                         "body": body, "level": level.rawValue]
        if !group.isEmpty { payload["group"] = group }
        var request = URLRequest(url: server.appendingPathComponent("push"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BarkPushError.unreachable
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = json?["code"] as? Int
        guard http.statusCode == 200, code == 200 else {
            let message = json?["message"] as? String
            throw BarkPushError.server(message ?? "HTTP \(http.statusCode)")
        }
        return LilaCopy.localized("服务器已受理（code 200）。", "Accepted by the server (code 200).")
    }

    /// The GET call template shown on the reference card.
    static func callTemplate(server: String, deviceKey: String) -> String {
        "\(server)/\(deviceKey)/标题/正文?group=分组&level=timeSensitive"
    }
}

enum BarkPushError: LocalizedError {
    case unreachable
    case server(String)

    var errorDescription: String? {
        switch self {
        case .unreachable:
            return LilaCopy.localized("服务器没有返回有效响应，请检查地址与网络。",
                                      "The server returned no usable response. Check the address and the network.")
        case .server(let message):
            return LilaCopy.localized("服务器拒绝了推送：\(message)",
                                      "The server refused the push: \(message)")
        }
    }
}

struct BarkPushView: View {
    @State private var server = BarkPushStore.server
    @State private var deviceKey = BarkPushStore.deviceKey
    @State private var title = ""
    @State private var bodyText = ""
    @State private var group = ""
    @State private var level: BarkPushClient.Level = .timeSensitive
    @State private var sending = false
    @State private var status: String?
    @State private var showRealKeyInTemplate = false

    private var configured: Bool {
        BarkPushClient.normalizedServer(server) != nil && !deviceKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Form {
            Section {
                TextField(LilaCopy.localized("服务器地址", "Server"), text: $server)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { persistSettings() }
                SecureField(LilaCopy.localized("设备 Key", "Device key"), text: $deviceKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { persistSettings() }
                if server.hasPrefix("http://") {
                    Text(LilaCopy.localized("当前是 http 地址：设备 Key 会明文经过网络。自建服务建议套 https。",
                                             "This is an http address: the device key travels unencrypted. Prefer https for a self-hosted server."))
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
            } header: {
                Text(LilaCopy.localized("服务器与设备", "Server & device"))
            } footer: {
                Text(LilaCopy.localized("Key 来自 Bark 应用（官方服务或你自建的服务）。紫序只负责发送与保存调用方式，接收推送仍由 Bark 应用完成。关键警报类推送受系统资格限制，没有资格时服务器按普通时效性通知发送。",
                                         "The key comes from the Bark app, on the public service or your own deployment. LilaShift only sends and keeps the call format; receiving stays with the Bark app. Critical-alert pushes need a system entitlement; without it the server delivers them as time-sensitive notifications."))
            }

            Section {
                TextField(LilaCopy.localized("标题", "Title"), text: $title)
                TextField(LilaCopy.localized("正文", "Body"), text: $bodyText, axis: .vertical)
                TextField(LilaCopy.localized("分组（可选）", "Group (optional)"), text: $group)
                Picker(LilaCopy.localized("级别", "Level"), selection: $level) {
                    ForEach(BarkPushClient.Level.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                Button {
                    send()
                } label: {
                    Label(LilaCopy.localized("发送测试推送", "Send test push"), systemImage: "paperplane")
                }
                .disabled(sending || !configured || title.isEmpty && bodyText.isEmpty)
                if let status {
                    Text(status).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(LilaCopy.localized("发送测试", "Send a test"))
            } footer: {
                if !configured {
                    Text(LilaCopy.localized("先填服务器地址并注册这台设备（在 Bark 应用里拿到 Key）再发送。",
                                             "Fill in the server address and register this device first (get the key in the Bark app), then send."))
                }
            }

            Section {
                Text(BarkPushClient.callTemplate(server: server.isEmpty ? BarkPushClient.defaultServer : server,
                                                 deviceKey: showRealKeyInTemplate ? deviceKey : "你的Key"))
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                Button(showRealKeyInTemplate
                       ? LilaCopy.localized("隐藏真实 Key", "Hide the real key")
                       : LilaCopy.localized("显示真实 Key（注意泄露风险）", "Show the real key (leak risk)")) {
                    showRealKeyInTemplate.toggle()
                }
                .font(.footnote)
                if showRealKeyInTemplate {
                    Text(LilaCopy.localized("真实 Key 已显示：这个地址等于推送凭证，截图或转发给别人后对方就能向这台设备推送，请只在自己的脚本里使用。", "The real key is shown: this address is a push credential — anyone who gets it from a screenshot or forward can push to this device. Keep it in your own scripts only."))
                        .font(.footnote).foregroundStyle(LilaColors.warning)
                }
                Text(LilaCopy.localized("把这个地址填进你的服务器脚本、快捷指令或自动化里即可推送：路径依次是标题与正文，参数可加 group（分组）、icon（图标地址）、sound（提示音）、url（点击跳转）。POST 方式发到 /push，JSON 字段为 device_key、title、body、group、level。",
                                         "Put this address in your server scripts, Shortcuts or automations: the path carries title and body; parameters include group, icon (image URL), sound and url (tap-through). POST to /push with JSON fields device_key, title, body, group and level."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text(LilaCopy.localized("调用说明", "How to call it"))
            }
        }
        .navigationTitle(LilaCopy.localized("Bark 推送", "Bark Push"))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { persistSettings() }
    }

    /// Persists the server and key once, when editing ends
    /// (submit or leaving the page) instead of on every
    /// keystroke; a failed save is stated, not swallowed.
    private func persistSettings() {
        let serverOK = BarkPushStore.saveServer(server)
        let keyOK = BarkPushStore.saveDeviceKey(deviceKey.trimmingCharacters(in: .whitespaces))
        if !serverOK || !keyOK {
            status = LilaCopy.localized("保存失败：服务器地址或设备 Key 没能写进钥匙串，请重试。", "Save failed: the server address or device key could not be stored in the Keychain. Try again.")
        }
    }

    private func send() {
        guard let url = BarkPushClient.normalizedServer(server) else {
            status = LilaCopy.localized("服务器地址无效，需要 http(s) 地址。", "The server address is invalid; an http(s) URL is required.")
            return
        }
        sending = true
        status = nil
        let key = deviceKey.trimmingCharacters(in: .whitespaces)
        let sendTitle = title, sendBody = bodyText, sendGroup = group, sendLevel = level
        Task {
            defer { sending = false }
            do {
                status = try await BarkPushClient.send(server: url, deviceKey: key,
                                                       title: sendTitle, body: sendBody,
                                                       group: sendGroup, level: sendLevel)
            } catch {
                status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
