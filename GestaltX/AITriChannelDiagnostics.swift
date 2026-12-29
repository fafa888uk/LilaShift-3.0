// SPDX-License-Identifier: GPL-3.0-only
//
//  AITriChannelDiagnostics.swift
//  Line I1 / T-07: Apple Intelligence three-channel diagnostics
//  (baseline / network / runtime), each item pass/warn/fail,
//  with the primary blocker identified and a routed action.
//
//  Organisation ported from 3106 v3.2.14 (QuinnTangO/3106,
//  GPL-3.0) Features/DiagFX/DGZAICore.swift; the observations
//  are LilaShift's own probes (LiveGestaltProbe, the locale,
//  a real TLS probe of the Siri/AI gateways, ModelCacheProbe
//  and free-storage measurement). Channel states are reported
//  exactly as measured — a channel that could not be probed is
//  "unknown", never "pass". See Licenses/ThirdPartyNotices.txt.

import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum AITriCheckStatus: String, CaseIterable, Equatable, Sendable {
    case pass, warn, fail, unknown

    var severity: Int {
        switch self {
        case .pass: return 0
        case .unknown: return 1
        case .warn: return 2
        case .fail: return 3
        }
    }

    static func worst(_ statuses: [AITriCheckStatus]) -> AITriCheckStatus {
        if statuses.contains(.fail) { return .fail }
        if statuses.contains(.warn) { return .warn }
        if statuses.contains(.pass) { return .pass }
        return .unknown
    }

    var title: String {
        switch self {
        case .pass: return L("Pass")
        case .warn: return L("Warning")
        case .fail: return L("Fail")
        case .unknown: return L("Unknown")
        }
    }
}

enum AITriAction: String, CaseIterable, Equatable, Sendable {
    case none
    case openRegionSettings
    case respring
    case runNetworkProbe
    case retryGrant

    var title: String {
        switch self {
        case .none: return ""
        case .openRegionSettings: return L("Open region settings")
        case .respring: return L("Refresh SpringBoard")
        case .runNetworkProbe: return L("Run the network probe again")
        case .retryGrant: return L("Retry the access grant")
        }
    }
}

enum AITriChannelID: String, CaseIterable, Equatable, Sendable {
    case baseline, network, runtime

    var title: String {
        switch self {
        case .baseline: return L("Baseline channel")
        case .network: return L("Network channel")
        case .runtime: return L("Runtime channel")
        }
    }
}

struct AITriItem: Identifiable, Equatable, Sendable {
    let id: String
    let channel: AITriChannelID
    let title: String
    let status: AITriCheckStatus
    let detail: String
    let action: AITriAction
}

struct AITriChannelResult: Identifiable, Equatable, Sendable {
    let id: AITriChannelID
    let status: AITriCheckStatus
    let items: [AITriItem]
}

struct AITriSummary: Equatable, Sendable {
    let channels: [AITriChannelResult]
    let primaryBlocker: AITriItem?

    var overall: AITriCheckStatus {
        AITriCheckStatus.worst(channels.map(\.status))
    }
}

