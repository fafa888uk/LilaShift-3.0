// SPDX-License-Identifier: GPL-3.0-only
//
//  DeepSlim.swift
//  Line I1 / T-08 + 2-32: deep app slimming — static cache
//  targets plus log / tmp / cached-media / offline-resource
//  classes, with binary and database guards.
//
//  Ported from 3106 v3.2.14 (QuinnTangO/3106, GPL-3.0)
//  helpers/DeepSlimCore.swift, whose target classes trace to
//  Erosion-CN v1.0.19's DeepAppSlimmingView (GPL-3.0). The
//  upstream Documents business-path specs (WeChat MMResourceMgr,
//  mini-program code directories and similar) are deliberately
//  NOT carried over: LilaShift does not hardcode other apps'
//  business paths. Only non-Documents regenerable cache/resource
//  directories and the generic file classes below are targeted.
//  See Licenses/ThirdPartyNotices.txt.
//
//  Write discipline: cleaning is a three-piece set. Before any
//  deletion, every candidate file is copied into a local backup
//  bundle (path + size + SHA-256 manifest); deletion happens
//  only for files whose backup copy verified; afterwards the
//  freed bytes are re-measured and reported. Restore copies a
//  backup bundle back into the container. Files guarded as
//  databases, executables or protected names are never
//  candidates, whatever their size.

import Foundation
import SwiftUI

enum DeepSlimCategory: String, CaseIterable, Equatable, Sendable {
    case log
    case temporaryDownload
    case cacheMedia
    case offlineResource

    var title: String {
        switch self {
        case .log: return L("Logs")
        case .temporaryDownload: return L("Temporary downloads")
        case .cacheMedia: return L("Cached media")
        case .offlineResource: return L("Offline resources")
        }
    }
}

struct DeepSlimCandidate: Identifiable, Equatable, Sendable {
    let relativePath: String
    let sizeBytes: Int64
    let category: DeepSlimCategory
    var id: String { relativePath }
}

enum DeepSlimPolicy {
    /// Static targets must reach 1 MB before they are worth a
    /// destructive pass (upstream threshold).
    static let minimumStaticTargetBytes: Int64 = 1024 * 1024
    /// Grouped log/tmp entries are listed from 16 KB up.
    static let minimumGroupedLogBytes: Int64 = 16 * 1024

    /// Non-Documents static targets: (path, category, bundleIDs
    /// or nil for any app). Regenerable media/resource caches
    /// only — no code packages, no Documents business paths.
    static let staticCacheTargets: [(relativePath: String, category: DeepSlimCategory, bundleIDs: [String]?)] = [
        ("Library/Caches/TTVideoEngineCache", .cacheMedia, nil),
        ("Library/Caches/XYVideoCache", .cacheMedia, nil),
        ("Library/WechatPrivate/finder", .cacheMedia, ["com.tencent.xin"]),
        ("Library/WechatPrivate/ting_cache", .cacheMedia, ["com.tencent.xin"]),
        ("Library/Application Support/GeckoOffline", .offlineResource,
         ["com.ss.iphone.ugc.Aweme", "com.zhiliaoapp.musically"]),
        ("Library/Application Support/ModResource", .offlineResource,
         ["tv.danmaku.bilianime"]),
    ]

    static let databaseSuffixes: [String] = [
        ".sqlite", ".sqlite3", ".db", ".db3", ".s3db", ".realm",
        "-wal", "-shm", "-journal",
    ]

    static let executableOrCodeExtensions: Set<String> = [
        "dylib", "so", "a", "framework", "appex", "app", "bundle", "ipa", "apk",
        "mobileprovision", "provisionprofile", "entitlements", "sh", "bash", "zsh",
        "py", "rb", "macho", "o", "ko", "elf",
    ]

