// SPDX-License-Identifier: GPL-3.0-only
//
//  DuoAdaptationEngine.swift
//  iPhone Duo full-screen adaptation: apps built with an older SDK
//  fall back to a letterboxed legacy layout on the Duo inner
//  display. LaunchServices records each app's SDK version in its
//  CoreServicesStore v2 cache; raising that recorded triple to
//  27.1.0 makes the system lay the app out adaptively, without
//  touching the app binary or re-signing it.
//
//  Compliance: the store format facts used here (v2 header, hash
//  tables, the 592/604/608-byte Bundle record layouts and their
//  field offsets, the SDK triple location, the uint16 checksum at
//  offset 6) were cross-checked against ForceDuoApp by 34306
//  (https://github.com/34306/ForceDuoApp, GPL-3.0, same license
//  as LilaShift). The parser, writer and UI in LilaShift are
//  independently implemented; no ForceDuoApp code is copied.
//  See THIRD_PARTY_NOTICES.md. Access goes through LilaShift's
//  existing token channel; nothing here adds a new escape.
//
//  Safety rules, stricter than upstream:
//  - Only verified record layouts are written; an unknown layout
//    is refused, never guessed.
//  - Only the 24-byte SDK triple of selected records and the
//    2-byte checksum may differ from the original bytes; the
//    candidate is byte-diffed and re-parsed before any write,
//    and validated by CoreServicesStore itself.
//  - The untouched store is backed up before writing; the live
//    write is in place (pwrite + fsync), read back and verified,
//    and rolled back on any mismatch.
//  - An app already at/above the target SDK with no LilaShift
//    record is treated as natively adapted and is never written
//    back to a guessed legacy version (upstream issue #37).
//

import Darwin
import Foundation
import UIKit

struct DuoSDKVersion: Comparable, Hashable, Codable, CustomStringConvertible {
    var major: Int
    var minor: Int
    var patch: Int

    static func < (a: DuoSDKVersion, b: DuoSDKVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    var description: String {
        patch == 0 ? "\(major).\(minor)" : "\(major).\(minor).\(patch)"
    }
}

struct DuoAppRecord: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let signer: String
    let containerUUID: String
    let bundleName: String
    let sdk: DuoSDKVersion
    /// Byte offset of the 24-byte SDK triple inside the store.
    let sdkOffset: Int

    var id: String { bundleID }
}

enum DuoAdaptationError: LocalizedError {
    case message(String)

    static func zh(_ chinese: String, _ english: String) -> DuoAdaptationError {
        .message(LilaCopy.localized(chinese, english))
    }

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

extension DuoAdaptationError {
    /// Map raw system errors (e.g. NSPOSIXErrorDomain 1 EPERM from
    /// the sandbox when the hotd0g lease/token does not cover the
    /// LaunchServices container) to Simplified Chinese guidance
    /// instead of leaking the raw domain/code to the user.
    static func from(_ error: Error) -> DuoAdaptationError {
        if let duo = error as? DuoAdaptationError { return duo }
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain, ns.code == 1 || ns.code == 13 {
            return .zh(
                "未获得访问权限：系统拒绝访问 LaunchServices 缓存，未做任何修改。请确认状态栏美化通道可用（随机包名证书需重新导入令牌），然后重启紫序再试；仍失败请截图反馈。",
                "Access denied: iOS refused access to the LaunchServices cache. Nothing was changed. Make sure the token channel works (re-import the token for random-bundle certificates), restart LilaShift and retry.")
        }
        if ns.domain == NSCocoaErrorDomain,
           ns.code == NSFileReadNoPermissionError || ns.code == NSFileWriteNoPermissionError {
            return .zh(
                "未获得访问权限：系统拒绝访问 LaunchServices 缓存，未做任何修改。请确认状态栏美化通道可用（随机包名证书需重新导入令牌），然后重启紫序再试。",
                "Access denied: iOS refused access to the LaunchServices cache. Nothing was changed. Re-import the token if needed, restart LilaShift and retry.")
        }
        return .zh(
            "操作失败，未做任何修改。原因：\(error.localizedDescription)",
            "Failed. Nothing was changed. Reason: \(error.localizedDescription)")
    }
}

enum DuoAdaptationEngine {
    static let maxStoreBytes = 64 * 1024 * 1024
    private static let storePathKey = "DuoAdaptation.storePath"