enum AITriChannelDiagnostics {
    /// Pure evaluation from collected observations. A missing
    /// observation (nil) yields `.unknown`, never a guess.
    static func evaluate(
        liveRegionCode: String?,
        localeRegion: String?,
        greenTeaLocked: Bool?,
        siriHubEnabled: Bool?,
        guzzoniTLS: Bool?,
        maskAPITLS: Bool?,
        modelAssetsReadable: Bool?,
        modelAssetsFound: Bool?,
        freeBytes: Int64?
    ) -> AITriSummary {
        var baseline: [AITriItem] = []
        if let code = liveRegionCode {
            baseline.append(AITriItem(
                id: "region", channel: .baseline, title: L("Live region code"),
                status: (code == "CH" || code == "ZA") ? .fail : .pass,
                detail: code,
                action: (code == "CH" || code == "ZA") ? .openRegionSettings : .none))
        } else {
            baseline.append(AITriItem(
                id: "region", channel: .baseline, title: L("Live region code"),
                status: .unknown, detail: L("The live value could not be read."),
                action: .retryGrant))
        }
        if let locked = greenTeaLocked {
            baseline.append(AITriItem(
                id: "greentea", channel: .baseline, title: L("Mainland green-tea gate"),
                status: locked ? .fail : .pass,
                detail: locked ? L("Factory-restricted on this device")
                               : L("Not locked"),
                action: locked ? .openRegionSettings : .none))
        } else {
            baseline.append(AITriItem(
                id: "greentea", channel: .baseline, title: L("Mainland green-tea gate"),
                status: .unknown, detail: L("The live value could not be read."),
                action: .retryGrant))
        }
        if let region = localeRegion {
            baseline.append(AITriItem(
                id: "locale", channel: .baseline, title: L("System locale region"),
                status: region == "CN" ? .warn : .pass,
                detail: region,
                action: region == "CN" ? .openRegionSettings : .none))
        }
        if let hub = siriHubEnabled {
            baseline.append(AITriItem(
                id: "sirihub", channel: .baseline, title: L("Siri home hub routing"),
                status: hub ? .fail : .pass,
                detail: hub ? L("Enabled — this can freeze Siri")
                            : L("Not enabled"),
                action: hub ? .respring : .none))
        }

        var network: [AITriItem] = []
        network.append(tlsItem(id: "guzzoni", title: L("Siri gateway TLS (guzzoni)"),
                               ok: guzzoniTLS))
        network.append(tlsItem(id: "maskapi", title: L("Private relay TLS (mask-api)"),
                               ok: maskAPITLS))

        var runtime: [AITriItem] = []
        if let readable = modelAssetsReadable {
            runtime.append(AITriItem(
                id: "assets-readable", channel: .runtime,
                title: L("On-device model asset containers readable"),
                status: readable ? .pass : .warn,
                detail: readable ? L("Readable") : L("Not readable"),
                action: readable ? .none : .retryGrant))
        } else {
            runtime.append(AITriItem(
                id: "assets-readable", channel: .runtime,
                title: L("On-device model asset containers readable"),
                status: .unknown, detail: L("The probe could not answer."),
                action: .retryGrant))
        }
        if let found = modelAssetsFound {
            runtime.append(AITriItem(
                id: "assets-found", channel: .runtime,
                title: L("Model / transcription caches present"),
                status: found ? .pass : .warn,
                detail: found ? L("Present") : L("Nothing downloaded yet"),
                action: .none))
        }
        if let freeBytes {
            let sufficient = freeBytes >= 4 * 1024 * 1024 * 1024
            runtime.append(AITriItem(
                id: "storage", channel: .runtime, title: L("Free storage"),
                status: sufficient ? .pass : .warn,
                detail: ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file),
                action: .none))
        }

        let channels = [
            AITriChannelResult(id: .baseline,
                               status: AITriCheckStatus.worst(baseline.map(\.status)),
                               items: baseline),
            AITriChannelResult(id: .network,
                               status: AITriCheckStatus.worst(network.map(\.status)),
                               items: network),
            AITriChannelResult(id: .runtime,
                               status: AITriCheckStatus.worst(runtime.map(\.status)),
                               items: runtime),
        ]
        let blocker = channels.flatMap(\.items)
            .filter { $0.status == .fail }
            .sorted { $0.channel.rawValue < $1.channel.rawValue }
            .first
        return AITriSummary(channels: channels, primaryBlocker: blocker)
    }

    private static func tlsItem(id: String, title: String, ok: Bool?) -> AITriItem {
        switch ok {
        case .some(true):
            return AITriItem(id: id, channel: .network, title: title,
                             status: .pass, detail: L("TLS handshake succeeded"),
                             action: .none)
        case .some(false):
            return AITriItem(id: id, channel: .network, title: title,
                             status: .fail, detail: L("TLS handshake failed"),
                             action: .runNetworkProbe)
        case .none:
            return AITriItem(id: id, channel: .network, title: title,
                             status: .unknown, detail: L("Not probed yet"),
                             action: .runNetworkProbe)
        }
    }

    /// One real TLS handshake against a gateway host. Returns
    /// nil when the probe itself could not run.
    static func probeTLS(host: String) async -> Bool? {
        guard let url = URL(string: "https://\(host)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 6
        do {
            _ = try await URLSession.shared.data(for: request)
            return true
        } catch let error as URLError {
            // A TLS-level failure is a measured failure; a
            // no-route / offline device means the probe could
            // not answer at all.
            switch error.code {
            case .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasBadDate, .serverCertificateNotYetValid:
                return false
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .timedOut, .dnsLookupFailed:
                return nil
            default:
                return false
            }
        } catch {
            return nil
        }
    }

    /// Collects every observation from the live probes and
    /// evaluates the summary.
    static func run() async -> AITriSummary {
        let region = LiveGestaltProbe.queryString(GestaltKeys.regionCode)
        let greenTea = LiveGestaltProbe.queryBool("green-tea")
        let hub = LiveGestaltProbe.queryBool(GestaltBootSafetyPolicy.CapabilityKey.siriHub)
        let guzzoni = await probeTLS(host: "guzzoni.apple.com")
        let mask = await probeTLS(host: "mask-api.icloud.com")
        let probeItems = ModelCacheProbe.probe()
        let readable = probeItems.isEmpty ? nil : probeItems.contains { $0.accessible }
        let found = probeItems.isEmpty ? nil : probeItems.contains { $0.fileCount > 0 }
        let free = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? nil
        return evaluate(
            liveRegionCode: region,
            localeRegion: Locale.current.region?.identifier,
            greenTeaLocked: greenTea.map { !$0 },
            siriHubEnabled: hub,
            guzzoniTLS: guzzoni,
            maskAPITLS: mask,
            modelAssetsReadable: readable,
            modelAssetsFound: found,
            freeBytes: free.map { Int64($0) })
    }
}

