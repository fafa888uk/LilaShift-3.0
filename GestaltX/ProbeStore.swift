// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Probe mode engine (checklist items 19-21).
///
/// Sub-path A: read-only scan of an app container's plist / JSON files for
/// glass-related key names, with transactional boolean flips.
/// Sub-path B: deep scan — stringified-JSON drill-down plus read-only raw
/// byte scanning of MMKV / SQLite files (bytes are never written).
/// Sub-path C: experimental guessed-key writes, kept strictly separate
/// from A; callers must label it as a guess that is not guaranteed to work.
///
/// All container access goes through the hotd0g channel helpers and the
/// shared container inventory. A container is only used after its
/// MCMMetadataIdentifier matches the target bundle ID.
enum ProbeError: LocalizedError {
    case containerNotFound(String)
    case containerIdentityMismatch(found: String, expected: String)
    case noContainer
    case notFlippable(String)
    case typeMismatch(String)
    case parentMissing(String)
    case fileMissing(String)
    case rollbackFailed(String)

    var errorDescription: String? {
        switch self {
        case .containerNotFound(let b):
            return LilaCopy.localized("未找到 \(b) 的数据容器，请先安装并打开一次该应用。", "No data container found for \(b). Install and open the app once first.")
        case .containerIdentityMismatch(let found, let expected):
            return LilaCopy.localized("容器属于 \(found)，与目标 \(expected) 不一致，已停止。", "The container belongs to \(found), not \(expected). Stopped.")
        case .noContainer:
            return LilaCopy.localized("没有可用的数据容器。", "No usable data container.")
        case .notFlippable(let k):
            return LilaCopy.localized("键 \(k) 的值不是布尔或字符串布尔，只能展示不能翻转。", "The value of \(k) is not a boolean or string boolean; it can only be shown.")
        case .typeMismatch(let k):
            return LilaCopy.localized("键 \(k) 已存在且类型不同，已拒绝写入。", "Key \(k) already exists with a different type; write refused.")
        case .parentMissing(let k):
            return LilaCopy.localized("键 \(k) 的父字典不存在，不新建中间层级。", "The parent dictionary of \(k) does not exist; intermediate levels are not created.")
        case .fileMissing(let p):
            return LilaCopy.localized("文件不存在：\(p)", "File does not exist: \(p)")
        case .rollbackFailed(let m):
            return m
        }
    }
}

enum ProbeKeyComponent: Equatable, Sendable {
    case key(String)
    case index(Int)
    var display: String {
        switch self {
        case .key(let n): return n
        case .index(let i): return "[\(i)]"
        }
    }
}

enum ProbeValueKind: String, Sendable {
    case bool, stringBool, number, string, array, dictionary, data, date, null, other
    var isFlippable: Bool { self == .bool || self == .stringBool }
}

struct ProbeHit: Identifiable, Equatable, Sendable {
    let relativePath: String
    let keyPath: [ProbeKeyComponent]
    let kind: ProbeValueKind
    let preview: String
    let boolValue: Bool?
    /// Non-empty when the hit lives inside a stringified JSON value:
    /// keyPath addresses the outer string, innerKeyPath the inner key.
    var innerKeyPath: [ProbeKeyComponent] = []
    /// Raw-byte hits (MMKV / SQLite) carry a byte offset instead.
    var byteOffset: Int? = nil

    var displayKeyPath: String {
        func render(_ path: [ProbeKeyComponent]) -> String {
            var text = ""
            for c in path {
                switch c {
                case .key(let n): text += text.isEmpty ? n : "." + n
                case .index(let i): text += "[\(i)]"
                }
            }
            return text
        }
        var text = render(keyPath)
        if !innerKeyPath.isEmpty { text += " › " + render(innerKeyPath) }
        if let byteOffset { text += " @\(byteOffset)" }
        return text
    }
    var id: String { relativePath + "\u{1}" + displayKeyPath }
    var isFlippable: Bool { kind.isFlippable && boolValue != nil && byteOffset == nil }
}

struct ProbeScanOutcome: Sendable {
    var container: String = ""
    var hits: [ProbeHit] = []
    var filesScanned: Int = 0
    var filesSkipped: Int = 0
    var parseFailures: Int = 0
    var truncated: Bool = false
}

struct ProbeStore {
    // MARK: Limits (sub-path A)
    static let fileSizeLimit = 2 * 1024 * 1024
    static let fileCountLimit = 400
    static let nodeLimitPerFile = 20_000
    static let hitLimit = 500
    static let depthLimit = 12
    // MARK: Limits (sub-path B raw scan)
    static let rawFileSizeLimit = 16 * 1024 * 1024

    static let keywords = ["liquid", "glass", "solarium", "foldable", "duo",
                           "redesign", "adaptive_layout", "tabbar", "tab_bar", "ios26", "ios27"]