    // MARK: - Record layouts (verified sizes only)

    private struct Layout {
        let size: UInt32
        let identifier: Int
        let identifier2: Int
        let kind: Int
        let sdk: Int
        let name: Int
        let name2: Int
        let signer: Int
        let bundleName: Int
        let placeholder: Int
    }

    /// 592 bytes: iOS 27.1 Duo. 604: earlier 27.3 betas.
    /// 608: iOS 27.3 beta 3. Any other size is refused.
    private static let layouts: [UInt32: Layout] = [
        608: Layout(size: 608, identifier: 0x0c, identifier2: 0x18, kind: 0x1c,
                    sdk: 0x48, name: 0x78, name2: 0x08, signer: 0x88,
                    bundleName: 0x148, placeholder: 0x248),
        604: Layout(size: 604, identifier: 0x0c, identifier2: 0x18, kind: 0x1c,
                    sdk: 0x48, name: 0x78, name2: 0x08, signer: 0x88,
                    bundleName: 0x144, placeholder: 0x244),
        592: Layout(size: 592, identifier: 0x0c, identifier2: 0x14, kind: 0x18,
                    sdk: 0x44, name: 0x74, name2: 0x08, signer: 0x84,
                    bundleName: 0x140, placeholder: 0x23c),
    ]

    // MARK: - Pure parsing

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    private static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        UInt64(u32(bytes, offset)) | UInt64(u32(bytes, offset + 4)) << 32
    }

    /// Hash table hanging off a catalog unit: key -> unit offset.
    private static func hashTable(_ bytes: [UInt8], unit: Int) -> [UInt32: Int]? {
        let length = bytes.count
        guard unit + 0x50 <= length, u32(bytes, unit + 4) >= 0x48 else { return nil }
        let hash = Int(u32(bytes, unit + 0x4c))
        guard hash > 0, hash + 4 <= length else { return nil }
        let buckets = Int(u32(bytes, hash))
        guard buckets <= (length - hash - 4) / 8 else { return nil }
        var units: [UInt32: Int] = [:]
        for bucket in 0..<buckets {
            let header = hash + 4 + bucket * 8
            let count = Int(u32(bytes, header))
            if count == 0 { continue }
            let start = Int(u32(bytes, header + 4))
            guard start <= length, count <= (length - start) / 8 else { return nil }
            for index in 0..<count {
                let slot = start + index * 8
                let key = u32(bytes, slot)
                let offset = u32(bytes, slot + 4)
                if offset == UInt32.max { continue }
                let unitOffset = Int(offset)
                guard unitOffset + 8 <= length,
                      Int(u32(bytes, unitOffset + 4)) <= length - unitOffset - 8
                else { return nil }
                if let existing = units[key], existing != unitOffset { return nil }
                units[key] = unitOffset
            }
        }
        return units
    }

    private static func unitText(_ bytes: [UInt8], unit: Int, maximum: Int) -> String? {
        var size = min(Int(u32(bytes, unit + 4)), maximum)
        guard unit + 8 + size <= bytes.count else { return nil }
        while size > 0, bytes[unit + 8 + size - 1] == 0 { size -= 1 }
        return String(bytes: Array(bytes[(unit + 8)..<(unit + 8 + size)]), encoding: .utf8)
    }

