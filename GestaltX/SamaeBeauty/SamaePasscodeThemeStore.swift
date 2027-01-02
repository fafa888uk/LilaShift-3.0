// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaePasscodeThemeStore.swift
//  Lock-screen passcode keypad theme, written for real.
//
//  Layout facts follow Samae by Mikasa-san (GPL-3.0,
//  https://github.com/Mikasa-san/Samae): the passcode digits are
//  cached PNGs under
//  /private/var/mobile/Library/Caches/TelephonyUI-{8,9,10},
//  named <locale>-<digit>-<subtext>--white|black[-bold].png.
//  Only the artwork of files iOS already created is replaced —
//  no passcode, authentication or key sizing is touched, and no
//  cache file is ever created here. Before the first write the
//  original bytes are backed up in place (survives reinstall,
//  same pattern as the Facet icon theme) and restore writes
//  those exact bytes back. This is LilaShift's own
//  implementation over the Facet hotd0g / blobswap channel;
//  the previous W10 page only previewed and exported .passthm
//  packs and never wrote the lock screen. No Samae source is
//  copied; see THIRD_PARTY_NOTICES.md.
//
import Foundation
import ImageIO

struct SamaePasscodeSnapshot: Equatable, Sendable {
    /// Cache directories that exist on this device.
    var directories: [String] = []
    /// Existing digit files that a theme would replace.
    var targetCount: Int = 0
    /// Complete 0–9 sets among the targets.
    var completeSetCount: Int = 0
    var hasBackup: Bool = false
    /// Concrete reasons applying is not possible right now.
    var issues: [String] = []

    var canApply: Bool {
        targetCount > 0 && completeSetCount > 0 && issues.isEmpty
    }
}

struct SamaePasscodeReport: Equatable, Sendable {
    var writtenCount: Int
    var skippedPaths: [String] = []
}

final class SamaePasscodeThemeStore: @unchecked Sendable {
    static let shared = SamaePasscodeThemeStore(io: Hotd0gSamaeFileIO())

    /// TelephonyUI cache versions Samae themes. All three are
    /// probed; only directories iOS already created are used.
    static let cacheDirectoryNames = ["TelephonyUI-8", "TelephonyUI-9", "TelephonyUI-10"]

    private let io: SamaeFileIO
    private let cachesRoot: String
    private let backupDirectory: String
    private let lock = NSLock()

    private static let maximumFileBytes = 2 * 1_048_576
    private static let maximumTargets = 240

    /// - Parameters:
    ///   - cachesRoot: parent of the TelephonyUI-* directories.
    ///   - backupDirectory: in-place originals store. On device
    ///     this sits beside the Facet icon-theme data so it
    ///     survives reinstalling the app.
    init(io: SamaeFileIO,
         cachesRoot: String = "/private/var/mobile/Library/Caches",
         backupDirectory: String = "/private/var/mobile/Library/SpringBoard/.samae-passcode") {
        self.io = io
        self.cachesRoot = cachesRoot
        self.backupDirectory = backupDirectory
    }

    private var backupPath: String { backupDirectory + "/Originals.plist" }

    var hasBackup: Bool { io.exists(backupPath) }

    // MARK: - Filename shape (pure, unit-tested)

    struct KeyName: Equatable, Sendable {
        var digit: String
        /// locale + appearance + bold: one complete set shares it.
        var group: String
    }

