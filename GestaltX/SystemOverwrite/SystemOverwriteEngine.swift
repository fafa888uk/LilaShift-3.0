// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemOverwriteEngine.swift
//  Line L: scoped generic file overwrite, wallet pass suffix
//  editing and jailbreak-residue cleanup — the subset of the
//  AGPL-3.0 customization-toolbox feature set (see
//  GAP-LARA.md) that LilaShift's existing file channel can
//  really serve. Reimplemented from the mechanism descriptions;
//  no upstream code is copied.
//
//  Scope, honestly stated: Hotd0gPathPolicy only routes targets
//  under /private/var/mobile (Library / Containers / Media /
//  other mobile). Targets outside that root (system fonts,
//  /private/var/db, /System/...) have an empty route plan and
//  are refused here with that reason, never faked.
//
//  Every write follows the house triple: snapshot the original
//  bytes first (into this app's Documents, keyed by a digest of
//  the target path), write in place through Hotd0g's verified
//  writer (pwrite at offset 0 + ftruncate + F_FULLFSYNC, inode
//  and owner preserved), then read back and compare. Restore
//  writes the snapshot back through the same verified path.
//  Overwrites are size-preserving: a shorter source is padded
//  with zero bytes to the target's exact length (the classic
//  overwrite semantic), and a longer source is refused.

import Foundation

enum SystemOverwriteError: LocalizedError {
    case outOfScope(String)
    case sourceTooLarge(Int, Int)
    case noSnapshot(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .outOfScope(let path):
            return LilaCopy.localized(
                "目标不在文件通道可达范围内（仅 /private/var/mobile 下路径可写）：\(path)",
                "Target is outside the file channel's reach (only paths under /private/var/mobile are writable): \(path)")
        case .sourceTooLarge(let source, let target):
            return LilaCopy.localized(
                "源文件 \(source) 字节大于目标 \(target) 字节，覆盖要求源不大于目标，未写入。",
                "Source is \(source) bytes, larger than the target's \(target) bytes; overwrite requires source ≤ target. Nothing written.")
        case .noSnapshot(let path):
            return LilaCopy.localized("没有该目标的快照，无法还原：\(path)",
                                      "No snapshot exists for this target; cannot restore: \(path)")
        case .io(let message):
            return message
        }
    }
}

enum SystemOverwriteEngine {
    // MARK: - Scope

    /// Pure scope check (unit-testable): the file channel may
    /// serve a target only when its route plan is non-empty.
    static func isInScope(_ rawPath: String) -> Bool {
        !Hotd0gPathPolicy.routePlan(for: rawPath).isEmpty
    }

    /// Zero-pads `source` to exactly `targetLength` bytes.
    /// Returns nil when the source is longer than the target.
    static func padded(_ source: Data, to targetLength: Int) -> Data? {
        guard source.count <= targetLength else { return nil }
        if source.count == targetLength { return source }
        var out = source
        out.append(Data(count: targetLength - source.count))
        return out
    }

    // MARK: - Snapshots (app Documents)