    private static let skippedDirectories: Set<String> = [
        "caches", "cache", "tmp", "temp", "logs", "log", "media", "videos", "video",
        "images", "image", "photos", "photo", "downloads", "download", "audio", "movies", "thumbnails",
    ]

    // MARK: - Container resolution

    /// Locates the container and verifies its metadata identifier before
    /// any read or write. Throws instead of guessing.
    static func verifiedContainer(for bundleID: String) throws -> String {
        let candidates = (try? AppGlassStore.containers(for: bundleID)) ?? []
        guard let first = candidates.first else { throw ProbeError.containerNotFound(bundleID) }
        for container in candidates {
            if let identifier = AppGlassStore.metadataIdentifier(of: container) {
                if identifier == bundleID { return container }
                throw ProbeError.containerIdentityMismatch(found: identifier, expected: bundleID)
            }
        }
        // Fail closed: candidates exist but none yielded a
        // readable metadata identifier, so ownership of the
        // first candidate is unproven — writing into it could
        // hit another app's container. (Previously this fell
        // back to `return first`.)
        throw ProbeError.noContainer
    }

    // MARK: - File enumeration

    private struct ScannedFile { let relativePath: String; let isRaw: Bool }

    /// Enumerates candidate files under the given roots honouring depth
    /// limits, skipping hidden entries, cache/media/log directories and
    /// symbolic links.
    private static func enumerateFiles(container: String,
                                       roots: [(String, Int)],
                                       raw: Bool) -> [ScannedFile] {
        var results: [ScannedFile] = []
        let fm = FileManager.default
        for (root, maxDepth) in roots {
            let rootURL = URL(fileURLWithPath: container).appendingPathComponent(root)
            guard let enumerator = fm.enumerator(at: rootURL,
                                                 includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                                                 options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                let depth = url.pathComponents.count - rootURL.pathComponents.count
                if depth > maxDepth { enumerator.skipDescendants(); continue }
                let name = url.lastPathComponent.lowercased()
                if skippedDirectories.contains(url.deletingLastPathComponent().lastPathComponent.lowercased()) {
                    continue
                }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
                let relative = root + "/" + url.pathComponents.dropFirst(rootURL.pathComponents.count).joined(separator: "/")
                if raw {
                    let ext = url.pathExtension.lowercased()
                    if ["sqlite", "sqlite3", "db", "mmkv"].contains(ext) || url.path.lowercased().contains("mmkv") {
                        results.append(ScannedFile(relativePath: relative, isRaw: true))
                    }
                } else if name.hasSuffix(".plist") || name.hasSuffix(".json") {
                    results.append(ScannedFile(relativePath: relative, isRaw: false))
                }
            }
        }
        return results
    }

    // MARK: - Value walking (sub-path A + stringified JSON drill-down of B)

    private final class WalkState { var nodes = 0; var stop = false }