    /// `<locale>-<digit>-<subtext>--white|black[-bold].png`.
    /// The locale may itself contain `-`/`_` (zh-Hans); the
    /// subtext may contain spaces ("A B C"). Anything else —
    /// mask variants, other suffixes, non-PNG — is not a
    /// passcode digit file and is never touched.
    static func keyName(for filename: String) -> KeyName? {
        guard filename.hasSuffix(".png"), !filename.contains("/"),
              filename.count <= 255 else { return nil }
        let stem = String(filename.dropLast(4))
        var appearance: String?
        var rest = stem
        for suffix in ["--white-bold", "--black-bold", "--white", "--black"] {
            if stem.hasSuffix(suffix) {
                appearance = String(suffix.dropFirst(2))
                rest = String(stem.dropLast(suffix.count))
                break
            }
        }
        guard let appearance else { return nil }
        // rest = <locale>-<digit>-<subtext>; subtext may be empty
        // (the 1 key) giving a trailing "-".
        let parts = rest.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        // The digit is the first single-character numeric field
        // after at least one locale field, and everything after
        // it is subtext.
        for index in 1..<parts.count {
            let field = parts[index]
            guard field.count == 1, let digit = field.first,
                  digit.isNumber else { continue }
            let locale = parts[..<index].joined(separator: "-")
            guard !locale.isEmpty,
                  locale.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "_" })
            else { return nil }
            return KeyName(digit: String(digit),
                           group: locale + ":" + appearance)
        }
        return nil
    }

    static func isValidPNG(_ data: Data) -> Bool {
        DialerSkin.isValidPNGData(data)
    }

    // MARK: - Dual-layer import (line H, S-04 / S-05)

    /// Passcode digit files sorted into both appearance layers
    /// in one pass: `--black` files are the light-appearance
    /// layer, `--white` files the dark-appearance layer (the
    /// naming follows the cached artwork, where the light
    /// keypad draws black glyphs). Bold variants rank below the
    /// plain file for the same digit and layer. Pure.
    struct DualLayerDigits: Equatable, Sendable {
        var light: [String: Data]
        var dark: [String: Data]
    }

    static func classifyDualLayer(
        files: [(name: String, data: Data)]
    ) -> DualLayerDigits {
        var light: [String: (bold: Bool, data: Data)] = [:]
        var dark: [String: (bold: Bool, data: Data)] = [:]
        for file in files {
            guard let key = keyName(for: file.name),
                  isValidPNG(file.data) else { continue }
            let isDark = key.group.hasSuffix(":white")
                || key.group.hasSuffix(":white-bold")
            let bold = key.group.hasSuffix("-bold")
            let slot = isDark ? dark[key.digit] : light[key.digit]
            if slot == nil || (slot!.bold && !bold) {
                if isDark { dark[key.digit] = (bold, file.data) }
                else { light[key.digit] = (bold, file.data) }
            }
        }
        return DualLayerDigits(
            light: light.mapValues(\.data), dark: dark.mapValues(\.data))
    }

    /// Dual-layer import from a plain folder (third import
    /// shape beside zip and .passthm packs): every PNG in the
    /// folder is classified by its file name.
    static func dualLayerDigits(fromFolder folder: URL) throws -> DualLayerDigits {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles)) ?? []
        var files: [(name: String, data: Data)] = []
        for item in items where item.pathExtension.lowercased() == "png" {
            guard let data = try? Data(contentsOf: item),
                  data.count <= maximumFileBytes else { continue }
            files.append((name: item.lastPathComponent, data: data))
        }
        let layers = classifyDualLayer(files: files)
        guard !layers.light.isEmpty || !layers.dark.isEmpty else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "这个文件夹里没有可识别的密码按键图，未导入。",
                "No recognisable passcode key images in that folder; nothing imported."))
        }
        return layers
    }

    /// Pixel size of a PNG, from its header only.
    static func pngPixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 2048, height <= 2048
        else { return nil }
        return (width, height)
    }

    // MARK: - Inspect

    private struct Target {
        var path: String
        var digit: String
        var group: String
        var bytes: Data
    }

    private func discover() throws -> (targets: [Target], snapshot: SamaePasscodeSnapshot) {
        try io.prepareAccess()
        var snapshot = SamaePasscodeSnapshot(hasBackup: hasBackup)
        var targets: [Target] = []
        for name in Self.cacheDirectoryNames {
            let directory = cachesRoot + "/" + name
            guard io.exists(directory) else { continue }
            guard io.isDirectory(directory) else {
                snapshot.issues.append(LilaCopy.localized(
                    "\(name) 不是目录，未触碰。", "\(name) is not a directory; left untouched."))
                continue
            }
            snapshot.directories.append(directory)
            for filename in io.list(directory) {
                guard let key = Self.keyName(for: filename) else { continue }
                let path = directory + "/" + filename
                do {
                    guard let bytes = try io.read(path) else { continue }
                    guard bytes.count <= Self.maximumFileBytes,
                          Self.isValidPNG(bytes) else {
                        snapshot.issues.append(LilaCopy.localized(
                            "\(filename) 不是有效的按键 PNG，已拒绝整套应用，避免只换一半。",
                            "\(filename) is not a valid key PNG; refusing to apply a partial set."))
                        continue
                    }
                    targets.append(Target(path: path, digit: key.digit,
                                          group: name + "/" + key.group,
                                          bytes: bytes))
                } catch {
                    snapshot.issues.append(LilaCopy.localized(
                        "读不到 \(filename)：\(error.localizedDescription)",
                        "Could not read \(filename): \(error.localizedDescription)"))
                }
            }
        }
        if targets.count > Self.maximumTargets {
            snapshot.issues.append(LilaCopy.localized(
                "按键缓存文件过多（\(targets.count)），超出安全上限，未应用。",
                "Too many keypad cache files (\(targets.count)); over the safety limit, nothing applied."))
        }
        let groups = Dictionary(grouping: targets, by: \.group)
        for (group, values) in groups.sorted(by: { $0.key < $1.key }) {
            if Set(values.map(\.digit)) == Set((0...9).map(String.init)) {
                snapshot.completeSetCount += 1
            } else {
                snapshot.issues.append(LilaCopy.localized(
                    "\(group) 缺少完整的 0–9 按键，未应用。先锁屏输一次密码让系统生成完整缓存，再回来。",
                    "\(group) does not hold a complete 0–9 key set; nothing applied. Lock the phone and enter the passcode once so iOS builds the full cache, then retry."))
            }
        }
        if targets.isEmpty && snapshot.issues.isEmpty {
            snapshot.issues.append(LilaCopy.localized(
                "没找到锁屏密码键盘缓存。先锁屏输一次密码，再回来检测。",
                "No passcode keypad cache found. Lock the phone and enter the passcode once, then check again."))
        }
        snapshot.targetCount = targets.count
        return (targets.sorted { $0.path < $1.path }, snapshot)
    }

    func inspect() throws -> SamaePasscodeSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return try discover().snapshot
    }

    // MARK: - Backup of originals

    private struct Original: Codable {
        var path: String
        var bytes: Data
        var sha256: String
    }

    private struct Backup: Codable {
        var version: Int
        var records: [Original]
    }

    private static func hash(_ data: Data) -> String {
        BackupEngine.sha256Hex(of: data)
    }

    private func loadBackup() throws -> Backup? {
        guard let data = try io.read(backupPath) else { return nil }
        let backup: Backup
        do {
            backup = try PropertyListDecoder().decode(Backup.self, from: data)
        } catch {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "密码键盘原图备份已损坏，未继续写入，避免无法还原。",
                "The passcode originals backup is unreadable; refusing to write without a way back."))
        }
        guard backup.version == 1, !backup.records.isEmpty,
              backup.records.count <= Self.maximumTargets,
              Set(backup.records.map(\.path)).count == backup.records.count,
              backup.records.allSatisfy({
                  Self.hash($0.bytes) == $0.sha256 && Self.isValidPNG($0.bytes)
                      && Self.keyName(for: ($0.path as NSString).lastPathComponent) != nil
              })
        else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "密码键盘原图备份校验未通过，未继续写入。",
                "The passcode originals backup failed validation; nothing written."))
        }
        return backup
    }

    /// Persist originals before the first system write. An
    /// existing record is the true pre-theme original and is
    /// never overwritten by a later apply.
    private func preserveOriginals(_ targets: [Target]) throws {
        var records = try loadBackup()?.records ?? []
        var known = Set(records.map(\.path))
        for target in targets where !known.contains(target.path) {
            records.append(Original(path: target.path, bytes: target.bytes,
                                    sha256: Self.hash(target.bytes)))
            known.insert(target.path)
        }
        records.sort { $0.path < $1.path }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Backup(version: 1, records: records))
        try io.makeDirectory(backupDirectory)
        try io.writeCreating(backupPath, data)
        try io.verify(backupPath, equals: data)
        _ = try loadBackup()
    }

    // MARK: - Apply / restore

    /// Replace every existing digit file with the matching
    /// themed image, rendered at that file's native pixel size.
    /// `digits` must carry all of 0–9 as valid PNGs. Any failure
    /// rolls the already-written files back to their pre-apply
    /// bytes and throws; success means every file read back
    /// byte-identical to what was written.
    @discardableResult
    func apply(digits: [String: Data]) throws -> SamaePasscodeReport {
        let needed = Set((0...9).map(String.init))
        guard Set(digits.keys) == needed,
              digits.values.allSatisfy({ Self.isValidPNG($0) }) else {
            throw SamaeBeautyError.incompleteKeySet(LilaCopy.localized(
                "需要完整的 0–9 十张有效 PNG 才能应用，未写入任何文件。",
                "A complete set of ten valid PNGs (0–9) is required; nothing was written."))
        }
        return try applyImpl { digits[$0.digit] }
    }

    /// Dual-layer apply (line H, S-04): each cache target gets
    /// the artwork from its own appearance layer — `--white`
    /// groups from the dark layer, `--black` groups from the
    /// light layer — falling back to the other layer when one
    /// side is missing a digit. At least one layer must be a
    /// complete 0–9 set; a present-but-incomplete layer is
    /// refused rather than silently half-applied.
    @discardableResult
    func applyDualLayer(_ layers: DualLayerDigits) throws -> SamaePasscodeReport {
        let needed = Set((0...9).map(String.init))
        for layer in [layers.light, layers.dark] where !layer.isEmpty {
            guard Set(layer.keys) == needed,
                  layer.values.allSatisfy({ Self.isValidPNG($0) }) else {
                throw SamaeBeautyError.incompleteKeySet(LilaCopy.localized(
                    "明暗双层里有一层不是完整的 0–9，未写入任何文件。",
                    "One of the light/dark layers is not a complete 0–9 set; nothing was written."))
            }
        }
        guard !layers.light.isEmpty || !layers.dark.isEmpty else {
            throw SamaeBeautyError.incompleteKeySet(LilaCopy.localized(
                "明暗双层都是空的，未写入任何文件。",
                "Both layers are empty; nothing was written."))
        }
        return try applyImpl { target in
            let isDarkGroup = target.group.hasSuffix(":white")
                || target.group.hasSuffix(":white-bold")
            let primary = isDarkGroup ? layers.dark : layers.light
            let fallback = isDarkGroup ? layers.light : layers.dark
            return primary[target.digit] ?? fallback[target.digit]
        }
    }

    private func applyImpl(
        resolve: (Target) -> Data?
    ) throws -> SamaePasscodeReport {
        lock.lock()
        defer { lock.unlock() }
        let (targets, snapshot) = try discover()
        guard snapshot.canApply else {
            throw SamaeBeautyError.message(
                snapshot.issues.joined(separator: "\n"))
        }
        // Render everything before touching the system cache.
        var plan: [(target: Target, after: Data)] = []
        for target in targets {
            guard let themed = resolve(target) else { continue }
            var after = themed
            if let size = Self.pngPixelSize(target.bytes) {
                let rendered = DialerSkin.resize(
                    themed, to: CGSize(width: size.width, height: size.height))
                if Self.isValidPNG(rendered) { after = rendered }
            }
            guard after.count <= Self.maximumFileBytes else {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "主题图过大，未写入任何文件。",
                    "A themed image is too large; nothing was written."))
            }
            plan.append((target, after))
        }
        try preserveOriginals(targets)
        var attempted: [(target: Target, after: Data)] = []
        do {
            for item in plan {
                // The cache may have been rebuilt since discovery.
                guard try io.read(item.target.path) == item.target.bytes else {
                    throw SamaeBeautyError.message(LilaCopy.localized(
                        "按键缓存已变化，请重新检测后再应用。未继续写入。",
                        "The keypad cache changed; check again before applying. Stopped writing."))
                }
                if item.after != item.target.bytes {
                    attempted.append(item)
                    try io.write(item.target.path, item.after)
                }
                try io.verify(item.target.path, equals: item.after)
            }
        } catch {
            var rollbackFailures: [String] = []
            for item in attempted.reversed() {
                do {
                    if try io.read(item.target.path) != item.target.bytes {
                        try io.write(item.target.path, item.target.bytes)
                    }
                    try io.verify(item.target.path, equals: item.target.bytes)
                } catch {
                    rollbackFailures.append(
                        (item.target.path as NSString).lastPathComponent)
                }
            }
            if rollbackFailures.isEmpty {
                throw error
            }
            throw SamaeBeautyError.message(LilaCopy.localized(
                "应用失败且部分回滚未完成（\(rollbackFailures.joined(separator: "、"))）。请用「恢复原图」还原。原因：\(error.localizedDescription)",
                "Apply failed and rollback was incomplete (\(rollbackFailures.joined(separator: ", "))). Use Restore Originals. Cause: \(error.localizedDescription)"))
        }
        return SamaePasscodeReport(writtenCount: plan.count)
    }

    /// Write the backed-up originals back. Files iOS has since
    /// evicted are skipped, never recreated.
    @discardableResult
    func restore() throws -> SamaePasscodeReport {
        lock.lock()
        defer { lock.unlock() }
        try io.prepareAccess()
        guard let backup = try loadBackup() else {
            throw SamaeBeautyError.noBackup(LilaCopy.localized(
                "还没有密码键盘原图备份（从未在本机应用过主题），无可恢复。",
                "No passcode originals backup yet (no theme was ever applied here); nothing to restore."))
        }
        var plan: [(path: String, before: Data, after: Data)] = []
        var skipped: [String] = []
        for record in backup.records {
            guard io.exists(record.path),
                  let before = try io.read(record.path) else {
                skipped.append(record.path)
                continue
            }
            plan.append((record.path, before, record.bytes))
        }
        guard !plan.isEmpty else {
            throw SamaeBeautyError.message(LilaCopy.localized(
                "备份对应的按键文件当前都不存在（缓存已被系统清理），锁屏会自行生成原图，无需恢复。",
                "None of the backed-up key files exist right now (iOS cleared the cache); the lock screen regenerates stock artwork on its own."))
        }
        var attempted: [(path: String, before: Data, after: Data)] = []
        do {
            for item in plan {
                if item.before != item.after {
                    attempted.append(item)
                    try io.write(item.path, item.after)
                }
                try io.verify(item.path, equals: item.after)
            }
        } catch {
            // The compensating rollback verifies each file it
            // writes back; a rollback that cannot be verified
            // is reported as its own failure instead of letting
            // the original error imply the state was restored.
            var rollbackConfirmed = true
            for item in attempted.reversed() {
                do {
                    try io.write(item.path, item.before)
                    try io.verify(item.path, equals: item.before)
                } catch {
                    rollbackConfirmed = false
                }
            }
            if !rollbackConfirmed {
                throw SamaeBeautyError.message(LilaCopy.localized(
                    "写入失败且回滚未能确认：\(error.localizedDescription)；部分文件可能处于中间状态，请重新打开本页检查或执行恢复。",
                    "The write failed and its rollback could not be confirmed: \(error.localizedDescription). Some files may be in an intermediate state — reopen this page to check, or run a restore."))
            }
            throw error
        }
        return SamaePasscodeReport(writtenCount: plan.count,
                                   skippedPaths: skipped)
    }
}