    static var snapshotRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift/SystemOverwrite", isDirectory: true)
    }

    /// Stable per-target snapshot directory name: FNV-1a digest
    /// of the canonical path, so restores survive relaunches.
    static func snapshotKey(for path: String) -> String {
        let canonical = Hotd0gPathPolicy.canonicalPrivatePath(path)
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in canonical.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    static func snapshotURL(for path: String) -> URL {
        snapshotRoot.appendingPathComponent(snapshotKey(for: path), isDirectory: true)
            .appendingPathComponent("original.bin")
    }

    static func metaURL(for path: String) -> URL {
        snapshotRoot.appendingPathComponent(snapshotKey(for: path), isDirectory: true)
            .appendingPathComponent("meta.json")
    }

    static func hasSnapshot(for path: String) -> Bool {
        FileManager.default.fileExists(atPath: snapshotURL(for: path).path)
    }

    /// Saves the target's current bytes as its snapshot, once:
    /// an existing snapshot is the true original and is never
    /// overwritten by a later apply.
    static func snapshotIfNeeded(path: String, bytes: Data) throws {
        let url = snapshotURL(for: path)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
        // snapshotTargets() discovers snapshots through
        // meta.json; a snapshot whose meta write failed would
        // exist on disk yet be invisible to restore. The meta
        // write is therefore part of the snapshot: on failure
        // the orphan bytes are removed and the error surfaces.
        do {
            let meta: [String: Any] = ["target": path, "bytes": bytes.count]
            let data = try JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys])
            try data.write(to: metaURL(for: path), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    static func snapshotTargets() -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: snapshotRoot, includingPropertiesForKeys: nil) else { return [] }
        var targets: [String] = []
        for dir in entries {
            let meta = dir.appendingPathComponent("meta.json")
            guard let data = try? Data(contentsOf: meta),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let target = obj["target"] as? String else { continue }
            targets.append(target)
        }
        return targets.sorted()
    }

    // MARK: - Overwrite / restore

    /// Size-preserving overwrite with snapshot + read-back.
    /// Returns the number of source bytes applied.
    @discardableResult
    static func overwrite(path rawPath: String, source: Data) throws -> Int {
        let path = Hotd0gPathPolicy.canonicalPrivatePath(rawPath)
        guard isInScope(path) else { throw SystemOverwriteError.outOfScope(rawPath) }
        guard let original = try Hotd0g.readOptional(path) else {
            throw SystemOverwriteError.io(LilaCopy.localized(
                "目标文件不存在或不可读：\(path)", "Target file does not exist or is unreadable: \(path)"))
        }
        guard let payload = padded(source, to: original.count) else {
            throw SystemOverwriteError.sourceTooLarge(source.count, original.count)
        }
        try snapshotIfNeeded(path: path, bytes: original)
        try Hotd0g.writeVerified(path, payload, creating: false)
        return source.count
    }

    /// Writes the snapshot bytes back (exact length, verified).
    static func restore(path rawPath: String) throws {
        let path = Hotd0gPathPolicy.canonicalPrivatePath(rawPath)
        guard isInScope(path) else { throw SystemOverwriteError.outOfScope(rawPath) }
        let url = snapshotURL(for: path)
        guard let original = try? Data(contentsOf: url) else {
            throw SystemOverwriteError.noSnapshot(path)
        }
        try Hotd0g.writeVerified(path, original, creating: false)
    }

    // MARK: - Wallet pass suffix (pass.json)

    struct PassEntry: Identifiable, Equatable {
        let dirPath: String
        var id: String { dirPath }
        var name: String { (dirPath as NSString).lastPathComponent }
        var suffix: String?
    }

    static let passRoots = [
        "/private/var/mobile/Library/Passes/Cards",
        "/private/var/mobile/Library/Passes/Passes/Cards",
    ]

    static func scanPasses() -> [PassEntry] {
        var entries: [PassEntry] = []
        let fm = FileManager.default
        for root in passRoots {
            try? Hotd0g.grant(root)
            guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in names.sorted() {
                let dir = root + "/" + name
                let jsonPath = dir + "/pass.json"
                guard fm.fileExists(atPath: jsonPath) else { continue }
                entries.append(PassEntry(dirPath: dir, suffix: readSuffix(jsonPath: jsonPath)))
            }
        }
        return entries
    }

    static func readSuffix(jsonPath: String) -> String? {
        guard let data = (try? Hotd0g.readOptional(jsonPath)) ?? nil,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["primaryAccountSuffix"] as? String
    }

    /// Edits primaryAccountSuffix in place: snapshot first,
    /// verified write, suffix read back before reporting.
    static func setSuffix(dirPath: String, suffix: String) throws {
        let jsonPath = dirPath + "/pass.json"
        guard let data = try Hotd0g.readOptional(jsonPath),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SystemOverwriteError.io(LilaCopy.localized(
                "无法读取 pass.json，未写入。", "Could not read pass.json; nothing written."))
        }
        try snapshotIfNeeded(path: jsonPath, bytes: data)
        let trimmed = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { obj.removeValue(forKey: "primaryAccountSuffix") }
        else { obj["primaryAccountSuffix"] = trimmed }
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            throw SystemOverwriteError.io(LilaCopy.localized(
                "pass.json 编码失败，未写入。", "pass.json encoding failed; nothing written."))
        }
        try Hotd0g.writeVerified(jsonPath, out, creating: false)
        guard readSuffix(jsonPath: jsonPath) == (trimmed.isEmpty ? nil : trimmed) else {
            throw SystemOverwriteError.io(LilaCopy.localized(
                "写入后回读尾号不一致，状态未确认。", "Suffix read-back mismatch after writing; state not confirmed."))
        }
    }

    // MARK: - Residue cleanup (mobile-Library subset of the rules)

    struct ResidueRule: Equatable, Sendable {
        let root: String
        let names: [String]
        let prefixes: [String]
    }

    /// Only roots under /private/var/mobile/Library are listed:
    /// the other upstream rule roots (/var/tmp, /var/containers,
    /// /var/root) have an empty route plan in the file channel
    /// and are excluded in GAP-LARA.md (L-21).
    static let residueRules: [ResidueRule] = [
        .init(root: "/private/var/mobile/Library/Preferences",
              names: ["com.roothide.manager.plist", "com.opa334.Dopamine.roothide.plist",
                      "com.opa334.Dopamine.plist", "com.xina.jailbreak.plist",
                      "org.coolstar.SileoStore.plist", "xyz.willy.Zebra.plist"],
              prefixes: ["com.tigisoftware."]),
        .init(root: "/private/var/mobile/Library/SplashBoard/Snapshots",
              names: ["com.roothide.manager", "com.opa334.Dopamine.roothide",
                      "com.opa334.Dopamine", "com.xina.jailbreak",
                      "org.coolstar.SileoStore", "xyz.willy.Zebra",
                      "ru.domo.cocoatop64", "ws.hbang.Terminal", "com.apple.Terminal"],
              prefixes: ["com.tigisoftware."]),
        .init(root: "/private/var/mobile/Library/Cookies",
              names: ["com.johncoates.Flex.binarycookies"], prefixes: []),
        .init(root: "/private/var/mobile/Library/Logs",
              names: ["Cydia"], prefixes: []),
        .init(root: "/private/var/mobile/Library/UserConfigurationProfiles/PublicInfo",
              names: ["Flex3Patches.plist"], prefixes: []),
    ]

    /// Pure matcher (unit-testable): does `name` in `root` match
    /// any residue rule?
    static func isResidue(root: String, name: String) -> Bool {
        guard let rule = residueRules.first(where: { $0.root == root }) else { return false }
        return rule.names.contains(name) || rule.prefixes.contains { name.hasPrefix($0) }
    }

    static func scanResidue() -> [String] {
        var found: [String] = []
        let fm = FileManager.default
        for rule in residueRules {
            try? Hotd0g.grant(rule.root)
            guard let names = try? fm.contentsOfDirectory(atPath: rule.root) else { continue }
            for name in names where isResidue(root: rule.root, name: name) {
                found.append(rule.root + "/" + name)
            }
        }
        return found.sorted()
    }

    /// Deletes one residue path and verifies it is gone.
    static func deleteResidue(_ path: String) throws {
        let canonical = Hotd0gPathPolicy.canonicalPrivatePath(path)
        guard isInScope(canonical) else { throw SystemOverwriteError.outOfScope(path) }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: canonical, isDirectory: &isDir), isDir.boolValue {
            Hotd0g.removeDirectoryRecursive(canonical)
        } else {
            try Hotd0g.remove(canonical)
        }
        guard !Hotd0g.fileExists(canonical) else {
            throw SystemOverwriteError.io(LilaCopy.localized(
                "删除后回读仍存在：\(canonical)", "Still present after deletion: \(canonical)"))
        }
    }
}
