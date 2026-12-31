// SPDX-License-Identifier: GPL-3.0-only
//
//  AdSniffer.swift
//  Line I1 / T-03 + 2-30: splash-ad SDK sniffer (lexical
//  fingerprints + media magic + scoring), and 2-31: custom-rule
//  JSON import/export with incremental sync.
//
//  Sources (GPL-3.0, reimplemented, no code copied verbatim):
//  3106 v3.2.14 helpers/AdSnifferCore.swift (31-token lexical
//  fingerprint table + media magic + score design) and
//  Erosion-CN v1.0.19 AdSmartSnifferSheet.swift / the exact SDK
//  folder-name map in AdCacheBlockerView.swift (magic-byte
//  classification for extensionless ad assets). See
//  Licenses/ThirdPartyNotices.txt.
//
//  The sniffer is READ-ONLY: it walks a container, scores
//  candidate directories by exact SDK folder names and by the
//  magic bytes of extensionless media files inside them, and
//  reports candidates. Nothing is locked or deleted here — a
//  candidate the user confirms is saved as a custom rule, and
//  locking then goes through the existing AdLock engine with
//  its own backup / read-back / restore discipline.

import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Media magic classification

enum AdMediaMagic: String, Equatable, Sendable {
    case image
    case video
    case other

    /// Classifies a file by its first bytes, for extensionless
    /// ad assets. JPEG/PNG/GIF/WebP and ISO-BMFF still-image
    /// brands are images; BMFF movie brands are video.
    static func classify(header: Data) -> AdMediaMagic {
        let b = [UInt8](header.prefix(16))
        guard b.count >= 4 else { return .other }
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return .image } // JPEG
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return .image } // PNG
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38 { return .image } // GIF8
        if b.count >= 12,
           b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46,
           b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 { return .image } // WebP
        if b.count >= 12,
           b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            let imageBrands: Set<String> = ["heic", "heix", "avif", "mif1", "msf1", "heim", "heis"]
            return imageBrands.contains(brand) ? .image : .video
        }
        return .other
    }
}

// MARK: - Lexical fingerprints