    private static func recordText(_ bytes: [UInt8], strings: [UInt32: Int],
                                   body: Int, field: Int) -> String? {
        let key = u32(bytes, body + field)
        if key & 1 == 1 {
            // Short names packed as five 6-bit alphabet indices.
            let alphabet = Array("\0 abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8)
            var result: [UInt8] = []
            for index in stride(from: 4, through: 0, by: -1) {
                let value = alphabet[Int((key >> UInt32(2 + 6 * index)) & 63)]
                if value != 0 { result.append(value) }
            }
            return String(bytes: result, encoding: .ascii)
        }
        guard let unit = strings[key] else { return nil }
        return unitText(bytes, unit: unit, maximum: 512)
    }

    /// Parse every user app out of a CoreServicesStore v2 image.
    /// Throws on any structural mismatch; nothing is guessed.
    static func parse(_ data: Data) throws -> [DuoAppRecord] {
        let bytes = [UInt8](data)
        guard bytes.count >= 0x64, bytes.count <= maxStoreBytes,
              Array(bytes[0..<5]) == Array("bdsl\u{02}".utf8),
              u32(bytes, 20) & 0x4000_0000 != 0,
              let catalog = hashTable(bytes, unit: 20)
        else {
            throw DuoAdaptationError.zh(
                "LaunchServices 缓存格式不匹配，未做任何修改。",
                "The LaunchServices cache format does not match. Nothing was changed.")
        }
        var bundles: [UInt32: Int]?
        var strings: [UInt32: Int]?
        for unit in catalog.values {
            switch unitText(bytes, unit: unit, maximum: 0x30) {
            case "Bundle": bundles = hashTable(bytes, unit: unit)
            case "<string>": strings = hashTable(bytes, unit: unit)
            default: break
            }
        }
        guard let bundles, !bundles.isEmpty, let strings, !strings.isEmpty else {
            throw DuoAdaptationError.zh(
                "LaunchServices 缓存缺少应用表，未做任何修改。",
                "The LaunchServices cache is missing its app tables. Nothing was changed.")
        }

        var seen = Set<String>()
        var apps: [DuoAppRecord] = []
        for unit in bundles.values {
            let size = u32(bytes, unit + 4)
            guard let layout = layouts[size] else { continue }
            let body = unit + 8
            guard body + Int(size) <= bytes.count else { continue }
            let key = u32(bytes, body + layout.identifier)
            guard u32(bytes, body + layout.identifier2) == key,
                  u32(bytes, body + layout.kind) == 2,
                  let identifier = recordText(bytes, strings: strings, body: body, field: layout.identifier),
                  !identifier.isEmpty, !identifier.hasSuffix(".xctrunner"),
                  let bundleName = recordText(bytes, strings: strings, body: body, field: layout.bundleName),
                  bundleName.hasSuffix(".app"), !bundleName.contains("/"),
                  let placeholder = recordText(bytes, strings: strings, body: body, field: layout.placeholder)
            else { continue }
            let parent = (placeholder as NSString).deletingLastPathComponent
            guard (placeholder as NSString).lastPathComponent == "SerializedPlaceholder.ipa",
                  (parent as NSString).deletingLastPathComponent
                      == "/private/var/containers/Bundle/Application",
                  UUID(uuidString: (parent as NSString).lastPathComponent) != nil
            else { continue }
            guard !seen.contains(identifier) else {
                throw DuoAdaptationError.zh(
                    "LaunchServices 缓存里有重复的应用记录，已拒绝写入。",
                    "The LaunchServices cache holds duplicate app records; refusing to write.")
            }
            seen.insert(identifier)
            let sdkOffset = body + layout.sdk
            let major = u64(bytes, sdkOffset)
            let minor = u64(bytes, sdkOffset + 8)
            let patch = u64(bytes, sdkOffset + 16)
            guard major <= 99, minor <= 99, patch <= 99 else {
                throw DuoAdaptationError.zh(
                    "应用 \(identifier) 的 SDK 记录异常，布局不匹配，未做任何修改。",
                    "Implausible SDK record for \(identifier); layout mismatch. Nothing was changed.")
            }
            var name = recordText(bytes, strings: strings, body: body, field: layout.name)
            if name?.isEmpty != false {
                name = recordText(bytes, strings: strings, body: body, field: layout.name2)
            }
            if name?.isEmpty != false {
                name = (bundleName as NSString).deletingPathExtension
            }
            apps.append(DuoAppRecord(
                bundleID: identifier,
                name: name?.isEmpty == false ? name! : identifier,
                signer: recordText(bytes, strings: strings, body: body, field: layout.signer) ?? "",
                containerUUID: (parent as NSString).lastPathComponent,
                bundleName: bundleName,
                sdk: DuoSDKVersion(major: Int(major), minor: Int(minor), patch: Int(patch)),
                sdkOffset: sdkOffset))
        }
        guard apps.count >= 3 else {
            throw DuoAdaptationError.zh(
                "没有在 LaunchServices 缓存里找到足够的应用记录，未做任何修改。",
                "Too few app records in the LaunchServices cache. Nothing was changed.")
        }
        return apps.sorted {
            // Douyin first: it is the app this page was built for.
            if ($0.bundleID == "com.ss.iphone.ugc.Aweme") != ($1.bundleID == "com.ss.iphone.ugc.Aweme") {
                return $0.bundleID == "com.ss.iphone.ugc.Aweme"
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - Candidate building

    /// Build the patched image in memory. Only the SDK triples of
    /// `changes` differ; the checksum is fixed afterwards by
    /// `validatedCandidate`.
    static func candidate(original: Data, apps: [DuoAppRecord],
                          changes: [String: DuoSDKVersion]) throws
        -> (data: Data, changed: [DuoAppRecord], summary: String) {
        var candidate = [UInt8](original)
        var changed: [DuoAppRecord] = []
        var lines: [String] = []
        for app in apps {
            guard let target = changes[app.bundleID] else { continue }
            guard target.major >= 1, target.major <= 99,
                  target.minor <= 99, target.patch <= 99 else {
                throw DuoAdaptationError.zh(
                    "\(app.bundleID) 的目标版本无效，未写入。",
                    "Invalid target version for \(app.bundleID). Nothing written.")
            }
            if target == app.sdk { continue }
            for (index, value) in [target.major, target.minor, target.patch].enumerated() {
                let offset = app.sdkOffset + index * 8
                var raw = UInt64(value).littleEndian
                withUnsafeBytes(of: &raw) { candidate.replaceSubrange(offset..<(offset + 8), with: $0) }
            }
            changed.append(app)
            lines.append("• \(app.name): \(app.sdk) → \(target)")
        }
        return (Data(candidate), changed, lines.joined(separator: "\n"))
    }

    /// Fix the checksum through CoreServicesStore, prove the
    /// candidate opens, differs only in allowed bytes, and parses
    /// back to exactly the requested SDKs.
    private static func validatedCandidate(original: Data, apps: [DuoAppRecord],
                                           changes: [String: DuoSDKVersion]) throws
        -> (data: Data, changed: [DuoAppRecord], summary: String) {
        let built = try candidate(original: original, apps: apps, changes: changes)
        guard !built.changed.isEmpty else { return built }
        var bytes = [UInt8](built.data)

        let work = try workDirectory()
        let candidatePath = work.appendingPathComponent("candidate.csstore").path
        try Data(bytes).write(to: URL(fileURLWithPath: candidatePath), options: .atomic)
        var checksum: NSNumber?
        if !GXDuoStoreOpens(candidatePath, &checksum) {
            guard let value = checksum?.uint16Value else {
                throw DuoAdaptationError.zh(
                    "无法计算缓存校验和，未写入。",
                    "Could not compute the cache checksum. Nothing written.")
            }
            bytes[6] = UInt8(value & 0xff)
            bytes[7] = UInt8(value >> 8)
            try Data(bytes).write(to: URL(fileURLWithPath: candidatePath), options: .atomic)
            guard GXDuoStoreOpens(candidatePath, nil) else {
                throw DuoAdaptationError.zh(
                    "修正校验和后缓存仍无效，未写入。",
                    "The draft is invalid after the checksum fix. Nothing written.")
            }
        }

        var allowed = Set(6..<8)
        for app in built.changed { allowed.formUnion(app.sdkOffset..<(app.sdkOffset + 24)) }
        let originalBytes = [UInt8](original)
        for index in bytes.indices where bytes[index] != originalBytes[index] {
            guard allowed.contains(index) else {
                throw DuoAdaptationError.zh(
                    "草稿改动了允许范围外的字节，未写入。",
                    "The draft changed bytes outside the allowed fields. Nothing written.")
            }
        }
        let reparsed = try parse(Data(bytes))
        guard reparsed.count == apps.count else {
            throw DuoAdaptationError.zh(
                "草稿回读解析不一致，未写入。",
                "The draft did not parse back correctly. Nothing written.")
        }
        let byID = Dictionary(uniqueKeysWithValues: reparsed.map { ($0.bundleID, $0.sdk) })
        for app in built.changed {
            guard byID[app.bundleID] == changes[app.bundleID] else {
                throw DuoAdaptationError.zh(
                    "草稿回读的 SDK 与目标不一致，未写入。",
                    "The draft SDK does not match the target. Nothing written.")
            }
        }
        return (Data(bytes), built.changed, built.summary)
    }

    // MARK: - Store discovery and IO

    private static func workDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent("DuoAdaptation", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func isStoreName(_ name: String) -> Bool {
        name.hasPrefix("com.apple.LaunchServices-") && name.hasSuffix(".csstore")
    }

    /// Newest active store inside one directory, or nil.
    private static func storeIn(directory: String) -> String? {
        Hotd0g.consumeSavedTokens()
        try? Hotd0g.grant(directory)
        let names = Hotd0g.listDirectory(directory).filter(isStoreName)
        return names
            .map { directory + "/" + $0 }
            .max { (Hotd0g.modificationDate($0) ?? .distantPast)
                < (Hotd0g.modificationDate($1) ?? .distantPast) }
    }

    private static func candidateDirectories() -> [String] {
        var dirs: [String] = []
        func add(_ path: String?) {
            guard let path, !path.isEmpty, !dirs.contains(path) else { return }
            dirs.append(path)
        }
        if let saved = UserDefaults.standard.string(forKey: storePathKey) {
            add((saved as NSString).deletingLastPathComponent)
        }
        if let known = UserDefaults.standard.string(forKey: "GestaltX.launch.database") {
            add((known as NSString).deletingLastPathComponent)
        }
        add("/private/var/containers/Data/System/com.apple.lsd/Library/Caches")
        add("/private/var/db/lsd")
        // lsd's own container lives under one of these roots with a
        // UUID name; scan them for a Caches folder holding a store.
        for root in ["/private/var/mobile/Containers/Data/InternalDaemon",
                     "/private/var/containers/Data/System"] {
            Hotd0g.consumeSavedTokens()
            try? Hotd0g.grant(root)
            for name in Hotd0g.listDirectory(root)
            where UUID(uuidString: name) != nil || name.hasPrefix("com.apple.lsd") {
                add(root + "/" + name + "/Library/Caches")
            }
        }
        return dirs
    }

    /// Run `body` holding the worse_query lease for the store's
    /// InternalDaemon container, the same access the app-inventory
    /// features use. Without the lease the sandbox denies both
    /// listing the container and opening the store, which is why
    /// the guessed-directory scan alone reported "not found" on
    /// device. When no lease can be acquired, still try directly
    /// (unsandboxed installs and hotd0g tokens need none).
    static func withStoreLease<T>(path: String, _ body: () throws -> T) throws -> T {
        guard let container = GXLaunchServicesDatabase.storeContainer(forPath: path)
        else { return try body() }
        var outcome: Result<T, Error>?
        let ran = GXCustomizationAccess.withLease(for: container) {
            outcome = Result { try body() }
        }
        if ran, let outcome { return try outcome.get() }
        return try body()
    }

    private static func readStoreFile(_ path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_size >= 0x64,
              info.st_size <= off_t(maxStoreBytes) else { return nil }
        return readAll(fd: fd, count: Int(info.st_size))
    }

    /// Locate, read and parse the live store. Primary route is
    /// the shared LaunchServices discovery (fsgetpath inode scan
    /// + container validation); the directory guesses remain a
    /// fallback for layouts the scan does not recognise.
    static func load() throws -> (path: String, data: Data, apps: [DuoAppRecord]) {
        var lastError: Error?
        var paths: [String] = []
        if let discovered = GXLaunchServicesDatabase.storePathDiscoveringIfNeeded(true) {
            paths.append(discovered)
        }
        for directory in candidateDirectories() {
            if let path = storeIn(directory: directory), !paths.contains(path) {
                paths.append(path)
            }
        }
        for path in paths {
            do {
                let data = try withStoreLease(path: path) { () -> Data? in
                    if let direct = readStoreFile(path) { return direct }
                    let directory = (path as NSString).deletingLastPathComponent
                    try? Hotd0g.grant(directory)
                    return try Hotd0g.readOptional(path)
                }
                guard let data, data.count >= 0x64,
                      data.count <= maxStoreBytes else { continue }
                let apps = try parse(data)
                UserDefaults.standard.set(path, forKey: storePathKey)
                return (path, data, apps)
            } catch {
                lastError = error
            }
        }
        if let lastError { throw DuoAdaptationError.from(lastError) }
        throw DuoAdaptationError.zh(
            "找不到 LaunchServices 缓存。需要 令牌通道，且当前 iOS 版本未修复该通道。",
            "Could not locate the LaunchServices cache. This needs the token channel on an iOS version that has not patched it.")
    }

    static func loadApps() throws -> [DuoAppRecord] {
        try load().apps
    }

    // MARK: - Apply

    /// The outcome of an apply: the human-readable summary,
    /// plus the SDK each changed app had in the store at the
    /// moment of the write. Callers recording "originals" for
    /// a later restore must use these pre-write values — the
    /// reading a page captured when it loaded can be older
    /// than the write itself.
    struct ApplyOutcome {
        let summary: String
        let preWriteSDKs: [String: DuoSDKVersion]
    }

    /// Write the requested SDK triples into the live store.
    static func apply(changes: [String: DuoSDKVersion]) throws -> ApplyOutcome {
        do {
            let (path, original, apps) = try load()
            let preWrite = Dictionary(uniqueKeysWithValues:
                apps.filter { changes[$0.bundleID] != nil }
                    .map { ($0.bundleID, $0.sdk) })
            let summary = try withStoreLease(path: path) {
                try applyLocked(path: path, original: original, apps: apps, changes: changes)
            }
            return ApplyOutcome(summary: summary, preWriteSDKs: preWrite)
        } catch {
            throw DuoAdaptationError.from(error)
        }
    }

    private static func applyLocked(path: String, original: Data, apps: [DuoAppRecord],
                                    changes: [String: DuoSDKVersion]) throws -> String {
        let directory = (path as NSString).deletingLastPathComponent
        do {
            try Hotd0g.grant(directory)
        } catch {
            // The lease may cover the container root but not the
            // Caches folder itself; try the ancestors before giving
            // up, then report in Simplified Chinese.
            var granted = false
            var ancestor = directory
            for _ in 0..<3 {
                ancestor = (ancestor as NSString).deletingLastPathComponent
                if (try? Hotd0g.grant(ancestor)) != nil { granted = true; break }
            }
            if !granted { throw DuoAdaptationError.from(error) }
        }

        // The untouched store must validate before we touch it.
        let work = try workDirectory()
        let originalPath = work.appendingPathComponent("original.csstore").path
        try original.write(to: URL(fileURLWithPath: originalPath), options: .atomic)
        guard GXDuoStoreOpens(originalPath, nil) else {
            throw DuoAdaptationError.zh(
                "当前缓存未通过系统校验，未写入。",
                "The current cache failed the CoreServicesStore check. Nothing written.")
        }

        let built = try validatedCandidate(original: original, apps: apps, changes: changes)
        guard !built.changed.isEmpty else {
            return LilaCopy.localized("没有需要写入的改动。", "There are no changes to write.")
        }

        // Back up the untouched store (keep the newest five).
        let backups = work.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        let backupName = stamp.string(from: Date()) + "-" + (path as NSString).lastPathComponent
        try original.write(to: backups.appendingPathComponent(backupName), options: .atomic)
        let old = ((try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []).sorted()
        for name in old.dropLast(5) {
            try? FileManager.default.removeItem(at: backups.appendingPathComponent(name))
        }

        // In-place write of only the allowed fields, then verify.
        let fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            throw DuoAdaptationError.zh(
                "iOS 不允许打开缓存写入（errno \(errno)），未写入。",
                "iOS did not allow opening the cache for writing (errno \(errno)). Nothing written.")
        }
        defer { close(fd) }
        var before = stat()
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &before) == 0,
              before.st_size == off_t(original.count),
              readAll(fd: fd, count: original.count) == original else {
            throw DuoAdaptationError.zh(
                "系统刚改动或锁定了缓存，请重试。",
                "LaunchServices just changed or locked the cache. Please try again.")
        }
        let candidateBytes = [UInt8](built.data)
        let originalBytes = [UInt8](original)
        var wrote = true
        for app in built.changed {
            wrote = wrote && pwriteAll(fd: fd, bytes: candidateBytes,
                                      range: app.sdkOffset..<(app.sdkOffset + 24))
        }
        wrote = wrote && pwriteAll(fd: fd, bytes: candidateBytes, range: 6..<8)
        wrote = wrote && fsync(fd) == 0
        let after = readAll(fd: fd, count: original.count)
        var checksum: NSNumber?
        let verified = wrote && after == built.data
            && GXDuoStoreOpens(path, &checksum)
        if !verified {
            var restored = true
            for app in built.changed {
                restored = restored && pwriteAll(fd: fd, bytes: originalBytes,
                                                 range: app.sdkOffset..<(app.sdkOffset + 24))
            }
            restored = restored && pwriteAll(fd: fd, bytes: originalBytes, range: 6..<8)
            restored = restored && fsync(fd) == 0
                && readAll(fd: fd, count: original.count) == original
            throw DuoAdaptationError.zh(
                restored
                    ? "写入后校验失败，已恢复原始字节。"
                    : "写入失败且无法恢复，备份在应用支持目录 DuoAdaptation/Backups。",
                restored
                    ? "The write could not be verified; the original bytes were restored."
                    : "The write failed and could not be restored. A backup is in DuoAdaptation/Backups.")
        }
        return LilaCopy.localized(
            "已写入并校验 \(built.changed.count) 个应用：\n\(built.summary)",
            "Wrote and verified \(built.changed.count) app(s):\n\(built.summary)")
    }

    private static func readAll(fd: Int32, count: Int) -> Data? {
        var data = Data(count: count)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var done = 0
            while done < count {
                let n = pread(fd, base.advanced(by: done), count - done, off_t(done))
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        return ok ? data : nil
    }

    private static func pwriteAll(fd: Int32, bytes: [UInt8], range: Range<Int>) -> Bool {
        bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return false }
            let n = pwrite(fd, base.advanced(by: range.lowerBound),
                           range.count, off_t(range.lowerBound))
            return n == range.count
        }
    }
}
