// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Security

/// Siri 大模型 (siri-llm) one-tap setup page.
///
/// Feasibility note: intercepting Qianwen requests requires an
/// HTTPS MITM proxy with a user-trusted CA. LilaShift Full's packet
/// tunnel currently forwards packets to the selected node; it has
/// no MITM layer, and iOS never lets an app install/trust a CA
/// silently. So this page does everything that can be one-tap
/// today: model/base/key storage (Keychain), generated
/// Shadowrocket / Quantumult X import text pointing at the
/// upstream MIT-licensed module, certificate-trust guidance, and
/// a live connection test against the chosen relay.
enum SiriLLMKeychain {
    private static let service = "com.fafa.lilashift.siri-llm"
    /// Saves the relay key and verifies it by reading it back.
    /// The SecItemAdd result used to be discarded, so a failed
    /// write (Keychain locked / unavailable) still left the page
    /// implying the key was stored (audit P1-2, same class).
    @discardableResult
    static func save(_ value: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "relay-key"]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return load().isEmpty }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        return load() == value
    }
    static func load() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "relay-key",
                                    kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

struct SiriLLMView: View {
    @AppStorage("siriLLM.enabled") private var enabled = false
    @AppStorage("siriLLM.model") private var model = "gpt-6-astra"
    @AppStorage("siriLLM.baseURL") private var baseURL = "https://ai.fafa888.uk/v1"
    @State private var apiKey = SiriLLMKeychain.load()
    @State private var status = ""
    @State private var testing = false

    private var shadowrocketModule: String {
        "https://raw.githubusercontent.com/SirilLM/siri-llm/main/Siri.LLM.shadowrocket.sgmodule"
    }
    private var quanxRewrite: String {
        "https://raw.githubusercontent.com/SirilLM/siri-llm/main/Siri.LLM.quanx.conf"
    }

    var body: some View {
        Form {
            Section {
                Toggle(LilaCopy.localized("开启 Siri 大模型", "Enable Siri LLM"), isOn: $enabled)
                Picker(LilaCopy.localized("模型", "Model"), selection: $model) {
                    Text("gpt-6-astra").tag("gpt-6-astra")
                    Text("gpt-5.4-mini").tag("gpt-5.4-mini")
                }
                TextField(LilaCopy.localized("中转接口地址", "Relay base URL"), text: $baseURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(LilaCopy.localized("中转密钥", "Relay API key"), text: $apiKey)
                    .onChange(of: apiKey) { _, value in
                        if !SiriLLMKeychain.save(value) {
                            status = LilaCopy.localized("密钥保存到钥匙串失败（钥匙串当前不可用），请重试。",
                                                        "Saving the key to the Keychain failed (Keychain unavailable); please retry.")
                        }
                    }
                Button(testing ? LilaCopy.localized("测试中…", "Testing…") : LilaCopy.localized("测试连接", "Test connection")) { test() }
                    .disabled(testing)
                if !status.isEmpty { Text(status).font(.footnote) }
            } header: { Text(LilaCopy.localized("Siri 大模型", "Siri LLM")) } footer: {
                Text(LilaCopy.localized("Answers come from your relay model instead of Qianwen. Say “问千问 …” to Siri after setup.", "Answers come from your relay model instead of Qianwen. Say “问千问 …” to Siri after setup."))
            }
            Section(LilaCopy.localized("一键导入", "One-tap import")) {
                Button(LilaCopy.localized("复制小火箭模块链接", "Copy Shadowrocket module link")) { copy(shadowrocketModule) }
                Button(LilaCopy.localized("复制 Quantumult X 重写链接", "Copy Quantumult X rewrite link")) { copy(quanxRewrite) }
                Text(LilaCopy.localized("Import the module, turn on HTTPS decryption (MITM), install and trust its certificate in Settings → General → VPN & Device Management, then enable full trust in Settings → General → About → Certificate Trust Settings. Add a DIRECT rule for fafa888.uk so the relay is reachable.", "Import the module, turn on HTTPS decryption (MITM), install and trust its certificate in Settings → General → VPN & Device Management, then enable full trust in Settings → General → About → Certificate Trust Settings. Add a DIRECT rule for fafa888.uk so the relay is reachable."))
                    .font(.footnote)
            }
            Section(LilaCopy.localized("在千问面板配置", "Configure in Qianwen panel")) {
                Text(LilaCopy.localized("With MITM on, open Settings → Qianwen → Feedback; the setup panel opens in the browser. Choose the OpenAI-compatible relay, paste the base URL, key and model above, enable chat takeover, and run its connection test.", "With MITM on, open Settings → Qianwen → Feedback; the setup panel opens in the browser. Choose the OpenAI-compatible relay, paste the base URL, key and model above, enable chat takeover, and run its connection test."))
                    .font(.footnote)
                Button(LilaCopy.localized("复制接口地址", "Copy base URL")) { copy(baseURL) }
                Button(LilaCopy.localized("复制模型名", "Copy model name")) { copy(model) }
            }
        }
        .navigationTitle(LilaCopy.localized("Siri 大模型", "Siri LLM"))
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        status = LilaCopy.localized("已复制。", "Copied.")
    }

    private func test() {
        testing = true
        status = ""
        Task {
            defer { testing = false }
            guard let url = URL(string: baseURL.trimmingCharacters(in: .whitespaces) + "/models") else {
                status = LilaCopy.localized("接口地址无效。", "Invalid base URL."); return
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                status = code == 200 ? LilaCopy.localized("连接正常。", "Connection OK.") : "\(LilaCopy.localized("中转已响应", "Relay answered")) HTTP \(code)"
            } catch {
                status = "\(LilaCopy.localized("连接失败", "Connection failed")): \(error.localizedDescription)"
            }
        }
    }
}