enum AdSnifferFingerprint {
    /// Exact folder names (lowercased) of mainstream splash/ad
    /// SDKs, with the user-facing SDK name. Cross-checked
    /// against the v1.0.19 exact-name map on 2026-12-29.
    static let exactFolderNames: [String: String] = [
        "ksadsdk": "快手广告 SDK", "ksadcache": "快手广告缓存",
        "com.kwad.sdk": "快手联盟", "kwadsdk": "快手联盟 SDK",
        "buadsdk": "穿山甲广告", "csjadsdk": "穿山甲广告 SDK",
        "csjadcache": "穿山甲广告缓存", "pangle_sdk": "穿山甲 Pangle SDK",
        "panglesdk": "穿山甲 Pangle SDK", "bytedancead": "字节广告缓存",
        "ttadsdk": "字节穿山甲", "pangolinad": "穿山甲广告",
        "gromoread": "GroMore 聚合广告", "gdtmobsdk": "腾讯优量汇",
        "gdt_splash": "优量汇开屏缓存", "gdtsplash": "优量汇开屏缓存",
        "gdtadcache": "优量汇广告缓存", "gdtnetcache": "优量汇网络缓存",
        "tadcache": "腾讯广告缓存", "tencentad": "腾讯广告缓存",
        "qq_ad_cache": "腾讯广告缓存", "ylhadsdk": "优量汇广告 SDK",
        "baidumobad": "百度百青藤广告", "bd_ad_cache": "百度广告缓存",
        "baidusplashad": "百度开屏广告", "bdsplashad": "开屏广告缓存",
        "beizisdk": "倍孜开屏广告", "beiziad": "倍孜广告缓存",
        "octopusad": "章鱼广告", "jadyun": "京东直投广告",
        "jdadsdk": "京东广告 SDK", "startadimage": "开屏广告图片缓存",
        "ttadsplashsimplecache": "穿山甲开屏广告缓存",
        "sigmob": "Sigmob 广告 SDK", "windadsdk": "Sigmob / WindAd",
        "windad": "WindAd 广告缓存", "anythinksdk": "TopOn 聚合广告",
        "toponsdk": "TopOn 聚合广告 SDK", "tradplus": "TradPlus 聚合广告",
        "mintegral": "Mintegral 广告 SDK", "mtgadcache": "Mintegral 广告缓存",
        "tanxad": "阿里妈妈 Tanx 广告", "tanxsdk": "阿里妈妈 Tanx SDK",
        "sakuraad": "樱花广告 SDK", "ubixad": "优比客思广告",
        "qumengad": "趣盟广告", "googlemobileads": "Google Mobile Ads",
        "gadcache": "Google AdMob 缓存", "unityads": "Unity Ads 缓存",
        "unityadscache": "Unity Ads 缓存", "vunglecache": "Vungle 广告缓存",
        "vungle_cache": "Vungle 广告缓存", "applovin": "AppLovin 广告缓存",
        "chartboost": "Chartboost 广告缓存", "inmobicache": "InMobi 广告缓存",
        "ironsource": "ironSource 广告缓存",
        "splashad": "开屏广告缓存", "splashads": "开屏广告缓存",
        "splashadcache": "开屏广告缓存", "splash_ad": "开屏广告缓存",
        "splash_ads": "开屏广告缓存", "splashscreenad": "开屏广告缓存",
        "launchad": "启动开屏广告", "launchads": "启动开屏广告",
        "launchadcache": "启动广告缓存", "launch_ad": "启动广告缓存",
        "xhlaunchadcache": "XHLaunchAd 开屏广告", "xhlaunchad": "XHLaunchAd 开屏广告",
        "jwlaunchad": "JWLaunchAd 开屏广告", "openscreenad": "开屏广告目录",
        "open_screen_ad": "开屏广告目录", "adsplash": "开屏广告目录",
        "adcache": "应用内广告缓存", "adscache": "应用内广告缓存",
        "ad_cache": "应用内广告缓存", "ads_cache": "应用内广告缓存",
        "advertisingcache": "广告缓存目录", "startupad": "启动广告缓存",
        "startupads": "启动广告缓存", "bootad": "开机广告缓存",
        "wb_ad_cache": "微博开屏广告缓存", "welcomead": "欢迎页广告目录",
        "splashvideo": "视频开屏缓存目录", "splashimage": "图片开屏缓存目录",
        "splashcache": "开屏磁盘缓存目录", "splash_cache": "开屏磁盘缓存目录",
    ]

    /// Substring tokens for folders that are not exact matches
    /// but still smell like an ad SDK (3106's lexical table).
    static let substringTokens: [String] = [
        "adsdk", "adcache", "splashad", "launchad", "pangle",
        "mobad", "gdtmob", "ksad", "buad", "csjad", "ttad",
    ]

    static func exactName(forFolder folderName: String) -> String? {
        exactFolderNames[folderName.lowercased()]
    }

    static func containsToken(_ folderName: String) -> Bool {
        let lower = folderName.lowercased()
        return substringTokens.contains { lower.contains($0) }
    }
}

// MARK: - Sniffer

struct AdSniffCandidate: Identifiable, Equatable, Sendable {
    let relativePath: String
    let sdkName: String
    /// 0–100. Exact SDK name = 60, token hit = 30, each
    /// extensionless media file with ad-like magic adds 10
    /// (capped at +30), non-empty content adds 10.
    let score: Int
    let byteCount: Int64
    let mediaFileCount: Int
    var id: String { relativePath }
}

enum AdSniffer {
    static let searchRoots = ["Documents", "Library/Caches",
                              "Library/Application Support", "tmp"]
    static let maxDepth = 3

    /// Read-only scan of one app container. Paths already in
    /// the bundled table or the custom rules are skipped, and
    /// the AdLock never-touch components are never descended.
    static func scan(containerRoot: URL, bundleID: String) -> [AdSniffCandidate] {
        let known = Set(W6SplashAdPathTable.entries(for: bundleID).map(\.relativePath))
        var candidates: [AdSniffCandidate] = []
        for root in searchRoots {
            let rootURL = containerRoot.appendingPathComponent(root)
            walk(directory: rootURL, containerRoot: containerRoot,
                 relativeBase: root, depth: 1, known: known,
                 into: &candidates)
        }
        return candidates.sorted { $0.score != $1.score
            ? $0.score > $1.score : $0.relativePath < $1.relativePath }
    }

