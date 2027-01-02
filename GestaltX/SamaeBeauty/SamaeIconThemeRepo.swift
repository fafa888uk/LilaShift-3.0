// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeIconThemeRepo.swift
//  Online icon-theme sources: browse a Cowabunga-format theme
//  repository JSON, download a theme .zip whose PNGs are named
//  by bundle ID, and apply it through the existing Facet
//  custom-icon writer (WebClip + IconState swap, original
//  layout backed up in place, one-tap restore-all there).
//
//  Format facts follow Samae by Mikasa-san (GPL-3.0,
//  https://github.com/Mikasa-san/Samae) and the Cowabunga theme
//  repo it reads by default. Only icons for apps actually on
//  the home screen are applied; Clock and Calendar are skipped
//  by default because their live icons animate. Sources must
//  be HTTPS, downloads are size-capped, archive entries are
//  traversal-checked before extraction, and no third-party
//  theme assets are bundled — artwork copyright stays with its
//  creators and the author credit from the repo JSON is shown.
//  This is LilaShift's own implementation; no Samae source is
//  copied. See THIRD_PARTY_NOTICES.md.
//
import Foundation
import ImageIO
import UIKit
import ZIPFoundation

struct SamaeIconThemeEntry: Codable, Identifiable, Equatable, Sendable {
    var name: String
    var description: String?
    var url: String
    var preview: String?
    var version: String?
    struct Contact: Codable, Equatable, Sendable {
        var Twitter: String?
        var GitHub: String?
    }
    var contact: Contact?

    var id: String { name + "|" + url }

    /// Author credit exactly as the source states it.
    var authorCredit: String? {
        if let twitter = contact?.Twitter,
           !twitter.trimmingCharacters(in: .whitespaces).isEmpty {
            return twitter.hasPrefix("@") ? twitter : "@" + twitter
        }
        if let github = contact?.GitHub,
           !github.trimmingCharacters(in: .whitespaces).isEmpty {
            return github
        }
        return nil
    }
}

struct SamaeImportedIcon: Identifiable, Equatable, Sendable {
    var bundleID: String
    var title: String
    var png: Data
    var id: String { bundleID }
}

struct SamaeIconThemeApplyReport: Equatable, Sendable {
    var appliedCount: Int
    var skippedNotInstalled: Int
    var skippedExcluded: Int
    var failedBundleID: String?
    /// Targets never attempted because the loop stopped at
    /// the first failure — the summary must not let them
    /// vanish into the applied/skipped counts.
    var notAttemptedCount: Int = 0
    /// Why the failed target failed, for the summary line;
    /// without it the user cannot tell a permission problem
    /// from a damaged PNG.
    var failureReason: String? = nil
}

enum SamaeIconThemeRepo {
    /// The same public Cowabunga-format source Samae ships as
    /// its default. User-replaceable; nothing is fetched until
    /// the user opens the page and loads it.
    static let defaultRepoURL =
        "https://raw.githubusercontent.com/sourcelocation/Cowabunga-theme-repo/refs/heads/main/icon-themes.json"

    static let customURLDefaultsKey = "SamaeBeauty.iconThemeRepoURL"
    static let maximumRepoBytes = 4 * 1_048_576
    static let maximumThemeBytes = 64 * 1_048_576
    static let maximumIconsPerTheme = 512

    /// Live icons that must not be frozen by a theme by default.
    static let defaultExcludedBundleIDs: Set<String> = [
        "com.apple.mobiletimer",   // Clock: live second hand
        "com.apple.mobilecal",     // Calendar: live date
    ]

    /// Clock / Calendar bundle IDs, individually skippable
    /// (line H, S-02): each live icon gets its own switch so a
    /// user who only cares about the live date can still theme
    /// the Clock, and vice versa. Both default to skipped.
    static let clockBundleID = "com.apple.mobiletimer"
    static let calendarBundleID = "com.apple.mobilecal"
    static let skipClockDefaultsKey = "SamaeBeauty.iconThemeSkipClock"
    static let skipCalendarDefaultsKey = "SamaeBeauty.iconThemeSkipCalendar"