    static let logExtensions: Set<String> = ["log", "logs", "trace", "crash", "ips"]
    static let temporaryExtensions: Set<String> = [
        "tmp", "temp", "download", "part", "partial", "crdownload", "pending",
    ]
    static let mediaExtensions: Set<String> = [
        "mp4", "mov", "m4v", "webm", "ts", "mkv", "mp3", "m4a", "aac", "wav",
        "ogg", "opus", "png", "jpg", "jpeg", "gif", "webp", "heic", "heif",
        "bmp", "avif",
    ]

    static let protectedExactNames: Set<String> = [
        "cookies", "cookie", "httpstorages", "keychain", "keychains",
        "keychain-2.db", "keychain-backup.plist", "login.keychain-db",
        "metadata", "metadata.db", "cache.db", "caches.db", "info.plist",
        "preferences", "saved application state", "fscacheddata",
        "webkit", "webkits", "snapshots",
    ]

    static func isMachOOrELFMagic(firstBytes: Data) -> Bool {
        let bytes = [UInt8](firstBytes.prefix(4))
        guard bytes.count >= 4 else { return false }
        let magics: [[UInt8]] = [
            [0xFE, 0xED, 0xFA, 0xCE], [0xCE, 0xFA, 0xED, 0xFE],
            [0xFE, 0xED, 0xFA, 0xCF], [0xCF, 0xFA, 0xED, 0xFE],
            [0xCA, 0xFE, 0xBA, 0xBE], [0xBE, 0xBA, 0xFE, 0xCA],
            [0x7F, 0x45, 0x4C, 0x46],
        ]
        return magics.contains { $0 == bytes }
    }

    static func isProtectedDatabaseFamily(name: String) -> Bool {
        let lower = name.lowercased()
        if databaseSuffixes.contains(where: { lower.hasSuffix($0) }) { return true }
        return lower.contains("-journal") || lower.hasSuffix(".mj")
    }

    static func isExecutableOrBundleName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasSuffix(".app") || lower.hasSuffix(".appex")
            || lower.hasSuffix(".framework") || lower.hasSuffix(".dylib")
            || lower.hasSuffix(".bundle") { return true }
        let ext = (lower as NSString).pathExtension
        return !ext.isEmpty && executableOrCodeExtensions.contains(ext)
    }

    /// The guard every candidate must pass: not a protected
    /// name, not a database family member, not code.
    static func isGuarded(name: String) -> Bool {
        protectedExactNames.contains(name.lowercased())
            || isProtectedDatabaseFamily(name: name)
            || isExecutableOrBundleName(name)
    }

    /// Classifies one file inside the generic (non-static)
    /// classes, or returns nil when it is not a slimming target.
    static func genericCategory(relativePath: String, sizeBytes: Int64) -> DeepSlimCategory? {
        let name = (relativePath as NSString).lastPathComponent
        guard !isGuarded(name: name) else { return nil }
        let ext = (name.lowercased() as NSString).pathExtension
        let inTmp = relativePath.hasPrefix("tmp/") || relativePath.contains("/tmp/")
        let inCaches = relativePath.contains("/Caches/")
        if logExtensions.contains(ext) {
            return sizeBytes >= minimumGroupedLogBytes ? .log : nil
        }
        if temporaryExtensions.contains(ext) || inTmp {
            return sizeBytes >= minimumGroupedLogBytes ? .temporaryDownload : nil
        }
        if mediaExtensions.contains(ext), inCaches {
            return sizeBytes >= minimumGroupedLogBytes ? .cacheMedia : nil
        }
        return nil
    }
}

enum DeepSlimEngine {
    struct BackupManifest: Codable, Equatable {
        struct Entry: Codable, Equatable {
            let relativePath: String
            let sizeBytes: Int64
            let sha256: String
        }
        let bundleID: String
        let createdAt: Date
        let entries: [Entry]
    }

