// SPDX-License-Identifier: GPL-3.0-only
// Wi-Fi file sharing: a local-network HTTP server over NWListener.
//
// Two modes share one server:
// - Folder mode (the original behaviour): only the app's
//   Documents/WiFiShare folder is served, uploads land in the
//   same folder, and the server stops when the page disappears.
// - Full browsing mode (W-19 / 2-35): any folder the file
//   browser can show may be shared — browse subfolders, download
//   files, download a folder as a ZIP (2 GiB cap), and optional
//   uploads into the folder being viewed.
//
// Both modes are gated by a PIN sent as HTTP Basic Auth (the
// PIN is the password; any user name is accepted). The PIN is
// either random per start, or a fixed PIN stored in the
// Keychain — the page picks. The legacy PIN-in-path URL form
// (`/<pin>/…`) is still accepted so old bookmarks keep working
// in folder mode. Transfers stream in 64 KB chunks; nothing is
// loaded whole into memory. Uploads and ZIP entries never
// overwrite: a taken name is sequenced (`name (1).ext`, …).
// The transport is plain HTTP on the local network — the page
// says plainly that it is not encrypted.
import Combine
import Foundation
import Network
import ZIPFoundation

/// PIN handling for the Wi-Fi share: random per start, or a
/// fixed PIN persisted in the Keychain.
enum FunWiFiPINMode: String, CaseIterable, Sendable {
    case randomPerStart
    case fixed
}

/// Pure, testable share policy: Basic-Auth parsing, PIN
/// comparison, path containment, name sequencing and budgets.
enum FunWiFiSharePolicy {
    /// Streaming chunk size for downloads (64 KB).
    static let chunkSize = 64 * 1024
    /// Folder ZIP budget: 2 GiB of source bytes per archive.
    static let zipBudgetBytes: Int64 = 2 * 1_024 * 1_024 * 1_024
    /// File-count ceiling for one folder ZIP.
    static let zipMaximumFiles = 100_000

    /// Extracts the password from an `Authorization: Basic …`
    /// header value. The user name is ignored by design (the
    /// PIN alone is the credential); a value without a colon
    /// is treated as the PIN itself.
    static func basicAuthPIN(header: String?) -> String? {
        guard let header, header.lowercased().hasPrefix("basic ") else { return nil }
        let encoded = String(header.dropFirst("basic ".count))
            .trimmingCharacters(in: .whitespaces)
        guard let data = Data(base64Encoded: encoded),
              let decoded = String(data: data, encoding: .utf8) else { return nil }
        if let colon = decoded.firstIndex(of: ":") {
            return String(decoded[decoded.index(after: colon)...])
        }
        return decoded
    }