    private static func kind(of value: Any) -> (ProbeValueKind, Bool?) {
        if value is NSNull { return (.null, nil) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return (.bool, number.boolValue) }
            return (.number, nil)
        }
        if let string = value as? String {
            let lowered = string.lowercased()
            if lowered == "true" { return (.stringBool, true) }
            if lowered == "false" { return (.stringBool, false) }
            return (.string, nil)
        }
        if value is [Any] { return (.array, nil) }
        if value is [String: Any] { return (.dictionary, nil) }
        if value is Data { return (.data, nil) }
        if value is Date { return (.date, nil) }
        return (.other, nil)
    }

    private static func preview(of value: Any) -> String {
        switch kind(of: value).0 {
        case .bool, .stringBool: return kind(of: value).1 == true ? "true" : "false"
        case .number: return (value as? NSNumber)?.stringValue ?? ""
        case .string: return String((value as? String ?? "").prefix(80))
        case .array: return "[\( (value as? [Any])?.count ?? 0 )]"
        case .dictionary: return "{\( (value as? [String: Any])?.count ?? 0 )}"
        case .data: return "<\( (value as? Data)?.count ?? 0 ) bytes>"
        case .date: return String(describing: value)
        case .null: return "null"
        case .other: return String(describing: type(of: value))
        }
    }

    private static func keyMatches(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return keywords.contains { lowered.contains($0) }
    }

    /// Recursive walk collecting keyword hits. String values that parse
    /// as JSON objects/arrays are drilled into (sub-path B) and inner
    /// boolean hits stay flippable through the outer string.
    private static func walk(_ value: Any, path: [ProbeKeyComponent], depth: Int,
                             relativePath: String, state: WalkState, hits: inout [ProbeHit]) {
        guard !state.stop, depth <= depthLimit else { return }
        state.nodes += 1
        if state.nodes > nodeLimitPerFile { state.stop = true; return }
        if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                guard !state.stop else { return }
                let child = dict[key]!
                let childPath = path + [.key(key)]
                if keyMatches(key) {
                    let (kind, boolValue) = kind(of: child)
                    hits.append(ProbeHit(relativePath: relativePath, keyPath: childPath,
                                         kind: kind, preview: preview(of: child), boolValue: boolValue))
                    if hits.count >= hitLimit { state.stop = true; return }
                }
                walk(child, path: childPath, depth: depth + 1, relativePath: relativePath, state: state, hits: &hits)
            }
        } else if let array = value as? [Any] {
            for (index, child) in array.enumerated() {
                guard !state.stop else { return }
                walk(child, path: path + [.index(index)], depth: depth + 1, relativePath: relativePath, state: state, hits: &hits)
            }
        } else if let string = value as? String,
                  let data = string.data(using: .utf8),
                  let inner = try? JSONSerialization.jsonObject(with: data),
                  inner is [String: Any] || inner is [Any] {
            walkInner(inner, path: [], depth: depth + 1, outerPath: path,
                      relativePath: relativePath, state: state, hits: &hits)
        }
    }

    private static func walkInner(_ value: Any, path: [ProbeKeyComponent], depth: Int,
                                  outerPath: [ProbeKeyComponent], relativePath: String,
                                  state: WalkState, hits: inout [ProbeHit]) {
        guard !state.stop, depth <= depthLimit else { return }
        state.nodes += 1
        if state.nodes > nodeLimitPerFile { state.stop = true; return }
        if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                guard !state.stop else { return }
                let child = dict[key]!
                let childPath = path + [.key(key)]
                if keyMatches(key) {
                    let (kind, boolValue) = kind(of: child)
                    hits.append(ProbeHit(relativePath: relativePath, keyPath: outerPath,
                                         kind: kind, preview: preview(of: child), boolValue: boolValue,
                                         innerKeyPath: childPath))
                    if hits.count >= hitLimit { state.stop = true; return }
                }
                walkInner(child, path: childPath, depth: depth + 1, outerPath: outerPath,
                          relativePath: relativePath, state: state, hits: &hits)
            }
        } else if let array = value as? [Any] {
            for (index, child) in array.enumerated() {
                guard !state.stop else { return }
                walkInner(child, path: path + [.index(index)], depth: depth + 1, outerPath: outerPath,
                          relativePath: relativePath, state: state, hits: &hits)
            }
        }
    }

    private static func parseFile(_ data: Data, relativePath: String) -> Any? {
        if relativePath.lowercased().hasSuffix(".json") {
            return try? JSONSerialization.jsonObject(with: data)
        }
        if let object = try? PropertyListSerialization.propertyList(from: data, format: nil) { return object }
        return try? JSONSerialization.jsonObject(with: data)
    }

    // MARK: - Sub-path A/B scan

    static func scan(bundleID: String) throws -> ProbeScanOutcome {
        let container = try verifiedContainer(for: bundleID)
        try Hotd0g.grant(container)
        var outcome = ProbeScanOutcome(container: container)
        // A roots: Preferences depth 2, Documents depth 3, Application Support depth 3.
        let files = enumerateFiles(container: container,
                                   roots: [("Library/Preferences", 2), ("Documents", 3), ("Library/Application Support", 3)],
                                   raw: false)
        var scanned = 0
        for file in files {
            if scanned >= fileCountLimit || outcome.hits.count >= hitLimit { outcome.truncated = true; break }
            let path = container + "/" + file.relativePath
            guard let data = (try? Hotd0g.readOptional(path)) ?? nil else { continue }
            if data.count > fileSizeLimit { outcome.filesSkipped += 1; continue }
            scanned += 1
            guard let root = parseFile(data, relativePath: file.relativePath) else {
                outcome.parseFailures += 1; continue
            }
            let state = WalkState()
            walk(root, path: [], depth: 0, relativePath: file.relativePath, state: state, hits: &outcome.hits)
            if state.stop { outcome.truncated = true }
        }
        outcome.filesScanned = scanned
        // B raw scan: MMKV / SQLite bytes, read-only, offsets only.
        let rawFiles = enumerateFiles(container: container,
                                      roots: [("Documents", 4), ("Library", 3)],
                                      raw: true)
        for file in rawFiles {
            if outcome.hits.count >= hitLimit { outcome.truncated = true; break }
            let path = container + "/" + file.relativePath
            guard let data = (try? Hotd0g.readOptional(path)) ?? nil, data.count <= rawFileSizeLimit else { continue }
            outcome.hits += rawByteHits(data: data, relativePath: file.relativePath)
        }
        return outcome
    }

    /// ASCII case-insensitive keyword search over raw bytes. Returns the
    /// offset and a short printable context window for each match. This
    /// function never writes anything.
    static func rawByteHits(data: Data, relativePath: String) -> [ProbeHit] {
        var hits: [ProbeHit] = []
        let bytes = [UInt8](data)
        for keyword in keywords {
            let needle = [UInt8](keyword.utf8)
            guard !needle.isEmpty, bytes.count >= needle.count else { continue }
            var start = 0
            while start + needle.count <= bytes.count, hits.count < hitLimit {
                var matched = true
                for offset in 0..<needle.count {
                    var byte = bytes[start + offset]
                    if byte >= 65, byte <= 90 { byte += 32 }
                    if byte != needle[offset] { matched = false; break }
                }
                if matched {
                    let lo = max(0, start - 24), hi = min(bytes.count, start + needle.count + 24)
                    let context = String(bytes: bytes[lo..<hi].map { ($0 >= 32 && $0 < 127) ? $0 : 46 }, encoding: .ascii) ?? ""
                    hits.append(ProbeHit(relativePath: relativePath, keyPath: [.key(keyword)],
                                         kind: .other, preview: context, boolValue: nil, byteOffset: start))
                    start += needle.count
                } else {
                    start += 1
                }
            }
        }
        return hits
    }

    // MARK: - Transactional write plumbing

    private static var backupRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backups/Probe", isDirectory: true)
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    /// Backs the original file up into this app's own Documents and
    /// verifies the backup by reading it back byte-for-byte. Returns the
    /// backup directory; the caller must abort when this throws.
    private static func backup(original: Data?, bundleID: String, relativePath: String, summary: String) throws -> URL {
        let directory = backupRoot
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent(timestamp(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = (relativePath as NSString).lastPathComponent
        if let original {
            let backupFile = directory.appendingPathComponent(fileName)
            try original.write(to: backupFile)
            let readback = try Data(contentsOf: backupFile)
            guard readback == original else {
                throw ProbeError.rollbackFailed(LilaCopy.localized("备份回读不一致，已停止写入。", "Backup read-back mismatch; write stopped."))
            }
        }
        let manifest: [String: Any] = [
            "bundleID": bundleID, "relativePath": relativePath, "summary": summary,
            "file": fileName, "existed": original != nil,
            "bytes": original?.count ?? 0, "createdAt": ISO8601DateFormatter().string(from: Date()),
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try manifestData.write(to: directory.appendingPathComponent("ProbeManifest.json"))
        return directory
    }

    private static func serialize(_ root: Any, originalData: Data, relativePath: String) throws -> Data {
        if relativePath.lowercased().hasSuffix(".json") {
            return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        }
        var format = PropertyListSerialization.PropertyListFormat.xml
        _ = try? PropertyListSerialization.propertyList(from: originalData, format: &format)
        return try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
    }

    /// Reads a value by key path from a parsed root.
    private static func value(at path: [ProbeKeyComponent], in root: Any) -> Any? {
        var current: Any = root
        for component in path {
            switch component {
            case .key(let name):
                guard let dict = current as? [String: Any], let next = dict[name] else { return nil }
                current = next
            case .index(let index):
                guard let array = current as? [Any], array.indices.contains(index) else { return nil }
                current = array[index]
            }
        }
        return current
    }

    /// Sets a value by key path, returning a rebuilt root. Dictionaries
    /// and arrays are value types here, so the rebuild is explicit.
    private static func setting(_ newValue: Any, at path: [ProbeKeyComponent], in root: Any) -> Any? {
        guard let first = path.first else { return newValue }
        let rest = Array(path.dropFirst())
        switch first {
        case .key(let name):
            guard var dict = root as? [String: Any] else { return nil }
            if rest.isEmpty { dict[name] = newValue; return dict }
            guard let child = dict[name], let rebuilt = setting(newValue, at: rest, in: child) else { return nil }
            dict[name] = rebuilt
            return dict
        case .index(let index):
            guard var array = root as? [Any], array.indices.contains(index) else { return nil }
            if rest.isEmpty { array[index] = newValue; return array }
            guard let rebuilt = setting(newValue, at: rest, in: array[index]) else { return nil }
            array[index] = rebuilt
            return array
        }
    }

    // MARK: - Sub-path A flip (transactional)

    /// Flips one flippable hit: backup -> re-read & compare -> write ->
    /// read back & verify -> roll back on any mismatch.
    static func flip(bundleID: String, hit: ProbeHit) throws -> String {
        guard hit.isFlippable, let current = hit.boolValue else { throw ProbeError.notFlippable(hit.displayKeyPath) }
        let container = try verifiedContainer(for: bundleID)
        try Hotd0g.grant(container)
        let path = container + "/" + hit.relativePath
        guard let original = try Hotd0g.readOptional(path) else { throw ProbeError.fileMissing(hit.relativePath) }
        guard let parsed = parseFile(original, relativePath: hit.relativePath) else {
            throw ProbeError.fileMissing(hit.relativePath)
        }
        // Re-read check: the value on disk must still match the scan hit.
        var root = parsed
        var targetPath = hit.keyPath
        var isInner = false
        if !hit.innerKeyPath.isEmpty {
            isInner = true
            targetPath = hit.innerKeyPath
            guard let outerString = value(at: hit.keyPath, in: parsed) as? String,
                  let innerData = outerString.data(using: .utf8),
                  let inner = try? JSONSerialization.jsonObject(with: innerData) else {
                throw ProbeError.notFlippable(hit.displayKeyPath)
            }
            root = inner
        }
        guard let onDisk = value(at: targetPath, in: root) else { throw ProbeError.notFlippable(hit.displayKeyPath) }
        let (kind, onDiskBool) = kind(of: onDisk)
        guard kind.isFlippable, onDiskBool == current else { throw ProbeError.notFlippable(hit.displayKeyPath) }

        let backupDirectory = try backup(original: original, bundleID: bundleID,
                                         relativePath: hit.relativePath,
                                         summary: "flip \(hit.displayKeyPath) \(current) -> \(!current)")
        let flipped: Any = kind == .bool ? NSNumber(value: !current) : (!current ? "true" : "false")
        guard let rebuiltInner = setting(flipped, at: targetPath, in: root) else {
            throw ProbeError.notFlippable(hit.displayKeyPath)
        }
        var finalRoot: Any = parsed
        if isInner {
            guard let innerData = try? JSONSerialization.data(withJSONObject: rebuiltInner, options: [.sortedKeys]),
                  let innerString = String(data: innerData, encoding: .utf8),
                  let rebuilt = setting(innerString, at: hit.keyPath, in: parsed) else {
                throw ProbeError.notFlippable(hit.displayKeyPath)
            }
            finalRoot = rebuilt
        } else {
            finalRoot = rebuiltInner
        }
        let output = try serialize(finalRoot, originalData: original, relativePath: hit.relativePath)
        do {
            try Hotd0g.writeVerified(path, output, creating: false)
            guard let readback = try Hotd0g.readOptional(path), readback == output else {
                throw ProbeError.rollbackFailed("readback mismatch")
            }
        } catch {
            do { try Hotd0g.writeVerified(path, original, creating: false) } catch {
                throw ProbeError.rollbackFailed(LilaCopy.localized("回读不一致且回滚失败，备份在 \(backupDirectory.path)。", "Read-back mismatch and rollback failed; backup is at \(backupDirectory.path)."))
            }
            throw ProbeError.rollbackFailed(LilaCopy.localized("回读不一致，已回滚到写入前状态。", "Read-back mismatch; rolled back to the pre-write state."))
        }
        return LilaCopy.localized("已翻转 \(hit.displayKeyPath)：\(current) → \(!current)", "Flipped \(hit.displayKeyPath): \(current) -> \(!current)")
    }

    // MARK: - Custom key entry (existing files only)

    enum ProbeCustomValue { case bool(Bool), string(String), number(Double)
        var foundation: Any {
            switch self {
            case .bool(let v): return NSNumber(value: v)
            case .string(let v): return v
            case .number(let v): return NSNumber(value: v)
            }
        }
        var kind: ProbeValueKind {
            switch self { case .bool: return .bool; case .string: return .string; case .number: return .number }
        }
    }

    /// Writes a custom key into an existing file. A new leaf key is only
    /// created when its parent dictionary already exists; an existing key
    /// with a different value type is refused.
    static func setCustomKey(bundleID: String, relativePath: String,
                             keyPath: [ProbeKeyComponent], newValue: ProbeCustomValue) throws -> String {
        let container = try verifiedContainer(for: bundleID)
        try Hotd0g.grant(container)
        let path = container + "/" + relativePath
        guard let original = try Hotd0g.readOptional(path) else { throw ProbeError.fileMissing(relativePath) }
        guard let parsed = parseFile(original, relativePath: relativePath) else { throw ProbeError.fileMissing(relativePath) }
        if let existing = value(at: keyPath, in: parsed) {
            guard kind(of: existing).0 == newValue.kind || (kind(of: existing).0 == .stringBool && newValue.kind == .bool) else {
                throw ProbeError.typeMismatch(keyPath.map(\.display).joined(separator: "."))
            }
        } else {
            // Parent must exist as a dictionary for a new leaf.
            let parentPath = Array(keyPath.dropLast())
            guard let last = keyPath.last, case .key = last,
                  value(at: parentPath, in: parsed) is [String: Any] else {
                throw ProbeError.parentMissing(keyPath.map(\.display).joined(separator: "."))
            }
        }
        _ = try backup(original: original, bundleID: bundleID, relativePath: relativePath,
                       summary: "custom \(keyPath.map(\.display).joined(separator: "."))")
        guard let rebuilt = setting(newValue.foundation, at: keyPath, in: parsed) else {
            throw ProbeError.parentMissing(keyPath.map(\.display).joined(separator: "."))
        }
        let output = try serialize(rebuilt, originalData: original, relativePath: relativePath)
        do {
            try Hotd0g.writeVerified(path, output, creating: false)
            guard let readback = try Hotd0g.readOptional(path), readback == output else {
                throw ProbeError.rollbackFailed("readback mismatch")
            }
        } catch {
            try? Hotd0g.writeVerified(path, original, creating: false)
            throw ProbeError.rollbackFailed(LilaCopy.localized("回读不一致，已回滚到写入前状态。", "Read-back mismatch; rolled back to the pre-write state."))
        }
        return LilaCopy.localized("已写入自定义键。", "Custom key written.")
    }

    // MARK: - Sub-path C: experimental guessed keys

    /// Built-in candidate keys (44). Conflict keys are filtered out at
    /// write time for every app, not only music apps.
    static let candidateKeys: [String] = [
        "liquid_glass", "liquidGlass", "liquid_glass_enabled", "liquidGlassEnabled",
        "enable_liquid_glass", "enableLiquidGlass", "ios_liquid_glass", "ios_liquid_glass_enable",
        "liquid_glass_enable", "use_liquid_glass", "liquid_glass_ui", "liquid_glass_tabbar",
        "liquid_glass_tab_bar", "tabbar_liquid_glass", "tab_bar_liquid_glass",
        "solarium", "solarium_enabled", "enable_solarium", "use_solarium",
        "glass_ui", "glassUI", "glass_enabled", "enable_glass", "glass_tabbar", "glass_tab_bar",
        "ios26_liquid_glass", "ios26_glass", "ios26_redesign", "ios26_ui", "ios_26_liquid_glass",
        "ios27_liquid_glass", "ios27_glass", "ios27_redesign",
        "redesign_enabled", "enable_redesign", "new_ui_enabled", "adaptive_layout_enabled",
        "duo_glass", "duo_liquid_glass", "foldable_liquid_glass", "liquid_glass_foldable",
        "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck",
        "com.apple.SwiftUI.IgnoreSolariumOptOut",
        "com.apple.SwiftUI.IgnoreSolariumHardwareCheck",
    ]

    static let floatingPlayerBundleIDs: Set<String> = [
        "com.netease.cloudmusic", "com.tencent.QQMusic", "com.kugou.kugou1002",
    ]

    /// Extra remote exclusion substrings (item 21), matched after
    /// normalisation alongside the built-in conflict fragments.
    static let remoteExcludeSubstrings: [String] = [
        "adapter", "persistedgate", "legacyuikit", "uikitappearance", "wbab", "jdtheme",
        "halo", "orange", "coldconfig", "coldliquid", "awe", "unitedconfig",
        "mobileconfig", "mcliquid", "mcoverrides", "ddliquid", "ddglass", "tux", "ttk",
        "experimentliquid", "grayliquid", "featureliquid", "glassgate", "liquidglassgate",
        "searchliquid", "profileliquid", "detailliquid", "liveliquid", "igliquid",
        "fbliquid", "ytliquid", "youtube", "jdliquid", "abliquid", "isliquid", "isglass",
        "glassui", "liquidglassui", "ios27", "foldableglass", "duoglass", "ios26glass",
        "glasson", "effecton", "isios", "enableios", "iosnetease", "ioscloudmusic",
        "neteaseclicfg", "cloudmusicclicfg", "comnetease", "comcloudmusic", "imliquid",
        "nowplaying", "playbackbar", "ios26ui", "liquidglassfoldable", "use", "effect",
    ]

    static func isConflictKey(_ key: String, extraExclusions: [String] = []) -> Bool {
        let normalized = key.lowercased().filter { $0.isLetter || $0.isNumber }
        for fragment in ["tabbar", "redesign", "adaptivelayout", "newui", "solarium", "ignoresolarium"] {
            if normalized.contains(fragment) { return true }
        }
        for fragment in remoteExcludeSubstrings + extraExclusions {
            let f = fragment.lowercased().filter { $0.isLetter || $0.isNumber }
            if !f.isEmpty, normalized.contains(f) { return true }
        }
        return false
    }

    /// Keys generated from brand tokens and verified-module naming
    /// patterns (item 21, third source). Pure liquid_glass / glass /
    /// duo / foldable naming only.
    static func generatedKeys(for bundleID: String) -> [String] {
        let stems = ["liquid_glass", "liquidGlass", "glass_effect", "glassEffect",
                     "duo_glass", "foldable_glass", "ios26_glass", "ios27_glass"]
        var out: [String] = []
        for stem in stems { out += [stem, "\(stem)_enabled", "\(stem)Enabled", "enable_\(stem)"] }
        let skip: Set<String> = ["com", "cn", "net", "org", "io", "app", "ios", "iphone", "mobile", "client"]
        let tokens = bundleID.lowercased().split(separator: ".").map(String.init)
            .filter { !skip.contains($0) && $0.count > 2 }
        for token in tokens {
            out += ["\(token)_liquid_glass", "\(token)_liquid_glass_enabled",
                    "\(token)_glass_effect", "\(token)_duo_glass", "enable_\(token)_liquid_glass",
                    "ios_\(token)_liquid_glass_adapter", "ios_\(token)_liquid_glass_enable",
                    "\(token).liquid_glass.enabled", "\(token)_home_liquid_glass",
                    "enable_\(token)_home_liquid_glass", "\(token).liquid_glass",
                    "\(token).glass.enabled", "com.\(token).liquid_glass_enabled",
                    "\(token)_clicfg_liquid_glass_enabled", "\(token)_wbab_liquid_glass",
                    "\(token)_halo_liquid_glass", "\(token)_orange_liquid_glass",
                    "\(token)_awe_liquid_glass", "\(token)_mc_liquid_glass", "\(token)_cold_liquid_glass"]
        }
        out += ["clicfg_ios26_liquid_glass_enabled", "clicfg_ios27_liquid_glass_enabled",
                "clicfg_liquid_glass_enabled", "dd.liquid_glass.enabled", "dd.glass.enabled",
                "enable_home_liquid_glass", "enable_home_glass", "home_liquid_glass_enabled",
                "ios_liquid_glass_adapter", "ios_liquid_glass_adapter_enable",
                "ios_liquid_glass_adapt_enable", "ios_duo_glass_enable",
                "ios_glass_adapter_enable", "liquid_glass_adapter_enable",
                "LiquidGlassPersistedGate", "liquidGlassPersistedGate",
                "LegacyUIKitAppearanceForceEnabled", "UIKitAppearanceForceEnabled",
                "tux_liquid_glass_enabled", "ttk_liquid_glass_enabled",
                "glassGate", "glassUI", "liquidGlassGate",
                "feature_liquid_glass_enabled", "ab_liquid_glass_enabled",
                "experiment_liquid_glass_enabled", "gray_liquid_glass_enabled",
                "enableLiquidGlass", "isLiquidGlassEnabled", "useLiquidGlass",
                "enableGlassEffect", "liquidGlassEnable", "glassEffectEnabled",
                "mc_liquid_glass_enabled", "mobileconfig_liquid_glass",
                "cold_config_liquid_glass", "coldConfigLiquidGlass",
                "orange_liquid_glass_enabled", "ab_liquid_glass", "awe_liquid_glass_enabled",
                "united_config_liquid_glass", "clicfg_liquid_glass",
                "ios26_liquid_glass_adapter_enable", "ios27_liquid_glass_adapter_enable",
                "wbab_liquid_glass_enabled", "WBABLiquidGlassEnabled",
                "jd_liquid_glass_enabled", "JDThemeLiquidGlassEnabled",
                "halo_liquid_glass_enabled", "enable_halo_liquid_glass",
                "ios_home_liquid_glass_adapter", "ios_search_liquid_glass_adapter",
                "ios_profile_liquid_glass_adapter", "ios_detail_liquid_glass_adapter",
                "ios_im_liquid_glass_enable", "ios_live_liquid_glass_enable",
                "dd.liquid_glass", "dd.glass_effect.enabled",
                "mc_overrides_liquid_glass", "ig_liquid_glass_enabled",
                "fb_liquid_glass_enabled", "yt_liquid_glass_enabled",
                "youtube_liquid_glass_enabled", "coldconfig_liquid_glass_enabled"]
        if floatingPlayerBundleIDs.contains(bundleID) {
            out += ["player_liquid_glass", "mini_player_glass", "floating_player_glass",
                    "music_liquid_glass", "now_playing_glass", "playback_bar_glass"]
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// Merge order: remote scheme keys first, then the built-in
    /// candidates, then generated keys; conflicts removed; capped at 40.
    static func experimentKeys(for bundleID: String, remoteKeys: [String], extraExclusions: [String] = []) -> [String] {
        var seen = Set<String>()
        let ordered = (remoteKeys + candidateKeys + generatedKeys(for: bundleID))
            .filter { !isConflictKey($0, extraExclusions: extraExclusions) && seen.insert($0).inserted }
        return Array(ordered.prefix(40))
    }

    static func allGeneratedKeys(for bundleID: String, remoteKeys: [String]) -> Set<String> {
        Set(candidateKeys + generatedKeys(for: bundleID) + remoteKeys)
    }

    /// Sub-path C write: Library/Preferences/<bundle>.plist, created when
    /// missing, existing false values become true, non-boolean values are
    /// skipped untouched. Transactional like A.
    static func applyExperiment(bundleID: String, remoteKeys: [String], extraExclusions: [String] = []) throws -> String {
        let container = try verifiedContainer(for: bundleID)
        try Hotd0g.grant(container)
        let relativePath = "Library/Preferences/\(bundleID).plist"
        let path = container + "/" + relativePath
        let original = try Hotd0g.readOptional(path)
        var dictionary: [String: Any] = [:]
        var format = PropertyListSerialization.PropertyListFormat.binary
        if let original {
            // An existing file that does not parse as a
            // dictionary must stop the write: treating it as an
            // empty dictionary would replace the app's whole
            // preferences file with only the candidate keys.
            guard let parsedDictionary = (try? PropertyListSerialization.propertyList(from: original, format: &format)) as? [String: Any] else {
                throw ProbeError.rollbackFailed(LilaCopy.localized("无法确认：偏好文件无法解析，未做任何修改。", "Cannot confirm: the preferences file could not be parsed; nothing was changed."))
            }
            dictionary = parsedDictionary
        }
        var written = 0, skipped = 0, alreadyTrue = 0
        for key in experimentKeys(for: bundleID, remoteKeys: remoteKeys, extraExclusions: extraExclusions) {
            if let existing = dictionary[key] {
                if let number = existing as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                    if !number.boolValue { dictionary[key] = NSNumber(value: true); written += 1 }
                    else { alreadyTrue += 1 }
                } else { skipped += 1 }
            } else {
                dictionary[key] = NSNumber(value: true); written += 1
            }
        }
        guard written > 0 else {
            if skipped > 0 {
                return LilaCopy.localized("未写入：\(alreadyTrue) 个候选键已为真，另有 \(skipped) 个同名键不是布尔值、未改动。实验写入未保证生效。", "Nothing written: \(alreadyTrue) candidate keys were already true and \(skipped) same-name keys are not booleans and were left untouched. Experimental writes are not guaranteed to take effect.")
            }
            return LilaCopy.localized("候选键已全部存在，未重复写入。实验写入未保证生效。", "All candidate keys already exist; nothing written. Experimental writes are not guaranteed to take effect.")
        }
        _ = try backup(original: original, bundleID: bundleID, relativePath: relativePath,
                       summary: "experiment write \(written) keys")
        let output = try PropertyListSerialization.data(fromPropertyList: dictionary, format: format, options: 0)
        do {
            try Hotd0g.writeVerified(path, output, creating: original == nil)
            guard let readback = try Hotd0g.readOptional(path), readback == output else {
                throw ProbeError.rollbackFailed("readback mismatch")
            }
        } catch {
            if let original { try? Hotd0g.writeVerified(path, original, creating: false) }
            else { try? Hotd0g.remove(path) }
            throw ProbeError.rollbackFailed(LilaCopy.localized("回读不一致，已回滚到写入前状态。", "Read-back mismatch; rolled back to the pre-write state."))
        }
        return LilaCopy.localized("实验写入完成：\(written) 个候选键（跳过 \(skipped) 个非布尔同名键）。未保证生效。", "Experimental write done: \(written) candidate keys (\(skipped) non-boolean names skipped). Not guaranteed to take effect.")
    }

    /// Music-app targeted repair: deletes only conflict keys that this
    /// tool itself could have written (the generated/candidate/remote
    /// universe), never the app's own unrelated keys.
    static func repairFloatingPlayer(bundleID: String, remoteKeys: [String]) throws -> String {
        guard floatingPlayerBundleIDs.contains(bundleID) else {
            return LilaCopy.localized("该应用不在音乐类定点修复范围内。", "This app is not in the music repair scope.")
        }
        let container = try verifiedContainer(for: bundleID)
        try Hotd0g.grant(container)
        let relativePath = "Library/Preferences/\(bundleID).plist"
        let path = container + "/" + relativePath
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let original = try Hotd0g.readOptional(path),
              let parsedDictionary = (try? PropertyListSerialization.propertyList(from: original, format: &format)) as? [String: Any] else {
            return LilaCopy.localized("偏好文件不存在或无法解析，没有可修复的冲突键。", "The preferences file is missing or unparseable; no conflict keys to repair.")
        }
        var dictionary = parsedDictionary
        let generated = allGeneratedKeys(for: bundleID, remoteKeys: remoteKeys)
        let removed = dictionary.keys.filter { generated.contains($0) && isConflictKey($0) }
        guard !removed.isEmpty else {
            return LilaCopy.localized("偏好里没有本工具写过的冲突键，未做修改。", "No conflict keys written by this tool were found; nothing changed.")
        }
        removed.forEach { dictionary.removeValue(forKey: $0) }
        _ = try backup(original: original, bundleID: bundleID, relativePath: relativePath,
                       summary: "floating-player repair removed \(removed.count)")
        let output = try PropertyListSerialization.data(fromPropertyList: dictionary, format: format, options: 0)
        do {
            try Hotd0g.writeVerified(path, output, creating: false)
            guard let readback = try Hotd0g.readOptional(path), readback == output else {
                throw ProbeError.rollbackFailed("readback mismatch")
            }
        } catch {
            try? Hotd0g.writeVerified(path, original, creating: false)
            throw ProbeError.rollbackFailed(LilaCopy.localized("回读不一致，已回滚到写入前状态。", "Read-back mismatch; rolled back to the pre-write state."))
        }
        return LilaCopy.localized("已删除 \(removed.count) 个本工具写过的冲突键，其余键保留。", "Removed \(removed.count) conflict keys written by this tool; other keys kept.")
    }
}
