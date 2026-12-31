// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation
import Network
import UIKit

/// An unsigned document-font profile never needs an upload. There is one
/// exact download URL; no routes for file names, settings or arbitrary data.
struct FontProfileRequest: Sendable {
    static let headerLimit = 8192
    let port: UInt16
    private let name = UUID().uuidString.lowercased()
    var authority: String { "127.0.0.1:\(port)" }
    var path: String { "/\(name).mobileconfig" }
    var url: URL? { URL(string: "http://\(authority)\(path)") }

    func accepts(_ bytes: Data) -> Bool {
        guard bytes.count <= Self.headerLimit, !bytes.contains(0),
              bytes.suffix(4) == Data("\r\n\r\n".utf8),
              let header = String(data: bytes.dropLast(4), encoding: .utf8) else { return false }
        let lines = header.components(separatedBy: "\r\n")
        guard lines.first == "GET \(path) HTTP/1.1" else { return false }
        var host: String?
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), !line.hasPrefix(" "), !line.hasPrefix("\t") else {
                return false
            }
            let key = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch key {
            case "host":
                guard host == nil else { return false }
                host = value
            case "origin", "transfer-encoding": return false
            case "range" where value != "bytes=0-": return false
            case "content-length" where value != "0": return false
            default: break
            }
        }
        return host == authority
    }

    static func responseHeader(bytes: Int) -> Data {
        Data(["HTTP/1.1 200 OK",
              "Content-Type: application/x-apple-aspen-config",
              "Content-Disposition: attachment; filename=\"LilaShift-Font.mobileconfig\"",
              "Content-Length: \(bytes)", "Cache-Control: no-store, private",
              "Accept-Ranges: none", "X-Content-Type-Options: nosniff", "Referrer-Policy: no-referrer",
              "Connection: close", "", ""].joined(separator: "\r\n").utf8)
    }
}

@MainActor
final class FontProfileHandoff: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var note: String?

    private let queue = DispatchQueue(label: "app.lilashift.font-profile", qos: .userInitiated)
    private var listener: NWListener?
    private var peers: [ObjectIdentifier: NWConnection] = [:]
    private var request: FontProfileRequest?
    private var payload: Data?
    private var expiry: Task<Void, Never>?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private var run: UUID?
    private let open: @MainActor (URL) async -> Bool

    init(open: @escaping @MainActor (URL) async -> Bool = { url in
        await UIApplication.shared.open(url, options: [:])
    }) {
        self.open = open
    }

    private var alternative: String {
        LilaCopy.localized("本机浏览器交接未完成。可重试，或导出字体描述文件。", "Browser handoff did not finish. Retry or export the font profile.")
    }

    func start(_ profile: DocumentFontProfile) {
        guard !active, !profile.data.isEmpty else { return }
        let id = UUID()
        run = id
        active = true
        note = LilaCopy.localized("正在准备本机下载…", "Preparing local download…")
        payload = profile.data
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .loopback
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let server = try NWListener(using: parameters)
            listener = server
            server.newConnectionHandler = { [weak self] peer in
                Task { @MainActor in
                    guard let self, self.run == id, self.request != nil, self.peers.count < 4,
                          case let .hostPort(.ipv4(address), _) = peer.endpoint,
                          address.rawValue == Data([127, 0, 0, 1]) else { peer.cancel(); return }
                    self.peers[ObjectIdentifier(peer)] = peer
                    peer.start(queue: self.queue)
                    self.receive(peer, previous: Data(), id: id)
                }
            }
            server.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, self.run == id else { return }
                    switch state {
                    case .ready: self.openPage(id)
                    case .failed: self.finish(self.alternative)
                    default: break
                    }
                }
            }
            expiry = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(25)) } catch { return }
                guard let self, self.run == id else { return }
                self.finish(self.alternative)
            }
            server.start(queue: queue)
        } catch { finish(alternative) }
    }

    private func openPage(_ id: UUID) {
        guard request == nil, payload != nil else { return }
        guard let port = listener?.port?.rawValue, port > 0 else { finish(alternative); return }
        let job = FontProfileRequest(port: port)
        guard let url = job.url else { finish(alternative); return }
        request = job
        note = LilaCopy.localized("在浏览器中确认下载，再到「设置」核对并安装。", "Allow the download in the browser, then review and install in Settings.")
        background = UIApplication.shared.beginBackgroundTask(withName: "Document font transfer") { [weak self] in
            Task { @MainActor in
                guard let self, self.run == id else { return }
                self.finish(self.alternative)
            }
        }
        Task { @MainActor [weak self, open] in
            guard self?.run == id else { return }
            let opened = await open(url)
            guard let self, self.run == id, !opened else { return }
            self.finish(self.alternative)
        }
    }

    private func discard(_ peer: NWConnection) {
        peers[ObjectIdentifier(peer)] = nil
        peer.cancel()
    }

    private func receive(_ peer: NWConnection, previous: Data, id: UUID) {
        peer.receive(minimumIncompleteLength: 1,
                     maximumLength: FontProfileRequest.headerLimit - previous.count) { [weak self, weak peer] data, _, ended, error in
            Task { @MainActor in
                guard let self, let peer, self.run == id else { return }
                guard let job = self.request, let content = self.payload, error == nil, let data, !data.isEmpty else {
                    self.discard(peer)
                    return
                }
                let buffer = previous + data
                guard buffer.range(of: Data("\r\n\r\n".utf8)) != nil else {
                    if !ended, buffer.count < FontProfileRequest.headerLimit {
                        self.receive(peer, previous: buffer, id: id)
                    } else { self.discard(peer) }
                    return
                }
                guard job.accepts(buffer) else { self.discard(peer); return }
                self.request = nil
                self.payload = nil
                self.listener?.cancel()
                peer.send(content: FontProfileRequest.responseHeader(bytes: content.count),
                          completion: .contentProcessed { _ in })
                peer.send(content: content, contentContext: .finalMessage, isComplete: true,
                          completion: .contentProcessed { [weak self] error in
                    Task { @MainActor in
                        guard let self, self.run == id else { return }
                        let sent = LilaCopy.localized("已发送给浏览器。允许下载后，请在 8 分钟内前往「设置 → 已下载描述文件」确认。实际安装以系统和文档应用为准。",
                            "Sent to the browser. After allowing the download, review Profile Downloaded in Settings within eight minutes. Check installation in Settings and your document app.")
                        self.finish(error == nil ? sent : self.alternative)
                    }
                })
            }
        }
    }

    func cancel() {
        if active { finish(LilaCopy.localized("本机下载已停止。", "Local download stopped.")) }
    }

    func clearNotice() {
        if !active { note = nil }
    }

    private func finish(_ result: String) {
        run = nil
        request = nil
        payload = nil
        expiry?.cancel()
        expiry = nil
        listener?.cancel()
        listener = nil
        for peer in peers.values { peer.cancel() }
        peers.removeAll()
        if background != .invalid {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
        note = result
        active = false
    }
}
