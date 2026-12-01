// SPDX-License-Identifier: GPL-3.0-only
import NetworkHubCore
import SwiftUI

struct NetworkHubDNSView: View {
    private enum Resolver: String, CaseIterable, Identifiable {
        case cloudflare = "Cloudflare"
        case google = "Google"
        case quad9 = "Quad9"
        case adGuard = "AdGuard"
        case ali = "AliDNS"
        case dnsPod = "DNSPod"
        case custom = "Custom"

        var id: Self { self }
        var address: String? {
            switch self {
            case .cloudflare: "https://cloudflare-dns.com/dns-query"
            case .google: "https://dns.google/dns-query"
            case .quad9: "https://dns.quad9.net/dns-query"
            case .adGuard: "https://dns.adguard-dns.com/dns-query"
            case .ali: "https://dns.alidns.com/dns-query"
            case .dnsPod: "https://doh.pub/dns-query"
            case .custom: nil
            }
        }

        var name: String { self == .custom ? hubText("自定义", "Custom") : rawValue }
    }

    private struct Measurement {
        let resolver: String
        let question: HubDNSQuestion
        let reply: HubDNSReply
        let milliseconds: Double
        let date: Date
    }

    @State private var resolver = Resolver.cloudflare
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
                    ForEach(Resolver.allCases) { option in Text(option.name).tag(option) }
                }
                if resolver == .custom {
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
                    .font(.footnote).foregroundStyle(.secondary)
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
                Section { Text(error).foregroundStyle(.secondary) }
            }
            if let result {
                Section(hubText("解析结果", "DNS answer")) {
                    LabeledContent(result.resolver, value: result.question.domain).privacySensitive()
                    LabeledContent(hubText("DNS 响应码", "DNS response code"), value: String(result.reply.code))
                    LabeledContent(hubText("请求耗时", "Request time"), value: hubMilliseconds(result.milliseconds))
                    LabeledContent(hubText("查询时间", "Checked"), value: result.date.formatted(date: .abbreviated, time: .standard))
                    ForEach(result.reply.addresses, id: \.self) { address in Text(address).font(.body.monospaced()) }
                }
            }
            Text(hubText("此页面测试独立请求路径。系统 DNS 和泄漏状态仍需在实际隧道路由中验证。", "This page tests an independent request path. System DNS and leaks require verification on the actual tunnel route."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle(hubText("DNS 解析检测", "DNS resolver checks"))
        .onDisappear { work?.cancel() }
    }

    private func query() {
        guard lastStart.map({ $0.duration(to: .now) >= .seconds(2) }) ?? true else {
            error = hubText("请间隔至少 2 秒再检测。", "Wait at least two seconds between queries.")
            return
        }
        let endpoint: URL
        let question: HubDNSQuestion
        do {
            endpoint = try HubSubscriptionParser.subscriptionURL(resolver.address ?? custom)
            question = try HubDNSQuestion(domain: domain, type: type)
        } catch {
            self.error = hubText("请输入有效的 HTTPS 地址和域名。", "Enter a valid HTTPS resolver URL and domain.")
            return
        }
        let name = resolver.name
        lastStart = .now
        result = nil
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