    private static func walk(directory: URL, containerRoot: URL,
                             relativeBase: String, depth: Int,
                             known: Set<String>,
                             into candidates: inout [AdSniffCandidate]) {
        guard depth <= maxDepth,
              let names = try? FileManager.default.contentsOfDirectory(
                atPath: directory.path) else { return }
        for name in names.sorted() where !name.hasPrefix(".") {
            if AdLockSafety.neverTouchOrDescend.contains(name.lowercased()) { continue }
            let child = directory.appendingPathComponent(name)
            let relative = relativeBase + "/" + name
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir),
                  isDir.boolValue else { continue }
            if !known.contains(relative) {
                if let sdk = AdSnifferFingerprint.exactName(forFolder: name) {
                    candidates.append(score(directory: child, relativePath: relative,
                                            sdkName: sdk, base: 60))
                } else if AdSnifferFingerprint.containsToken(name) {
                    candidates.append(score(directory: child, relativePath: relative,
                                            sdkName: L("Suspected ad SDK folder"), base: 30))
                }
            }
            walk(directory: child, containerRoot: containerRoot,
                 relativeBase: relative, depth: depth + 1, known: known,
                 into: &candidates)
        }
    }

    private static func score(directory: URL, relativePath: String,
                              sdkName: String, base: Int) -> AdSniffCandidate {
        var media = 0
        var bytes: Int64 = 0
        if let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
            for name in names where !name.hasPrefix(".") {
                let file = directory.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir),
                      !isDir.boolValue else { continue }
                bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                if (name as NSString).pathExtension.isEmpty,
                   let handle = try? FileHandle(forReadingFrom: file) {
                    let header = handle.readData(ofLength: 16)
                    try? handle.close()
                    if AdMediaMagic.classify(header: header) != .other { media += 1 }
                }
            }
        }
        var total = base + min(media, 3) * 10
        if bytes > 0 { total += 10 }
        return AdSniffCandidate(relativePath: relativePath, sdkName: sdkName,
                                score: min(total, 100), byteCount: bytes,
                                mediaFileCount: media)
    }
}

// MARK: - Custom rules + JSON import/export (2-31)

/// User-confirmed custom splash-ad rules, stored locally and
/// merged into every table lookup. JSON export/import moves
/// the custom set across devices; importing merges by
/// (bundleID, relativePath) — it never replaces the bundled
/// table and never triggers a container rescan.
enum AdCustomRuleStore {
    private static let defaultsKey = "adlock.customRules.v1"

    static func load() -> [W6SplashAdPathEntry] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(
                [W6SplashAdPathEntry].self, from: data) else { return [] }
        return decoded
    }

    static func save(_ rules: [W6SplashAdPathEntry]) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    @discardableResult
    static func add(bundleID: String, appName: String, relativePath: String) -> Bool {
        var rules = load()
        guard !rules.contains(where: {
            $0.bundleID == bundleID && $0.relativePath == relativePath
        }) else { return false }
        rules.append(W6SplashAdPathEntry(
            bundleID: bundleID, appName: appName, relativePath: relativePath,
            source: "自定义规则", verification: .pendingVerification, note: ""))
        save(rules)
        return true
    }

    static func remove(bundleID: String, relativePath: String) {
        save(load().filter {
            !($0.bundleID == bundleID && $0.relativePath == relativePath)
        })
    }

    struct ExportEnvelope: Codable, Equatable {
        let format: String
        let tableVersion: String
        let rules: [W6SplashAdPathEntry]
    }

    static func exportJSON() throws -> Data {
        let envelope = ExportEnvelope(
            format: "lilashift.adRules", tableVersion: W6SplashAdPathTable.tableVersion,
            rules: load())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    /// Merges an imported envelope (or a bare entry array, the
    /// hot-update shape) into the custom set. Returns how many
    /// rules were actually added; duplicates are skipped, not
    /// errors, so re-importing the same file is a no-op.
    @discardableResult
    static func importJSON(_ data: Data) throws -> Int {
        let decoder = JSONDecoder()
        let incoming: [W6SplashAdPathEntry]
        if let envelope = try? decoder.decode(ExportEnvelope.self, from: data) {
            incoming = envelope.rules
        } else {
            incoming = try decoder.decode([W6SplashAdPathEntry].self, from: data)
        }
        var rules = load()
        var added = 0
        for entry in incoming {
            guard !entry.bundleID.isEmpty, !entry.relativePath.isEmpty,
                  !rules.contains(where: {
                      $0.bundleID == entry.bundleID
                          && $0.relativePath == entry.relativePath
                  }) else { continue }
            rules.append(W6SplashAdPathEntry(
                bundleID: entry.bundleID, appName: entry.appName,
                relativePath: entry.relativePath, source: "导入的自定义规则",
                verification: .pendingVerification, note: entry.note))
            added += 1
        }
        if added > 0 { save(rules) }
        return added
    }
}

