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
    // No master switch (audit P2-7): the old "开启 Siri 大模型"
    // toggle stored a flag nothing ever read, while the actual
    // takeover happens in the external proxy app and the
    // Qianwen panel. The page now shows the three setup steps
    // and their state instead; the two external steps are
    // checked off by the user, because the app cannot observe
    // them and must not pretend it can.
    @AppStorage("siriLLM.stepModuleImported") private var stepModuleImported = false
    @AppStorage("siriLLM.stepPanelConfigured") private var stepPanelConfigured = false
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

    /// The in-app step is done when a relay key is stored;
    /// the connection test below is its verification.
    private var stepRelayReady: Bool { !apiKey.isEmpty }
    private var allStepsDone: Bool {
        stepRelayReady && stepModuleImported && stepPanelConfigured
    }

    var body: some View {
        Form {
            Section {
                stepRow(done: stepRelayReady, text: LilaCopy.localized(
                    "第一步（本页）：填好中转接口、密钥和模型，并点下面的「测试连接」确认中转可用。",
                    "Step 1 (this page): fill in the relay base URL, key and model, then use Test connection below to confirm the relay answers."))
                stepButton(done: stepModuleImported, text: LilaCopy.localized(
                    "第二步（外部应用）：在小火箭或 Quantumult X 里导入模块、开启 HTTPS 解密，并按下面「一键导入」的说明信任证书。做完回来点这一行打勾。",
                    "Step 2 (external app): import the module in Shadowrocket or Quantumult X, turn on HTTPS decryption, and trust its certificate as described under One-tap import. Come back and tap this row when done.")) {
                    stepModuleImported.toggle()
                }
                stepButton(done: stepPanelConfigured, text: LilaCopy.localized(
                    "第三步（外部应用）：在千问面板里粘贴接口地址、密钥和模型，开启问答接管，并跑通面板自带的连接测试。做完回来点这一行打勾。",
                    "Step 3 (external app): in the Qianwen panel, paste the base URL, key and model, enable chat takeover, and pass the panel's own connection test. Come back and tap this row when done.")) {
                    stepPanelConfigured.toggle()
                }
                Text(allStepsDone
                     ? LilaCopy.localized("三步都已完成。之后对 Siri 说「问千问 ……」，回答就会来自你的中转模型。接管是否真正生效，以千问里实际问答为准——本页无法代为确认。",
                                          "All three steps are done. From now on, ask Siri “问千问 …” and the answers come from your relay model. Whether the takeover is truly live can only be confirmed by asking in Qianwen — this page cannot verify it for you.")
                     : LilaCopy.localized("尚未生效：接管不在紫序里开启，本页也没有总开关。上面第 2、3 步在外部应用里完成前，Siri 仍走原来的回答。",
                                          "Not in effect yet: the takeover is not switched on inside LilaShift, and this page has no master switch. Until steps 2 and 3 are done in the external apps, Siri keeps answering the original way."))
                    .font(.footnote)
                    .foregroundStyle(allStepsDone ? .green : .secondary)
            } header: { Text(LilaCopy.localized("配置进度", "Setup progress")) }
            Section {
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
            } header: { Text(LilaCopy.localized("中转设置", "Relay settings")) }
            Section(LilaCopy.localized("一键导入", "One-tap import")) {
                Button(LilaCopy.localized("复制小火箭模块链接", "Copy Shadowrocket module link")) { copy(shadowrocketModule) }
                Button(LilaCopy.localized("复制 Quantumult X 重写链接", "Copy Quantumult X rewrite link")) { copy(quanxRewrite) }
                Text(LilaCopy.localized("导入模块后开启 HTTPS 解密（MITM），在「设置 → 通用 → VPN 与设备管理」里安装并信任它的证书，再到「设置 → 通用 → 关于本机 → 证书信任设置」打开完全信任。另给 fafa888.uk 加一条 DIRECT 规则，保证中转可达。",
                                         "Import the module, turn on HTTPS decryption (MITM), install and trust its certificate in Settings → General → VPN & Device Management, then enable full trust in Settings → General → About → Certificate Trust Settings. Add a DIRECT rule for fafa888.uk so the relay is reachable."))
                    .font(.footnote)
            }
            Section(LilaCopy.localized("在千问面板配置", "Configure in Qianwen panel")) {
                Text(LilaCopy.localized("开启 MITM 后，打开「设置 → 千问 → 意见反馈」，配置面板会在浏览器里打开。选 OpenAI 兼容中转，粘贴上面的接口地址、密钥和模型，开启问答接管，再跑一遍面板的连接测试。",
                                         "With MITM on, open Settings → Qianwen → Feedback; the setup panel opens in the browser. Choose the OpenAI-compatible relay, paste the base URL, key and model above, enable chat takeover, and run its connection test."))
                    .font(.footnote)
                Button(LilaCopy.localized("复制接口地址", "Copy base URL")) { copy(baseURL) }
                Button(LilaCopy.localized("复制模型名", "Copy model name")) { copy(model) }
            }
        }
        .navigationTitle(LilaCopy.localized("Siri 大模型", "Siri LLM"))
    }

    private func stepRow(done: Bool, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
            Text(text).font(.footnote)
        }
    }

    private func stepButton(done: Bool, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            stepRow(done: done, text: text)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