    static var backupsRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift/DeepSlimBackups", isDirectory: true)
    }

    /// Read-only candidate scan of one container: static
    /// targets first (whole-directory candidates at the file
    /// level), then the generic classes under Caches and tmp.
    static func scan(containerRoot: URL, bundleID: String) -> [DeepSlimCandidate] {
        var candidates: [DeepSlimCandidate] = []
        var seen = Set<String>()
        for target in DeepSlimPolicy.staticCacheTargets {
            if let ids = target.bundleIDs, !ids.contains(bundleID) { continue }
            let dir = containerRoot.appendingPathComponent(target.relativePath)
            for file in filesUnder(dir, relativeBase: target.relativePath) {
                guard !seen.contains(file.relativePath) else { continue }
                seen.insert(file.relativePath)
                if file.sizeBytes >= DeepSlimPolicy.minimumStaticTargetBytes {
                    candidates.append(DeepSlimCandidate(
                        relativePath: file.relativePath,
                        sizeBytes: file.sizeBytes, category: target.category))
                }
            }
        }
        for root in ["Library/Caches", "tmp"] {
            let dir = containerRoot.appendingPathComponent(root)
            for file in filesUnder(dir, relativeBase: root) {
                guard !seen.contains(file.relativePath) else { continue }
                if let category = DeepSlimPolicy.genericCategory(
                    relativePath: file.relativePath, sizeBytes: file.sizeBytes) {
                    seen.insert(file.relativePath)
                    candidates.append(DeepSlimCandidate(
                        relativePath: file.relativePath,
                        sizeBytes: file.sizeBytes, category: category))
                }
            }
        }
        return candidates.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func filesUnder(_ dir: URL, relativeBase: String)
        -> [(relativePath: String, sizeBytes: Int64)] {
        var out: [(String, Int64)] = []
        guard let enumerator = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]) else { return out }
        for case let url as URL in enumerator {
            if DeepSlimPolicy.protectedExactNames.contains(
                url.lastPathComponent.lowercased()) {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let relative = relativeBase + "/" + url.path.dropFirst(dir.path.count + 1)
            out.append((relative, Int64(values?.fileSize ?? 0)))
        }
        return out
    }

    /// Three-piece clean: back every candidate up (verified by
    /// hash), delete only verified-backup files, then re-measure
    /// to report the bytes actually freed. Returns the backup
    /// bundle URL and the freed byte count.
    static func clean(containerRoot: URL, bundleID: String,
                      candidates: [DeepSlimCandidate]) throws -> (backup: URL, freed: Int64) {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let bundle = backupsRoot.appendingPathComponent("\(bundleID)-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        var manifestEntries: [BackupManifest.Entry] = []
        var backedUp: [DeepSlimCandidate] = []
        for candidate in candidates {
            let source = containerRoot.appendingPathComponent(candidate.relativePath)
            // Final guard at the point of no return: re-check the
            // name and the magic bytes, whatever the scan said.
            let name = (candidate.relativePath as NSString).lastPathComponent
            guard !DeepSlimPolicy.isGuarded(name: name) else { continue }
            guard let data = try? Data(contentsOf: source) else { continue }
            guard !DeepSlimPolicy.isMachOOrELFMagic(firstBytes: data) else { continue }
            let dest = bundle.appendingPathComponent(candidate.relativePath)
            try FileManager.default.createDirectory(
                at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dest, options: .atomic)
            let hash = BackupEngine.sha256Hex(of: data)
            guard BackupEngine.sha256Hex(of: try Data(contentsOf: dest)) == hash else { continue }
            manifestEntries.append(.init(relativePath: candidate.relativePath,
                                         sizeBytes: Int64(data.count), sha256: hash))
            backedUp.append(candidate)
        }
        let manifest = BackupManifest(bundleID: bundleID, createdAt: Date(),
                                      entries: manifestEntries)
        try JSONEncoder().encode(manifest).write(
            to: bundle.appendingPathComponent("manifest.json"), options: .atomic)

        var freed: Int64 = 0
        for candidate in backedUp {
            let target = containerRoot.appendingPathComponent(candidate.relativePath)
            let before = Int64((try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            try FileManager.default.removeItem(at: target)
            if !FileManager.default.fileExists(atPath: target.path) { freed += before }
        }
        return (bundle, freed)
    }

    /// Restore path: copies a backup bundle's files back into
    /// the container, verifying each by hash after the copy.
    static func restore(backupBundle: URL, containerRoot: URL) throws -> Int {
        let manifestData = try Data(contentsOf: backupBundle.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode(BackupManifest.self, from: manifestData)
        var restored = 0
        for entry in manifest.entries {
            let source = backupBundle.appendingPathComponent(entry.relativePath)
            let dest = containerRoot.appendingPathComponent(entry.relativePath)
            try FileManager.default.createDirectory(
                at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: source, to: dest)
            if BackupEngine.sha256Hex(of: try Data(contentsOf: dest)) == entry.sha256 {
                restored += 1
            }
        }
        return restored
    }

    static func backupBundles() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: backupsRoot, includingPropertiesForKeys: nil)) ?? []
    }
}

