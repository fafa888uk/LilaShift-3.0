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

    @State private var resolver: HubTunnelDNSProvider? = .cloudflare
    @State private var custom = ""
    @State private var domain = ""
    @State private var type = HubDNSRecordType.a
    @State private var work: Task<Void, Never>?
    @State private var lastStart: ContinuousClock.Instant?
    @State private var result: Measurement?
    @State private var error: String?

    var body: some View {
        Form {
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
            Text(hubText("此页面测试独立请求路径。系统 DNS 和泄漏状态仍需在实际隧道路由中验证。", "This page tests an independent request path. System DNS and leaks require verification on the actual tunnel route."))
                .font(.footnote).foregroundStyle(LilaColors.muted)
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(hubText("DNS 解析检测", "DNS resolver checks"))
        .onChange(of: domain) { _, _ in invalidateResult() }
        .onChange(of: resolver) { _, _ in invalidateResult() }
        .onChange(of: custom) { _, _ in invalidateResult() }
        .onChange(of: type) { _, _ in invalidateResult() }
        .onDisappear { work?.cancel() }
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