// MARK: - Sniffer page (linked from the splash-ad lock page)

/// Read-only sniffing UI: pick any installed app, scan its
/// container, and confirm candidates into the custom-rule set.
/// Locking a confirmed candidate happens on the lock page
/// through the normal check, because custom rules merge into
/// the table lookup.
struct AdSnifferView: View {
    @State private var apps: [W6CrossAppTarget] = []
    @State private var selectedID: String?
    @State private var candidates: [AdSniffCandidate] = []
    @State private var status: String?
    @State private var exportURL: URL?
    @State private var importing = false

    private var selected: W6CrossAppTarget? {
        apps.first { $0.bundleID == selectedID }
    }

    var body: some View {
        List {
            Section {
                Text(L("Scans app containers for splash-ad SDK folders that are not in the path table yet, using SDK folder names and the magic bytes of extensionless media files. Scanning is read-only; a candidate only becomes a rule when you add it."))
                    .font(.subheadline).foregroundStyle(.secondary)
                if !apps.isEmpty {
                    Picker(L("App"), selection: $selectedID) {
                        Text(L("Choose an app")).tag(String?(nil))
                        ForEach(apps) { app in
                            Text(app.name).tag(Optional(app.bundleID))
                        }
                    }
                    Button(L("Sniff this container")) { sniff() }
                        .disabled(selected?.containerURL == nil)
                } else {
                    Button(L("List installed apps")) { loadApps() }
                }
            } header: {
                Text(L("Ad SDK Sniffer"))
            }
            if !candidates.isEmpty {
                Section {
                    ForEach(candidates) { candidate in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.relativePath)
                                    .font(.caption).lineLimit(2)
                                Text(String(format: L("%@ · score %d · %@"),
                                            candidate.sdkName, candidate.score,
                                            FunToolsPaths.bytes(candidate.byteCount)))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L("Add rule")) { addRule(candidate) }
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text(L("Candidates"))
                }
            }
            Section {
                Button(L("Export custom rules (JSON)")) { exportRules() }
                Button(L("Import custom rules (JSON)")) { importing = true }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label(L("Share exported rules"), systemImage: "square.and.arrow.up")
                    }
                }
                if let status {
                    Text(status).font(.subheadline).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Custom rules"))
            } footer: {
                Text(L("Exported rules carry only bundle IDs and container-relative paths. Importing merges new rules in; it never replaces the built-in table and never rescans containers."))
            }
        }
        .navigationTitle(L("Ad SDK Sniffer"))
        .task { loadApps() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let added = try AdCustomRuleStore.importJSON(Data(contentsOf: url))
                status = String(format: L("Imported %d new rules."), added)
            } catch {
                status = String(format: L("Import failed: %@"), error.localizedDescription)
            }
        }
    }

    private func loadApps() {
        apps = W6CrossAppBrowser.installedApps()
    }

    private func sniff() {
        guard let selected, let root = selected.containerURL else { return }
        candidates = AdSniffer.scan(containerRoot: root, bundleID: selected.bundleID)
        status = candidates.isEmpty
            ? L("No unknown ad SDK folders were found in this container.")
            : String(format: L("%d candidates found."), candidates.count)
    }

    private func addRule(_ candidate: AdSniffCandidate) {
        guard let selected else { return }
        if AdCustomRuleStore.add(bundleID: selected.bundleID,
                                 appName: selected.name,
                                 relativePath: candidate.relativePath) {
            candidates.removeAll { $0.id == candidate.id }
            status = L("Rule added. It now appears in the lock page's check for this app.")
        }
    }

    private func exportRules() {
        do {
            let data = try AdCustomRuleStore.exportJSON()
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ad-rules.json")
            try data.write(to: url, options: .atomic)
            exportURL = url
        } catch {
            status = String(format: L("Export failed: %@"), error.localizedDescription)
        }
    }
}