// MARK: - Page section (linked from the cache cleaner page)

struct DeepSlimView: View {
    @State private var containers: [FunContainer] = []
    @State private var selectedID: String?
    @State private var candidates: [DeepSlimCandidate] = []
    @State private var status: String?
    @State private var confirmsClean = false

    private var selected: FunContainer? {
        containers.first { $0.id == selectedID }
    }

    var body: some View {
        List {
            Section {
                Text(L("Deep slimming targets regenerable bulk: large static cache folders, logs, temporary downloads, cached media and offline resources. Databases, executables and protected folders are never touched. Everything cleaned is backed up inside this app first and can be restored."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Scan app containers")) { loadContainers() }
                if !containers.isEmpty {
                    Picker(L("App"), selection: $selectedID) {
                        Text(L("Choose an app")).tag(String?(nil))
                        ForEach(containers) { container in
                            Text(container.bundleID).tag(Optional(container.id))
                        }
                    }
                    Button(L("Measure slimming candidates")) { measure() }
                        .disabled(selected == nil)
                }
            } header: {
                Text(L("Deep Slimming"))
            }
            if !candidates.isEmpty {
                Section {
                    ForEach(candidates) { candidate in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.relativePath)
                                    .font(.caption).lineLimit(2)
                                Text(candidate.category.title)
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(FunToolsPaths.bytes(candidate.sizeBytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button(L("Back up and clean selected app"), role: .destructive) {
                        confirmsClean = true
                    }
                } header: {
                    Text(L("Candidates"))
                }
            }
            if let status {
                Section { Text(status).font(.subheadline) }
            }
        }
        .navigationTitle(L("Deep Slimming"))
        .confirmationDialog(L("Back up and clean?"), isPresented: $confirmsClean) {
            Button(L("Back up and clean"), role: .destructive) { clean() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Candidates are copied into an in-app backup bundle first; only verified copies are deleted from the app container."))
        }
    }

    private func loadContainers() {
        let scan = FunContainers.scan()
        containers = scan.containers.filter { !$0.isOwn }
        status = scan.problem
    }

    private func measure() {
        guard let selected else { return }
        candidates = DeepSlimEngine.scan(
            containerRoot: URL(fileURLWithPath: selected.path),
            bundleID: selected.bundleID)
        status = candidates.isEmpty
            ? L("No slimming candidates found in this container.")
            : String(format: L("%d candidates, %@ in total."),
                     candidates.count,
                     FunToolsPaths.bytes(candidates.reduce(0) { $0 + $1.sizeBytes }))
    }

    private func clean() {
        guard let selected else { return }
        do {
            let result = try DeepSlimEngine.clean(
                containerRoot: URL(fileURLWithPath: selected.path),
                bundleID: selected.bundleID, candidates: candidates)
            candidates = []
            status = String(format: L("Cleaned. %@ freed. Backup bundle: %@"),
                            FunToolsPaths.bytes(result.freed),
                            result.backup.lastPathComponent)
        } catch {
            status = String(format: L("Cleaning failed: %@"), error.localizedDescription)
        }
    }
}
