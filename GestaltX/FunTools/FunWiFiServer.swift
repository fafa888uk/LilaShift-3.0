// SPDX-License-Identifier: GPL-3.0-only
// Wi-Fi file sharing: a minimal local-network HTTP server over
// NWListener. Serves only the app's Documents/WiFiShare folder,
// gated by a one-time PIN in the URL path, and stops when the
// page disappears. Uploads land in the same folder with a
// sanitized name; nothing outside that folder is reachable.
import Combine
import Foundation
import Network

@MainActor
final class FunWiFiServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var address: String?
    @Published private(set) var pin = ""
    @Published private(set) var lastEvent: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "lilashift.funtools.wifi")

    var folder: URL { FunToolsPaths.shareFolder }

    func start() {
        guard !isRunning else { return }
        do {
            try FunToolsPaths.ensure(folder)
            pin = String(format: "%06d", Int.random(in: 0...999_999))
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isRunning = true
                        if let port = listener.port?.rawValue,
                           let ip = Self.localIPAddress() {
                            self.address = "http://\(ip):\(port)/\(self.pin)/"
                        } else {
                            self.address = nil
                            self.lastEvent = LilaCopy.localized(
                                "已启动，但没读到局域网地址（请确认已连 Wi-Fi）。",
                                "Running, but no LAN address found (check Wi-Fi).")
                        }
                    case .failed(let error):
                        self.isRunning = false
                        self.lastEvent = error.localizedDescription
                    case .cancelled:
                        self.isRunning = false
                        self.address = nil
                    default:
                        break
                    }
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            lastEvent = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        address = nil
        pin = ""
    }

    func files() -> [FunFileEntry] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map { name in
            let size = (try? FileManager.default.attributesOfItem(
                atPath: folder.appendingPathComponent(name).path))?[.size] as? NSNumber
            return FunFileEntry(relativePath: name, size: size?.int64Value ?? 0)
        }
    }

    static func localIPAddress() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        var fallback: String?
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                              &host, socklen_t(host.count), nil, 0,
                              NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if name == "en0" { return ip }
            if fallback == nil, !ip.hasPrefix("127.") { fallback = ip }
        }
        return fallback
    }

    // MARK: - HTTP handling (one request per connection)

    private nonisolated func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private nonisolated func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                Task { @MainActor in self.respond(request, on: connection) }
            } else if buffer.count > 64 * 1024 * 1024 {
                connection.cancel()
            } else if isComplete || error != nil {
                if buffer.isEmpty { connection.cancel() }
                else if let request = Self.parse(buffer, final: true) {
                    Task { @MainActor in self.respond(request, on: connection) }
                } else { connection.cancel() }
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    /// Returns nil while headers/body are still incomplete.
    nonisolated static func parse(_ data: Data, final: Bool = false) -> Request? {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else {
            return nil
        }
        let headerData = data.subdata(in: data.startIndex..<headerEnd.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let first = lines.first else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].lowercased()
                let value = line[line.index(after: colon)...]
                    .trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }
        let bodyStart = headerEnd.upperBound
        let body = data.subdata(in: bodyStart..<data.endIndex)
        if let lengthText = headers["content-length"], let length = Int(lengthText) {
            guard body.count >= length || final else { return nil }
            return Request(method: String(parts[0]), path: String(parts[1]),
                           headers: headers,
                           body: body.prefix(length))
        }
        return Request(method: String(parts[0]), path: String(parts[1]),
                       headers: headers, body: body)
    }

    private func respond(_ request: Request, on connection: NWConnection) {
        let prefix = "/" + pin
        guard request.path == prefix || request.path.hasPrefix(prefix + "/") else {
            send(connection, status: "403 Forbidden", type: "text/plain",
                 body: Data("PIN required".utf8))
            return
        }
        let rest = String(request.path.dropFirst(prefix.count))
        switch (request.method, rest) {
        case ("GET", ""), ("GET", "/"):
            send(connection, status: "200 OK", type: "text/html; charset=utf-8",
                 body: Data(indexHTML().utf8))
        case ("POST", "/upload"):
            if let name = saveUpload(request) {
                lastEvent = LilaCopy.localized(LilaCopy.format("已收到文件：%@", "Received file: %@", [name]))
                send(connection, status: "200 OK", type: "text/html; charset=utf-8",
                     body: Data(indexHTML(note: name).utf8))
            } else {
                send(connection, status: "400 Bad Request", type: "text/plain",
                     body: Data("Upload failed".utf8))
            }
        case ("GET", let path) where path.hasPrefix("/file/"):
            let name = String(path.dropFirst("/file/".count))
                .removingPercentEncoding ?? ""
            serveFile(name: name, on: connection)
        default:
            send(connection, status: "404 Not Found", type: "text/plain",
                 body: Data("Not found".utf8))
        }
    }

    private func serveFile(name: String, on connection: NWConnection) {
        // Single path component only: no traversal, no hidden files.
        guard !name.isEmpty, !name.contains("/"), !name.contains(".."),
              !name.hasPrefix(".") else {
            send(connection, status: "403 Forbidden", type: "text/plain",
                 body: Data("Forbidden".utf8))
            return
        }
        let url = folder.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else {
            send(connection, status: "404 Not Found", type: "text/plain",
                 body: Data("Not found".utf8))
            return
        }
        let encoded = name.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? name
        send(connection, status: "200 OK", type: "application/octet-stream",
             body: data,
             extraHeaders: ["Content-Disposition: attachment; filename*=UTF-8''\(encoded)"])
    }

    /// Minimal multipart/form-data extraction: first file part.
    private func saveUpload(_ request: Request) -> String? {
        guard let contentType = request.headers["content-type"],
              let boundaryRange = contentType.range(of: "boundary=") else { return nil }
        let boundary = String(contentType[boundaryRange.upperBound...])
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        guard !boundary.isEmpty else { return nil }
        let body = request.body
        guard let nameRange = body.range(of: Data("filename=\"".utf8)) else { return nil }
        let afterName = body.subdata(in: nameRange.upperBound..<body.endIndex)
        guard let quote = afterName.firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        let rawName = String(decoding: afterName[..<quote], as: UTF8.self)
        let name = (rawName as NSString).lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
        guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
        guard let headerEnd = body.range(of: Data("\r\n\r\n".utf8),
                                         in: nameRange.upperBound..<body.endIndex)
        else { return nil }
        let payloadStart = headerEnd.upperBound
        let terminator = Data(("\r\n--" + boundary).utf8)
        guard let payloadEnd = body.range(of: terminator,
                                          in: payloadStart..<body.endIndex)
        else { return nil }
        let payload = body.subdata(in: payloadStart..<payloadEnd.lowerBound)
        var target = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            let stamp = Int(Date().timeIntervalSince1970)
            target = folder.appendingPathComponent("\(stamp)-\(name)")
        }
        do {
            try payload.write(to: target, options: .atomic)
            return target.lastPathComponent
        } catch {
            return nil
        }
    }

    private func indexHTML(note: String? = nil) -> String {
        let rows = files().map { file in
            let encoded = file.relativePath.addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed) ?? file.relativePath
            return "<li><a href=\"/\(pin)/file/\(encoded)\">\(Self.escape(file.relativePath))</a> (\(FunToolsPaths.bytes(file.size)))</li>"
        }.joined()
        let noteHTML = note.map { "<p>Received: \(Self.escape($0))</p>" } ?? ""
        return """
        <!doctype html><meta charset="utf-8">
        <title>LilaShift Wi-Fi Share</title>
        <h1>LilaShift Wi-Fi Share</h1>\(noteHTML)
        <form method="post" enctype="multipart/form-data" action="/\(pin)/upload">
        <input type="file" name="file"><button type="submit">Upload</button></form>
        <ul>\(rows)</ul>
        """
    }

    private nonisolated static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private nonisolated func send(_ connection: NWConnection, status: String,
                                  type: String, body: Data,
                                  extraHeaders: [String] = []) {
        var head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n"
        for header in extraHeaders { head += header + "\r\n" }
        head += "\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
