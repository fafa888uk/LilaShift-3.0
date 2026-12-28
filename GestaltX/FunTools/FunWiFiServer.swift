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

    /// Per-upload cap (audit stability #8): this handler used
    /// to buffer the whole request in memory and silently cut
    /// the connection past 64 MB. Bodies now stream to disk,
    /// the cap is 1 GiB, and crossing it is answered with an
    /// explicit 413 plus a page event — never a silent drop.
    nonisolated static let maxUploadBytes = 1 << 30
    /// Headers alone never legitimately approach this.
    private nonisolated static let maxHeaderBytes = 1 << 20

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
            if let head = Self.splitHead(buffer) {
                // The head is complete — method, path and the
                // declared length are known — so the body phase
                // is decided on the main actor (PIN gate first)
                // instead of buffering the whole request here.
                let initialBody = buffer.subdata(in: head.bodyStart..<buffer.endIndex)
                Task { @MainActor in
                    self.beginBody(connection, head: head, initialBody: initialBody,
                                   isComplete: isComplete)
                }
                return
            }
            if buffer.count > Self.maxHeaderBytes {
                self.reject(connection, status: "431 Request Header Fields Too Large",
                            message: "Request headers are too large.")
                return
            }
            if isComplete || error != nil {
                if buffer.isEmpty { connection.cancel() }
                else if let request = Self.parse(buffer, final: true) {
                    Task { @MainActor in self.respond(request, on: connection) }
                } else { connection.cancel() }
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    /// Body phase, decided once the head is complete. The PIN
    /// gate runs BEFORE any body byte is accepted for storage:
    /// a streamed upload writes up to the cap to disk, and an
    /// unauthenticated LAN peer must not be able to make the
    /// app do that.
    private func beginBody(_ connection: NWConnection, head: Head,
                           initialBody: Data, isComplete: Bool) {
        let prefix = "/" + pin
        guard head.path == prefix || head.path.hasPrefix(prefix + "/") else {
            send(connection, status: "403 Forbidden", type: "text/plain",
                 body: Data("PIN required".utf8))
            return
        }
        let declared = head.headers["content-length"].flatMap(Int.init)
        guard let declared, declared > 0 else {
            // No declared body: what already arrived is the
            // whole request for practical purposes (GET and
            // friends). An undeclared body still arriving is
            // collected by the buffered remainder path, under
            // the same cap.
            if initialBody.isEmpty || isComplete {
                respond(Request(method: head.method, path: head.path,
                                headers: head.headers, body: initialBody),
                        on: connection)
            } else {
                receiveRemainder(connection, head: head, buffer: initialBody)
            }
            return
        }
        guard declared <= Self.maxUploadBytes else {
            rejectTooLarge(connection)
            return
        }
        // Stream the body to a scratch file; the request is
        // assembled only once every declared byte is on disk,
        // so phone-sized RAM never holds a computer-sized file.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("WiFiUpload-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: url) else {
            receiveRemainder(connection, head: head, buffer: initialBody)
            return
        }
        let sink = UploadSink(handle: handle, url: url, expected: declared)
        sink.append(initialBody)
        if sink.failed {
            sink.discard()
            reject(connection, status: "500 Internal Server Error",
                   message: "Could not store the upload on this device.")
        } else if sink.isFull {
            finishUpload(connection, head: head, sink: sink)
        } else if isComplete {
            sink.discard()
            reject(connection, status: "400 Bad Request",
                   message: "Upload ended before the declared length.")
        } else {
            receiveBody(connection, head: head, sink: sink)
        }
    }

    /// Buffered continuation for bodies without a declared
    /// length (and the fallback when a scratch file cannot be
    /// created). Still capped — crossing the cap is a 413,
    /// never a silent cut.
    private nonisolated func receiveRemainder(_ connection: NWConnection, head: Head, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > Self.maxUploadBytes {
                self.rejectTooLarge(connection)
                return
            }
            if isComplete || error != nil {
                let request = Request(method: head.method, path: head.path,
                                      headers: head.headers, body: buffer)
                Task { @MainActor in self.respond(request, on: connection) }
            } else {
                self.receiveRemainder(connection, head: head, buffer: buffer)
            }
        }
    }

    private nonisolated func receiveBody(_ connection: NWConnection, head: Head, sink: UploadSink) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
            [weak self] data, _, isComplete, error in
            guard let self else { sink.discard(); connection.cancel(); return }
            if let data { sink.append(data) }
            if sink.failed {
                sink.discard()
                self.reject(connection, status: "500 Internal Server Error",
                            message: "Could not store the upload on this device.")
            } else if sink.isFull {
                self.finishUpload(connection, head: head, sink: sink)
            } else if isComplete || error != nil {
                sink.discard()
                self.reject(connection, status: "400 Bad Request",
                            message: "Upload ended before the declared length.")
            } else {
                self.receiveBody(connection, head: head, sink: sink)
            }
        }
    }

    private nonisolated func finishUpload(_ connection: NWConnection, head: Head, sink: UploadSink) {
        sink.finish()
        let request = Request(method: head.method, path: head.path,
                              headers: head.headers, body: Data(), bodyFileURL: sink.url)
        Task { @MainActor in
            self.respond(request, on: connection)
            try? FileManager.default.removeItem(at: sink.url)
        }
    }

    /// An explicit refusal: an HTTP status with the reason in
    /// the body, plus (when given) a page event, before the
    /// connection closes.
    private nonisolated func reject(_ connection: NWConnection, status: String,
                                    message: String, event: String? = nil) {
        if let event {
            Task { @MainActor in self.lastEvent = event }
        }
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\n"
            + "Content-Length: \(message.utf8.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + Data(message.utf8),
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    private nonisolated func rejectTooLarge(_ connection: NWConnection) {
        reject(connection, status: "413 Payload Too Large",
               message: "File too large: one upload may be at most \(Self.maxUploadBytes / (1024 * 1024)) MB.",
               event: LilaCopy.localized(
                   "收到超过上限的大文件，已拒绝（单个文件上限 \(Self.maxUploadBytes / (1024 * 1024)) MB）。",
                   "An oversized file was refused (the per-file limit is \(Self.maxUploadBytes / (1024 * 1024)) MB)."))
    }

    /// Streaming body store for one upload: bytes land on disk
    /// as they arrive and only the declared length is kept.
    private final class UploadSink: @unchecked Sendable {
        let url: URL
        let expected: Int
        private let handle: FileHandle
        private(set) var received = 0
        private(set) var failed = false

        init(handle: FileHandle, url: URL, expected: Int) {
            self.handle = handle
            self.url = url
            self.expected = expected
        }

        func append(_ data: Data) {
            guard !data.isEmpty, !failed else { return }
            do {
                try handle.write(contentsOf: data)
                received += data.count
            } catch {
                failed = true
            }
        }

        var isFull: Bool { received >= expected }

        /// Trims anything past the declared length (a pipelined
        /// peer cannot extend the stored body) and closes.
        func finish() {
            try? handle.truncate(atOffset: UInt64(expected))
            try? handle.close()
        }

        func discard() {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
        }
    }

    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
        /// Set when the body was streamed to disk instead of
        /// buffered; `body` is empty then and consumers read
        /// the file (memory-mapped) instead.
        var bodyFileURL: URL? = nil
    }

    /// A parsed request head: everything known before the
    /// body arrives.
    struct Head: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        /// Offset in the accumulated buffer where the body starts.
        let bodyStart: Int
    }

    /// Parses only the request head; nil while the headers
    /// are still incomplete.
    nonisolated static func splitHead(_ data: Data) -> Head? {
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
        return Head(method: String(parts[0]), path: String(parts[1]),
                    headers: headers, bodyStart: headerEnd.upperBound)
    }

    /// Returns nil while headers/body are still incomplete.
    nonisolated static func parse(_ data: Data, final: Bool = false) -> Request? {
        guard let head = splitHead(data) else { return nil }
        let body = data.subdata(in: head.bodyStart..<data.endIndex)
        if let lengthText = head.headers["content-length"], let length = Int(lengthText) {
            guard body.count >= length || final else { return nil }
            return Request(method: head.method, path: head.path,
                           headers: head.headers,
                           body: body.prefix(length))
        }
        return Request(method: head.method, path: head.path,
                       headers: head.headers, body: body)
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
                lastEvent = LilaCopy.localized("已收到文件：\(name)", "Received file: \(name)")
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
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attributes[.type] as? FileAttributeType) == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            send(connection, status: "404 Not Found", type: "text/plain",
                 body: Data("Not found".utf8))
            return
        }
        let encoded = name.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? name
        Self.streamFile(url: url, size: size, encodedName: encoded, on: connection)
    }

    /// Sends a file in bounded chunks (audit stability #8):
    /// the whole file used to be read into memory first, so
    /// sharing one large file spiked memory by its full size.
    private nonisolated static func streamFile(url: URL, size: Int64,
                                               encodedName: String,
                                               on connection: NWConnection) {
        var head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
        head += "Content-Length: \(size)\r\nConnection: close\r\n"
        head += "Content-Disposition: attachment; filename*=UTF-8''\(encodedName)\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in
            guard let handle = try? FileHandle(forReadingFrom: url) else {
                connection.cancel()
                return
            }
            streamNextChunk(handle: handle, connection: connection)
        })
    }

    private nonisolated static func streamNextChunk(handle: FileHandle, connection: NWConnection) {
        let chunk: Data
        do {
            chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }
        if chunk.isEmpty {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { error in
            if error != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            streamNextChunk(handle: handle, connection: connection)
        })
    }

    /// Minimal multipart/form-data extraction: first file part.
    private func saveUpload(_ request: Request) -> String? {
        guard let contentType = request.headers["content-type"],
              let boundaryRange = contentType.range(of: "boundary=") else { return nil }
        let boundary = String(contentType[boundaryRange.upperBound...])
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        guard !boundary.isEmpty else { return nil }
        // Streamed uploads arrive as a file: read it mapped,
        // so the extraction below never holds it in RAM whole.
        let body: Data
        if let fileURL = request.bodyFileURL {
            guard let mapped = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else { return nil }
            body = mapped
        } else {
            body = request.body
        }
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
        <p>Max file size: \(Self.maxUploadBytes / (1024 * 1024)) MB</p>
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