    static var skipClock: Bool {
        get {
            UserDefaults.standard.object(forKey: skipClockDefaultsKey) == nil
                ? true : UserDefaults.standard.bool(forKey: skipClockDefaultsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: skipClockDefaultsKey) }
    }

    static var skipCalendar: Bool {
        get {
            UserDefaults.standard.object(forKey: skipCalendarDefaultsKey) == nil
                ? true : UserDefaults.standard.bool(forKey: skipCalendarDefaultsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: skipCalendarDefaultsKey) }
    }

    /// The exclusion set implied by the two switches. Pure, so
    /// the counts the UI promises match what the writer does.
    static func excludedBundleIDs(skipClock: Bool, skipCalendar: Bool) -> Set<String> {
        var excluded: Set<String> = []
        if skipClock { excluded.insert(clockBundleID) }
        if skipCalendar { excluded.insert(calendarBundleID) }
        return excluded
    }

    /// Exclusions from the persisted switches.
    static var currentExcludedBundleIDs: Set<String> {
        excludedBundleIDs(skipClock: skipClock, skipCalendar: skipCalendar)
    }

    // MARK: - Source URL (pure, unit-tested)

    /// HTTPS only. A theme source decides what gets written to
    /// the home screen, so plain HTTP and credential-bearing
    /// URLs are refused outright.
    static func validatedSourceURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil
        else {
            throw SamaeBeautyError.invalidInput(LilaCopy.localized(
                "主题源必须是 https 地址（不带账号密码）。",
                "The theme source must be an https URL without credentials."))
        }
        return url
    }

    /// Resolve a repo-relative entry URL against the JSON's
    /// folder. The result must still be HTTPS.
    static func absoluteURL(_ relative: String, base: URL) -> URL? {
        let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let resolved: URL?
        if let direct = URL(string: trimmed), direct.scheme != nil {
            resolved = direct
        } else {
            resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL
        }
        guard let resolved, resolved.scheme?.lowercased() == "https",
              resolved.host != nil, resolved.user == nil,
              resolved.password == nil else { return nil }
        return resolved
    }

    static func decodeRepo(_ data: Data) throws -> [SamaeIconThemeEntry] {
        guard data.count <= maximumRepoBytes else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题源列表过大，已拒绝加载。",
                "The theme source list is too large; refused."))
        }
        do {
            let entries = try JSONDecoder().decode(
                [SamaeIconThemeEntry].self, from: data)
            return entries.filter {
                !$0.name.trimmingCharacters(in: .whitespaces).isEmpty
                    && !$0.url.trimmingCharacters(in: .whitespaces).isEmpty
            }
        } catch {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题源不是 Cowabunga 格式的 JSON 列表，未加载。",
                "The source is not a Cowabunga-format JSON list; nothing loaded."))
        }
    }

    // MARK: - Fetch / download

    static func fetchRepo(from rawURL: String) async throws
        -> (entries: [SamaeIconThemeEntry], base: URL) {
        let url = try validatedSourceURL(rawURL)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题源加载失败（服务器未返回成功状态）。",
                "Loading the theme source failed (no success status)."))
        }
        return (try decodeRepo(data), url.deletingLastPathComponent())
    }

    /// Download a theme archive to a temporary file, capped.
    /// Streams to disk through the shared BoundedDownloader
    /// (P0-6): the archive used to be read whole into an
    /// in-memory Data (up to the 64 MB cap) before being written
    /// out; now the bytes land in the temp file directly and the
    /// cap is enforced during the transfer. The failure copy is
    /// unchanged: an over-cap transfer is the size message,
    /// anything else is the generic download failure.
    static func downloadTheme(from url: URL) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else {
            throw SamaeBeautyError.invalidInput(LilaCopy.localized(
                "主题下载地址必须是 https。", "Theme download URL must be https."))
        }
        do {
            let downloaded = try await BoundedDownloader.shared.download(
                url, maximum: Int64(maximumThemeBytes),
                budget: BoundedDownloadBudget(requestTimeout: 60, resourceTimeout: 600),
                validateURL: { $0.scheme?.lowercased() == "https" })
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("samae-theme-\(UUID().uuidString).zip")
            do {
                try FileManager.default.moveItem(at: downloaded, to: destination)
            } catch {
                try? FileManager.default.removeItem(at: downloaded)
                throw error
            }
            return destination
        } catch let error as BoundedDownloadError {
            if case .tooLarge = error {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "主题包超过 64 MB 上限，已拒绝。",
                    "Theme archive exceeds the 64 MB limit; refused."))
            }
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题下载失败（服务器未返回成功状态）。",
                "Theme download failed (no success status)."))
        }
    }

    // MARK: - Archive reading (pure parts unit-tested)

    /// `com.tencent.xin.png`, `com.tencent.xin@3x.png` and
    /// `com.tencent.xin-large.png` all name the same app.
    static func bundleID(fromIconFileName filename: String) -> String? {
        guard filename.lowercased().hasSuffix(".png") else { return nil }
        var base = String(filename.dropLast(4))
            .trimmingCharacters(in: .whitespaces)
        for suffix in ["-large", "@3x", "@2x"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            break
        }
        base = base.trimmingCharacters(in: .whitespaces)
        return isValidBundleID(base) ? base : nil
    }

    static func isValidBundleID(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-")
            }
        }
    }

    /// Extract bundle-ID-named icons from a theme .zip. Every
    /// entry is traversal-checked before extraction (same guard
    /// as the dialer / passcode theme importers); icons are
    /// downsampled to 256 px so applying a large theme does not
    /// hold full-size bitmaps in memory.
    static func icons(fromZipAt zipURL: URL) throws -> [SamaeImportedIcon] {
        guard let archive = try? Archive(url: zipURL, accessMode: .read) else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题包打不开（不是有效的 zip）。",
                "The theme archive could not be opened (not a valid zip)."))
        }
        var entryCount = 0
        for entry in archive {
            entryCount += 1
            guard entryCount <= 4096 else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "主题包文件过多，已拒绝导入。",
                    "Theme archive holds too many files; import refused."))
            }
            let path = entry.path
            guard !path.hasPrefix("/"), !path.contains("\\"),
                  !path.split(separator: "/").contains("..") else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "主题包含非法路径条目（\(path)），已拒绝导入。",
                    "Theme archive contains an illegal path entry (\(path)); import refused."))
            }
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("samae-icons-\(UUID().uuidString)",
                                    isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.unzipItem(at: zipURL, to: directory)
        } catch {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题包解压失败，未导入。",
                "Theme archive extraction failed; nothing imported."))
        }
        return try icons(fromFolder: directory)
    }

    static func icons(fromFolder folder: URL) throws -> [SamaeImportedIcon] {
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题文件夹读不到。", "The theme folder could not be read."))
        }
        var seen = Set<String>()
        var result: [SamaeImportedIcon] = []
        for case let file as URL in walker {
            guard result.count < maximumIconsPerTheme,
                  let bundleID = bundleID(fromIconFileName: file.lastPathComponent),
                  seen.insert(bundleID.lowercased()).inserted,
                  let png = renderedIconPNG(at: file) else { continue }
            result.append(SamaeImportedIcon(
                bundleID: bundleID,
                title: IconThemeStore.friendlyName(for: bundleID),
                png: png))
        }
        guard !result.isEmpty else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "主题包里没有以 Bundle ID 命名的图标 PNG，未导入。",
                "No bundle-ID-named icon PNGs in the theme; nothing imported."))
        }
        return result.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    /// Downsampled 256×256 PNG, or nil when the file is not a
    /// decodable image. Thumbnail decoding keeps memory bounded
    /// on large theme packs.
    static func renderedIconPNG(at file: URL) -> Data? {
        autoreleasepool {
            // The 512 px decode goes through the single image
            // pipeline (P0-5); the 256 px square render stays
            // with DialerSkin, whose validity check the apply
            // path relies on.
            guard let png = LilaImageService.thumbnailData(fromFile: file, maxSide: 512)
            else { return nil }
            let rendered = DialerSkin.resize(
                png, to: CGSize(width: 256, height: 256))
            return DialerSkin.isValidPNGData(rendered) ? rendered : nil
        }
    }

    // MARK: - Saved themes (app sandbox, no channel needed)

    static var savedThemesDirectory: URL {
        let directory = (FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("SamaeBeauty/SavedIconThemes",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func savedThemes() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: savedThemesDirectory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "zip" }
            .sorted {
                $0.lastPathComponent.localizedCaseInsensitiveCompare(
                    $1.lastPathComponent) == .orderedAscending
            }
    }

    @discardableResult
    static func saveTheme(_ source: URL, name: String) throws -> URL {
        let safe = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = savedThemesDirectory
            .appendingPathComponent((safe.isEmpty ? "theme" : safe) + ".zip")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    // MARK: - Apply

    /// Which imported icons would actually be written, given
    /// the apps on the home screen. Pure, so the counts the UI
    /// promises are the counts the writer performs. An empty
    /// installed set means the scan failed; then nothing is
    /// filtered out here and the writer's own errors decide.
    static func plan(
        icons: [SamaeImportedIcon],
        installedBundleIDs: Set<String>,
        excludedBundleIDs: Set<String> = SamaeIconThemeRepo.currentExcludedBundleIDs
    ) -> (targets: [SamaeImportedIcon], skippedNotInstalled: Int,
          skippedExcluded: Int) {
        var targets: [SamaeImportedIcon] = []
        var notInstalled = 0
        var excluded = 0
        for icon in icons {
            if excludedBundleIDs.contains(icon.bundleID) {
                excluded += 1
            } else if !installedBundleIDs.isEmpty,
                      !installedBundleIDs.contains(icon.bundleID) {
                notInstalled += 1
            } else {
                targets.append(icon)
            }
        }
        return (targets, notInstalled, excluded)
    }

    /// Apply a downloaded theme through the Facet icon writer.
    /// Stops at the first write failure and reports how many
    /// landed; already-applied icons stay applied and are
    /// restorable from the custom-icon page / restore-all.
    static func applyTheme(
        icons: [SamaeImportedIcon],
        hideOriginal: Bool = true,
        log: (String) -> Void = { _ in }
    ) throws -> SamaeIconThemeApplyReport {
        Hotd0g.consumeSavedTokens()
        let installed = Set(
            ((try? IconThemeStore.shared.scanHomeScreenApps()) ?? [])
                .map(\.bundleID))
        let planned = plan(icons: icons, installedBundleIDs: installed)
        guard !planned.targets.isEmpty else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "这个主题的图标与本机桌面上的应用都不匹配，未写入。未安装跳过 \(planned.skippedNotInstalled) 个，时钟/日历跳过 \(planned.skippedExcluded) 个。",
                "None of this theme's icons match apps on this home screen; nothing written. Skipped \(planned.skippedNotInstalled) not installed, \(planned.skippedExcluded) clock/calendar."))
        }
        var applied = 0
        var failed: String?
        var failureReason: String?
        for icon in planned.targets {
            do {
                _ = try IconThemeStore.shared.apply(
                    bundleID: icon.bundleID, title: icon.title,
                    iconPNG: icon.png, hideOriginal: hideOriginal, log: log)
                applied += 1
            } catch {
                failed = icon.bundleID
                failureReason = error.localizedDescription
                log("[icon-repo] failed \(icon.bundleID): \(error.localizedDescription)")
                break
            }
        }
        return SamaeIconThemeApplyReport(
            appliedCount: applied,
            skippedNotInstalled: planned.skippedNotInstalled,
            skippedExcluded: planned.skippedExcluded,
            failedBundleID: failed,
            notAttemptedCount: planned.targets.count - applied - (failed == nil ? 0 : 1),
            failureReason: failureReason)
    }
}