    /// Constant-time string equality for credential
    /// comparison: the loop always walks the longer input so
    /// the comparison does not leak the matching prefix
    /// length through timing.
    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = x.count ^ y.count
        for i in 0..<max(x.count, y.count) {
            let xi: UInt8 = i < x.count ? x[i] : 0
            let yi: UInt8 = i < y.count ? y[i] : 0
            diff |= Int(xi ^ yi)
        }
        return diff == 0
    }

    /// True when the request carries the share PIN, either as
    /// Basic Auth or as the legacy first path component. The
    /// path form puts the PIN in URLs (browser history, proxy
    /// logs, screenshots), so full-browse shares — an
    /// arbitrary user-picked folder — do not accept it.
    static func isAuthorized(pin: String, authorizationHeader: String?,
                             path: String, allowPathPIN: Bool = true) -> Bool {
        guard !pin.isEmpty else { return false }
        if let presented = basicAuthPIN(header: authorizationHeader),
           constantTimeEqual(presented, pin) { return true }
        guard allowPathPIN else { return false }
        guard path.hasPrefix("/") else { return false }
        let rest = path.dropFirst(1)
        let first = rest.prefix(while: { $0 != "/" })
        guard constantTimeEqual(String(first), pin) else { return false }
        // The PIN must be the whole first component: the path
        // is exactly /<pin> or /<pin>/...
        return rest.count == first.count || rest.dropFirst(first.count).hasPrefix("/")
    }
    }

    /// Strips the legacy `/<pin>` path prefix when present.
    static func routePath(pin: String, path: String) -> String {
        if path == "/" + pin { return "/" }
        if path.hasPrefix("/" + pin + "/") {
            return String(path.dropFirst(pin.count + 1))
        }
        return path
    }

    /// True when `path` is the share root itself or strictly
    /// below it (component-wise, so a sibling sharing a string
    /// prefix never passes). Both sides are standardized first.
    static func isContained(path: String, root: String) -> Bool {
        let p = (path as NSString).standardizingPath
        let r = (root as NSString).standardizingPath
        return p == r || p.hasPrefix(r + "/")
    }

    /// Resolves a percent-decoded relative route inside the
    /// root, or returns nil when it escapes, is absolute, or
    /// names a hidden component.
    static func resolve(root: URL, relativePath: String) -> URL? {
        guard !relativePath.hasPrefix("/") else { return nil }
        let components = relativePath.split(separator: "/").map(String.init)
        for component in components {
            if component == ".." || component == "." || component.hasPrefix(".") {
                return nil
            }
        }
        var url = root
        for component in components { url.appendPathComponent(component) }
        let standardized = url.standardizedFileURL
        guard isContained(path: standardized.path, root: root.standardizedFileURL.path)
        else { return nil }
        return standardized
    }

    /// A name that does not exist in `directory`: the name
    /// itself, then `name (1).ext`, `name (2).ext`, …
    static func uniqueName(for name: String, in directory: URL) -> String {
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.appendingPathComponent(name).path) {
            return name
        }
        let ns = name as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        for index in 1...9_999 {
            let candidate = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            if !fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
                return candidate
            }
        }
        return "\(Int(Date().timeIntervalSince1970))-\(name)"
    }

    /// Sanitizes an uploaded file name to a single component.
    static func sanitizedUploadName(_ raw: String) -> String? {
        let name = (raw as NSString).lastPathComponent
            .components(separatedBy: CharacterSet(charactersIn: "/\\:"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
        return name
    }
}

/// The fixed share PIN, stored only in the Keychain.
enum FunWiFiFixedPINStore {
    private static let service = "com.fafa.lilashift.aurora.wifi-share"
    private static let account = "fixed-pin-v1"

    private static var baseQuery: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: false,
         kSecUseDataProtectionKeychain: true]
    }

    /// Returns the stored PIN, creating and storing a random
    /// six-digit one on first use.
    static func loadOrCreate() -> String {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
           let data = found as? Data,
           let pin = String(data: data, encoding: .utf8), !pin.isEmpty {
            return pin
        }
        let pin = String(format: "%06d", Int.random(in: 0...999_999))
        var add = baseQuery
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecValueData] = Data(pin.utf8)
        if SecItemAdd(add as CFDictionary, nil) == errSecDuplicateItem {
            let update: [CFString: Any] = [kSecValueData: Data(pin.utf8)]
            SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        }
        return pin
    }
}

