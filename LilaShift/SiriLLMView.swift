// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import Security

/// The only verifiable operation here is the relay model list.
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
        guard !value.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let fields: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let add = query.merging(fields) { _, new in new }
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return false }
        } else if status != errSecSuccess {
            return false
        }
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

enum SiriRelayCheck {
    static func endpoint(_ input: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url.appendingPathComponent("models")
    }

    private struct Response: Decodable {
        struct Model: Decodable { let id: String }
        let data: [Model]
    }

    static func listsModel(_ model: String, in data: Data) throws -> Bool {
        try JSONDecoder().decode(Response.self, from: data).data.contains { $0.id == model }
    }
}

private final class RelayRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SiriLLMView: View {
    @AppStorage("siriLLM.model") private var model = ""
    @AppStorage("siriLLM.baseURL") private var baseURL = ""
    @State private var apiKey = ""
    @State private var status = ""
    @State private var checking: Task<Void, Never>?
    @State private var loaded = false
    @State private var requestID = UUID()

    var body: some View {
        Form {
            Section {
                Label(LilaCopy.localized("Siri 问答链路尚未打通", "Siri conversations are not connected"),
                      systemImage: "info.circle")
                Text(LilaCopy.localized(
                    "本页只检查中转服务是否列出指定模型。测试不会发起对话，也不会改变系统设置。",
                    "This checks only whether your relay lists the model. It sends no chat and changes no system settings."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section(LilaCopy.localized("中转设置", "Relay settings")) {
                TextField("https://example.com/v1", text: $baseURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: baseURL) { _, _ in apiKey = ""; status = "" }
                TextField(LilaCopy.localized("模型标识", "Model ID"), text: $model)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: model) { _, _ in status = "" }
                SecureField(LilaCopy.localized("中转密钥", "Relay API key"), text: $apiKey)
                    .onChange(of: apiKey) { _, _ in status = "" }
                Button(LilaCopy.localized("保存密钥到本机", "Save key on device")) {
                    guard let url = SiriRelayCheck.endpoint(baseURL) else { invalidURL(); return }
                    guard SiriLLMKeychain.save(apiKey) else {
                        status = LilaCopy.localized("钥匙串保存失败，请重试。", "Keychain save failed. Retry.")
                        return
                    }
                    UserDefaults.standard.set(url.absoluteString, forKey: "siriLLM.savedEndpoint")
                    status = LilaCopy.localized("已保存到本机。", "Saved on device.")
                }.disabled(apiKey.isEmpty)
                Button(LilaCopy.localized("移除已保存的密钥", "Remove saved key"), role: .destructive) {
                    guard SiriLLMKeychain.save("") else {
                        status = LilaCopy.localized("移除失败，请重试。", "Removal failed. Retry.")
                        return
                    }
                    apiKey = ""
                    UserDefaults.standard.removeObject(forKey: "siriLLM.savedEndpoint")
                }
            }.disabled(checking != nil)
            Section {
                if checking != nil {
                    ProgressView(LilaCopy.localized("读取模型列表…", "Reading model list…"))
                    Button(L("Cancel")) { cancel() }
                } else {
                    Button(LilaCopy.localized("检查模型列表", "Check model list")) { test() }
                        .disabled(model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !status.isEmpty { Text(status).font(.footnote) }
            } footer: {
                Text(LilaCopy.localized("只向填写的 HTTPS 地址发送密钥。更换地址后需重新输入密钥。",
                                        "The key goes only to the HTTPS endpoint you enter. Enter it again after changing the URL."))
            }
        }
        .navigationTitle(LilaCopy.localized("Siri 模型接口检查", "Siri Model Endpoint Check"))
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let url = SiriRelayCheck.endpoint(baseURL),
               UserDefaults.standard.string(forKey: "siriLLM.savedEndpoint") == url.absoluteString {
                apiKey = SiriLLMKeychain.load()
            }
        }
        .onDisappear { cancel() }
    }

    private func invalidURL() {
        status = LilaCopy.localized("请填写不含凭据、查询参数或片段的 HTTPS 地址。",
                                    "Enter an HTTPS URL without credentials, query or fragment.")
    }

    private func cancel() {
        requestID = UUID()
        checking?.cancel()
        checking = nil
    }

    private func test() {
        guard let url = SiriRelayCheck.endpoint(baseURL) else { invalidURL(); return }
        let id = UUID()
        requestID = id
        status = ""
        var request = URLRequest(url: url, timeoutInterval: 15)
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let selected = model.trimmingCharacters(in: .whitespacesAndNewlines)
        checking = Task { @MainActor in
            let session = URLSession(configuration: .ephemeral)
            defer {
                session.invalidateAndCancel()
                if id == requestID { checking = nil }
            }
            do {
                let (bytes, response) = try await session.bytes(for: request, delegate: RelayRedirectPolicy())
                guard id == requestID else { return }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard code == 200 else { status = "HTTP \(code)"; return }
                let found = try await Self.readModels(bytes, selected: selected)
                guard id == requestID, !Task.isCancelled else { return }
                status = found ? LilaCopy.localized("列表包含此模型，未测试问答。", "Model listed. Chat not tested.")
                               : LilaCopy.localized("列表中未找到此模型。", "Model not found in the list.")
            } catch {
                guard id == requestID, !Task.isCancelled else { return }
                status = LilaCopy.localized("获取模型列表失败：", "Model list request failed: ") + error.localizedDescription
            }
        }
    }

    nonisolated private static func readModels(_ bytes: URLSession.AsyncBytes, selected: String) async throws -> Bool {
        var data = Data()
        for try await byte in bytes {
            guard data.count < 2 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return try SiriRelayCheck.listsModel(selected, in: data)
    }
}