// MARK: - Page (diagnostics area; also hosts the 2-33 import)

struct AITriChannelDiagnosticsView: View {
    @State private var summary: AITriSummary?
    @State private var isRunning = false
    @State private var report: AIReportSummary?
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        List {
            Section {
                Text(L("Three channels are checked separately: the on-device baseline (region and gates), the network path to Apple's AI gateways, and the runtime assets. The first failing item is named as the primary blocker, with the action that addresses it. A channel that cannot be probed is reported as unknown, never as passing."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Run tri-channel check")) { run() }
                    .disabled(isRunning)
                if isRunning { ProgressView() }
            } header: {
                Text(L("AI Tri-Channel Diagnostics"))
            }
            if let summary {
                if let blocker = summary.primaryBlocker {
                    Section {
                        Text(String(format: L("Primary blocker: %@ (%@)"),
                                    blocker.title, blocker.channel.title))
                            .font(.headline)
                        Text(blocker.detail).font(.subheadline).foregroundStyle(.secondary)
                        if blocker.action != .none {
                            Text(String(format: L("Suggested action: %@"), blocker.action.title))
                                .font(.subheadline)
                        }
                    } header: {
                        Text(L("Primary blocker"))
                    }
                }
                ForEach(summary.channels) { channel in
                    Section {
                        ForEach(channel.items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.subheadline)
                                    Text(item.detail)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(item.status.title)
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    } header: {
                        Text("\(channel.id.title) · \(channel.status.title)")
                    }
                }
            }
            Section {
                Button(L("Import Apple Intelligence report (JSON)")) { importing = true }
                if let report {
                    LabeledContent(L("Requests"), value: "\(report.requests.count)")
                    LabeledContent(L("On-device"), value: "\(report.onDeviceCount)")
                    LabeledContent("Apple PCC", value: "\(report.pccCount)")
                    if let code = report.reportedCountryCode {
                        LabeledContent(L("Country code in the report"), value: code)
                    }
                    ForEach(report.requests.prefix(20)) { request in
                        HStack {
                            Text(request.useCase).font(.caption).lineLimit(1)
                            Spacer()
                            Text(request.isPCC ? "Apple PCC" : L("On-device"))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                if let importError {
                    Text(importError).font(.subheadline).foregroundStyle(.orange)
                }
            } header: {
                Text(L("Offline report import"))
            } footer: {
                Text(L("The report is parsed on this device only; nothing is uploaded. A country code inside the report is the report's own claim — the live measured code is the baseline channel above."))
            }
        }
        .navigationTitle(L("AI Tri-Channel Diagnostics"))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                report = try AIReportImport.parse(
                    data: Data(contentsOf: url), fileName: url.lastPathComponent)
                importError = nil
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private func run() {
        isRunning = true
        Task {
            summary = await AITriChannelDiagnostics.run()
            isRunning = false
        }
    }
}