@MainActor
final class FunWiFiServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var address: String?
    @Published private(set) var pin = ""
    @Published private(set) var lastEvent: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "lilashift.funtools.wifi")

    /// The folder currently served. Defaults to the legacy
    /// WiFiShare folder; full browsing mode points it at any
    /// folder the user picked on the share page.
    private(set) var shareRoot: URL = FunToolsPaths.shareFolder
    private(set) var allowUpload = true
    /// The legacy PIN-in-path form is accepted only when the
    /// legacy Wi-Fi Share folder is served; a user-picked
    /// folder (full-browse mode) requires Basic Auth.
    private var pathPINAllowed = true
    /// Timestamps of recent PIN failures on this server, for
    /// the 401 backoff: repeated guessing gets slower, not
    /// louder.
    private var recentPINFailures: [Date] = []

    /// Records a PIN failure and returns how long the 401
    /// response should be delayed: free up to 5 failures in a
    /// minute, then exponential up to 30 s.
    private func pinFailureDelay() -> TimeInterval {
        let now = Date()
        recentPINFailures = recentPINFailures.filter { now.timeIntervalSince($0) < 60 }
        recentPINFailures.append(now)
        let count = recentPINFailures.count
        guard count > 5 else { return 0 }
        return min(pow(2.0, Double(count - 5)), 30)
    }

    private func sendPINRequired(_ connection: NWConnection) {
        let delay = pinFailureDelay()
        let sendNow = { [weak self] in
            self?.send(connection, status: "401 Unauthorized", type: "text/plain",
                       body: Data("PIN required".utf8),
                       extraHeaders: ["WWW-Authenticate: Basic realm=\"LilaShift Wi-Fi Share\""])
        }
        if delay > 0 {
            queue.asyncAfter(deadline: .now() + delay) { sendNow() }
        } else {
            sendNow()
        }
    }

    var folder: URL { FunToolsPaths.shareFolder }

    /// Legacy folder-mode start (WiFiShare folder, random PIN,
    /// uploads on) — the behaviour existing callers rely on.
    func start() {
        start(root: folder, pinMode: .randomPerStart, allowUpload: true)
    }

    func start(root: URL, pinMode: FunWiFiPINMode, allowUpload: Bool) {
        guard !isRunning else { return }
        do {
            try FunToolsPaths.ensure(root)
            shareRoot = root.standardizedFileURL
            self.allowUpload = allowUpload
            pathPINAllowed = shareRoot == folder.standardizedFileURL
            recentPINFailures = []
            pin = pinMode == .fixed
                ? FunWiFiFixedPINStore.loadOrCreate()
                : String(format: "%06d", Int.random(in: 0...999_999))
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
                            self.address = "http://\(ip):\(port)/"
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
        // The gate is the same policy `respond` applies —
        // Basic Auth or the legacy `/<pin>` path prefix both
        // count. Audit #8's point stands (no body byte is
        // stored before this check), but a path-only check
        // would refuse the primary Basic-Auth upload route.
        let (rawPath, _) = Self.splitTarget(head.path)
        guard FunWiFiSharePolicy.isAuthorized(
            pin: pin, authorizationHeader: head.headers["authorization"],
            path: rawPath, allowPathPIN: pathPINAllowed) else {
            sendPINRequired(connection)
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

    /// Splits a request target into path + query items.
    private static func splitTarget(_ target: String) -> (path: String, query: [String: String]) {
        guard let mark = target.firstIndex(of: "?") else { return (target, [:]) }
        var query: [String: String] = [:]
        for pair in target[target.index(after: mark)...].split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 {
                query[String(kv[0])] = String(kv[1]).removingPercentEncoding ?? String(kv[1])
            }
        }
        return (String(target[..<mark]), query)
    }

    private func respond(_ request: Request, on connection: NWConnection) {
        let (rawPath, query) = Self.splitTarget(request.path)
        guard FunWiFiSharePolicy.isAuthorized(
            pin: pin, authorizationHeader: request.headers["authorization"],
            path: rawPath, allowPathPIN: pathPINAllowed) else {
            sendPINRequired(connection)
            return
        }
        let route = FunWiFiSharePolicy.routePath(pin: pin, path: rawPath)
        let root = shareRoot
        switch (request.method, route) {
        case ("GET", "/"), ("GET", ""):
            send(connection, status: "200 OK", type: "text/html; charset=utf-8",
                 body: Data(indexHTML(directory: root, relativePath: "").utf8))
        case ("GET", let path) where path.hasPrefix("/browse/"):
            let relative = String(path.dropFirst("/browse/".count))
                .removingPercentEncoding ?? ""
            guard let url = FunWiFiSharePolicy.resolve(root: root, relativePath: relative),
                  isDirectory(url) else {
                sendNotFound(connection)
                return
            }
            send(connection, status: "200 OK", type: "text/html; charset=utf-8",
                 body: Data(indexHTML(directory: url, relativePath: relative).utf8))
        case ("GET", let path) where path.hasPrefix("/file/"):
            let relative = String(path.dropFirst("/file/".count))
                .removingPercentEncoding ?? ""
            guard let url = FunWiFiSharePolicy.resolve(root: root, relativePath: relative),
                  !isDirectory(url) else {
                sendNotFound(connection)
                return
            }
            streamFile(url, on: connection)
        case ("GET", let path) where path.hasPrefix("/zip/"):
            let relative = String(path.dropFirst("/zip/".count))
                .removingPercentEncoding ?? ""
            let target = relative.isEmpty
                ? root
                : FunWiFiSharePolicy.resolve(root: root, relativePath: relative)
            guard let target, isDirectory(target) else {
                sendNotFound(connection)
                return
            }
            serveFolderZIP(target, on: connection)
        case ("POST", "/upload"):
            guard allowUpload else {
                send(connection, status: "403 Forbidden", type: "text/plain",
                     body: Data("Uploads are off".utf8))
                return
            }
            let targetDirectory: URL
            if let dir = query["dir"], !dir.isEmpty {
                guard let resolved = FunWiFiSharePolicy.resolve(root: root, relativePath: dir),
                      isDirectory(resolved) else {
                    sendNotFound(connection)
                    return
                }
                targetDirectory = resolved
            } else {
                targetDirectory = root
            }
            if let name = saveUpload(request, into: targetDirectory) {
                lastEvent = LilaCopy.localized("已收到文件：\(name)", "Received file: \(name)")
                send(connection, status: "200 OK", type: "text/html; charset=utf-8",
                     body: Data(indexHTML(directory: targetDirectory,
                                          relativePath: relativePath(of: targetDirectory),
                                          note: name).utf8))
            } else {
                send(connection, status: "400 Bad Request", type: "text/plain",
                     body: Data("Upload failed".utf8))
            }
        default:
            sendNotFound(connection)
        }
    }

    private func sendNotFound(_ connection: NWConnection) {
        send(connection, status: "404 Not Found", type: "text/plain",
             body: Data("Not found".utf8))
    }

    private func isDirectory(_ url: URL) -> Bool {
        var flag: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &flag)
            && flag.boolValue
    }

    private func relativePath(of url: URL) -> String {
        let rootPath = shareRoot.path
        guard url.path.hasPrefix(rootPath + "/") else { return "" }
        return String(url.path.dropFirst(rootPath.count + 1))
    }

    /// Streams a file in 64 KB chunks; the whole file is never
    /// held in memory.
    private func streamFile(_ url: URL, on connection: NWConnection) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            sendNotFound(connection)
            return
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size]
            as? NSNumber
        let encoded = url.lastPathComponent.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? url.lastPathComponent
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
            + "Content-Length: \(size?.int64Value ?? 0)\r\nConnection: close\r\n"
            + "Content-Disposition: attachment; filename*=UTF-8''\(encoded)\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in
            self.streamNextChunk(handle: handle, connection: connection)
        })
    }

    private func streamNextChunk(handle: FileHandle, connection: NWConnection) {
        let chunk = handle.readData(ofLength: FunWiFiSharePolicy.chunkSize)
        if chunk.isEmpty {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { _ in
            self.streamNextChunk(handle: handle, connection: connection)
        })
    }

    /// Packs a folder into a temporary ZIP under the 2 GiB
    /// budget and streams it, then removes the archive.
    private func serveFolderZIP(_ directory: URL, on connection: NWConnection) {
        let fm = FileManager.default
        var entries: [(url: URL, archivePath: String)] = []
        var total: Int64 = 0
        var overBudget = false
        if let enumerator = fm.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles], errorHandler: nil) {
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(
                    forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                      values.isSymbolicLink != true, values.isRegularFile == true
                else { continue }
                total += Int64(values.fileSize ?? 0)
                if total > FunWiFiSharePolicy.zipBudgetBytes
                    || entries.count >= FunWiFiSharePolicy.zipMaximumFiles {
                    overBudget = true
                    break
                }
                let relative = String(fileURL.path.dropFirst(directory.path.count + 1))
                entries.append((fileURL, relative))
            }
        }
        guard !overBudget else {
            send(connection, status: "413 Payload Too Large", type: "text/plain",
                 body: Data("Folder exceeds the 2 GB ZIP limit".utf8))
            return
        }
        guard !entries.isEmpty else {
            send(connection, status: "404 Not Found", type: "text/plain",
                 body: Data("Folder is empty".utf8))
            return
        }
        let archiveURL = fm.temporaryDirectory
            .appendingPathComponent("wifi-share-\(UUID().uuidString).zip")
        do {
            let archive = try Archive(url: archiveURL, accessMode: .create)
            for entry in entries {
                try archive.addEntry(with: entry.archivePath, fileURL: entry.url,
                                     compressionMethod: .deflate)
            }
        } catch {
            try? fm.removeItem(at: archiveURL)
            send(connection, status: "500 Internal Server Error", type: "text/plain",
                 body: Data("ZIP failed".utf8))
            return
        }
        streamFile(archiveURL, on: connection)
        // The archive is streamed asynchronously; removal is
        // deferred well past any realistic local transfer.
        queue.asyncAfter(deadline: .now() + 600) {
            try? FileManager.default.removeItem(at: archiveURL)
        }
    }

    /// Minimal multipart/form-data extraction: first file part.
    /// The saved name is sequenced, never overwritten.
    private func saveUpload(_ request: Request, into directory: URL) -> String? {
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
        guard let name = FunWiFiSharePolicy.sanitizedUploadName(rawName) else { return nil }
        guard let headerEnd = body.range(of: Data("\r\n\r\n".utf8),
                                         in: nameRange.upperBound..<body.endIndex)
        else { return nil }
        let payloadStart = headerEnd.upperBound
        let terminator = Data(("\r\n--" + boundary).utf8)
        guard let payloadEnd = body.range(of: terminator,
                                          in: payloadStart..<body.endIndex)
        else { return nil }
        let payload = body.subdata(in: payloadStart..<payloadEnd.lowerBound)
        let finalName = FunWiFiSharePolicy.uniqueName(for: name, in: directory)
        let target = directory.appendingPathComponent(finalName)
        do {
            try payload.write(to: target, options: .atomic)
            return finalName
        } catch {
            return nil
        }
    }

    private func indexHTML(directory: URL, relativePath: String, note: String? = nil) -> String {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
        let base = relativePath.isEmpty ? "" : relativePath + "/"
        let rows = names.map { name -> String in
            let child = directory.appendingPathComponent(name)
            let encoded = (base + name).addingPercentEncoding(
                withAllowedCharacters: .urlPathAllowed) ?? name
            if isDirectory(child) {
                return "<li><a href=\"/browse/\(encoded)\">\(Self.escape(name))/</a> "
                    + "[<a href=\"/zip/\(encoded)\">ZIP</a>]</li>"
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: child.path))?[.size]
                as? NSNumber
            return "<li><a href=\"/file/\(encoded)\">\(Self.escape(name))</a> "
                + "(\(FunToolsPaths.bytes(size?.int64Value ?? 0)))</li>"
        }.joined()
        let noteHTML = note.map { "<p>Received: \(Self.escape($0))</p>" } ?? ""
        let zipRoot = relativePath.isEmpty
            ? "" : " [<a href=\"/zip/\(relativePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relativePath)\">Download this folder as ZIP</a>]"
        let uploadForm = allowUpload ? """
        <form method="post" enctype="multipart/form-data" action="/upload?dir=\(relativePath.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? relativePath)">
        <input type="file" name="file"><button type="submit">Upload</button></form>
        <p>Max file size: \(Self.maxUploadBytes / (1024 * 1024)) MB</p>
        """ : ""
        return """
        <!doctype html><meta charset="utf-8">
        <title>LilaShift Wi-Fi Share</title>
        <h1>LilaShift Wi-Fi Share</h1>\(noteHTML)
        <p>This connection is not encrypted. Anyone on the same Wi-Fi who learns the PIN can use it.</p>
        \(uploadForm)
        <p>/\(Self.escape(relativePath))\(zipRoot)</p>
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
