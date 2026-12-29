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

    /// True when the request carries the share PIN, either as
    /// Basic Auth or as the legacy first path component.
    static func isAuthorized(pin: String, authorizationHeader: String?,
                             path: String) -> Bool {
        guard !pin.isEmpty else { return false }
        if basicAuthPIN(header: authorizationHeader) == pin { return true }
        return path == "/" + pin || path.hasPrefix("/" + pin + "/")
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
            path: rawPath) else {
            send(connection, status: "401 Unauthorized", type: "text/plain",
                 body: Data("PIN required".utf8),
                 extraHeaders: ["WWW-Authenticate: Basic realm=\"LilaShift Wi-Fi Share\""])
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
        let body = request.body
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
