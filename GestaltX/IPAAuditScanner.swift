// SPDX-License-Identifier: GPL-3.0-only
// IPA Audit — secure IPA package scanner + audit engine (W3).
//
// Design ported from Kianuni/WQGuard v1.3.6
// (`Sources/WQGuardCore/Engine/IPAPackageScanner.swift`, MIT,
// Copyright (c) 2026 WQGuard Contributors) — see W3NOTICES.md:
// ZIP / ZIP64 central-directory validation, on-demand extraction
// of only the binaries and signatures into an isolated
// `tmp/IPAAudit-<UUID>/` sandbox destroyed by `defer`, Zip-Slip
// interception, symlink stripping, and 64 KB streaming chunks
// against decompression bombs.
//
// This file is a fresh implementation for LilaShift. It does NOT
// call `CustomizationArchive.extract` or any other existing
// LilaShift unpack path: those paths are built for trusted
// wallpaper/backup archives, and an untrusted IPA must never go
// through them. The ZIP reading itself uses the already-linked
// ZIPFoundation 0.9.21 (MIT) in read mode — the same library the
// audit report (§2.3.3) records LilaShift as already using.
//
// Entry handling follows the 2 GiB package limits shared with
// the signing import pipeline: entries up to 2 GiB are indexed and
// read by streaming chunks, never loaded whole. An entry that
// exceeds even that, or a component whose Info.plist cannot be
// read, is skipped and named in the report — one oversized
// resource file no longer aborts the whole audit. Unsafe paths
// and decompression-bomb declarations remain hard rejections.
// Only binaries are ever extracted, under a separate total
// extraction budget; skipped entries are never extracted.
//
// Read-only with respect to the device: the scanner never writes
// outside its own tmp sandbox, never executes the IPA, and never
// touches another app's container.
import Foundation
import ZIPFoundation

/// The secure IPA scanner: validates, extracts on demand, parses
/// every Mach-O image found, matches the threat catalog, and
/// assembles the audit report.
enum IPAAuditScanner {
    static let scannerVersion = "LilaShift " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development") + " · IPA 2"
    /// Per-entry indexing cap: the signing pipeline's 2 GiB
    /// single-entry limit. Entries up to this size are indexed
    /// and (for binaries) extracted by streaming; anything
    /// larger is skipped and named in the report.
    static let maxIndexedEntrySize: UInt64 = SigningArchive.maxIPAEntryBytes
    /// Total extracted cap for binaries, shared with
    /// `CustomizationFiles.maximumTotal`. A binary candidate
    /// that no longer fits the remaining budget is skipped and
    /// named, not extracted partially.
    static let maxTotalExtracted = CustomizationFiles.maximumTotal
    static let maxEntries = 40_000
    static let maxArchiveBytes = SigningArchive.maxIPAFileBytes
    static let maxPlistBytes = 2 << 20
    /// Entries whose uncompressed size exceeds the compressed size
    /// by more than this factor (and exceed 1 MB) are rejected as
    /// suspected decompression bombs.
    static let maxCompressionRatio: UInt64 = 100
    static let chunkSize = 64 * 1024

    /// Audits one IPA file. `deviceOSVersion` is the version the
    /// CVE radar is evaluated against (the view passes the real
    /// device version; tests pass fixed versions). `nil` means the
    /// device version could not be determined: every radar row
    /// then evaluates to `.unknown` instead of a guessed verdict.
    /// `progress` receives 0.0–1.0 and a short label; `isCancelled` is polled
    /// between entries so the view's cancel button stops the scan
    /// promptly. The tmp sandbox is destroyed before this returns,
    /// on success and on failure alike.
    /// File-provider URLs are accessed only while copying to a private, fixed
    /// name. Hash the exact bytes copied, not a later reread of a mutable URL.
    static func auditPicked(
        url: URL, deviceOSVersion: IPAAuditOSVersion?,
        progress: (Double, String) -> Void
    ) throws -> IPAAuditReport {
        guard url.isFileURL, ["ipa", "zip"].contains(url.pathExtension.lowercased()) else {
            throw IPAAuditError(LilaCopy.localized("请选择完整的 .ipa 或 .zip 文件。", "Choose a complete .ipa or .zip file."))
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("IPAInput-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let staged = dir.appendingPathComponent("input.ipa")
        let digest: String
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let expected = try validatedIPAFileSize(url)
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            guard fm.createFile(atPath: staged.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw IPAAuditError(L("The IPA could not be extracted."))
            }
            let output = try FileHandle(forWritingTo: staged)
            defer { try? output.close() }
            var copied = 0
            let label = LilaCopy.localized("正在读取文件并核对摘要…", "Reading and hashing the file…")
            digest = try BackupEngine.sha256Hex {
                try Task.checkCancellation()
                let chunk = try input.read(upToCount: 1 << 20) ?? Data()
                copied += chunk.count
                guard copied <= expected else { throw IPAAuditError(L("The IPA is invalid or exceeds the size limit.")) }
                if !chunk.isEmpty { try output.write(contentsOf: chunk) }
                progress(0.12 * Double(copied) / Double(expected), label)
                return chunk
            }
            guard copied == expected else { throw IPAAuditError(LilaCopy.localized("文件读取不完整，请先下载到本机。", "Incomplete read. Download the file to this device first.")) }
        }
        return try audit(ipaURL: staged, deviceOSVersion: deviceOSVersion,
                         progress: { progress(0.12 + 0.88 * $0, $1) }, isCancelled: { Task.isCancelled },
                         stagedInput: (url.lastPathComponent, digest))
    }

    static func audit(
        ipaURL: URL, deviceOSVersion: IPAAuditOSVersion?,
        progress: (Double, String) -> Void = { _, _ in },
        isCancelled: () -> Bool = { false }
    ) throws -> IPAAuditReport {
        try audit(ipaURL: ipaURL, deviceOSVersion: deviceOSVersion, progress: progress,
                  isCancelled: isCancelled, stagedInput: nil)
    }

    private static func audit(
        ipaURL: URL,
        deviceOSVersion: IPAAuditOSVersion?,
        progress: (Double, String) -> Void,
        isCancelled: () -> Bool,
        stagedInput: (name: String, digest: String)?
    ) throws -> IPAAuditReport {
        if isCancelled() { throw IPAAuditError(L("The scan was cancelled.")) }
        let fileSize = try validatedIPAFileSize(ipaURL)
        let fileSHA256 = try stagedInput?.digest ?? OTASHA256.fileDigest(ipaURL)
        let fileName = stagedInput?.name ?? ipaURL.lastPathComponent

        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAAudit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: sandbox) }

        progress(0.05, L("Opening the IPA…"))
        let archive: Archive
        do {
            archive = try Archive(url: ipaURL, accessMode: .read)
        } catch {
            throw IPAAuditError(L("The file is not a valid ZIP/IPA archive."))
        }

        let entries = try validatedEntries(of: archive, isCancelled: isCancelled)
        progress(0.15, L("Locating the app bundle…"))
        guard let appDirectory = entries.appDirectory else {
            throw IPAAuditError(L("No Payload/*.app bundle was found in the IPA."))
        }

        let metadataResult = try bundleMetadata(archive: archive, entries: entries, appDirectory: appDirectory,
                                                isCancelled: isCancelled)
        let metadata = metadataResult.metadata
        var skippedEntries = entries.skipped + metadataResult.skipped
        guard let mainInfo = metadata[appDirectory] else {
            throw IPAAuditError(LilaCopy.localized("没有找到主应用的 Info.plist。请重新导出完整的 IPA。", "Missing main app Info.plist. Export the complete IPA again."))
        }
        progress(0.25, L("Scanning binaries…"))

        var findings: [IPAAuditFinding] = []
        var binaryReports: [IPAAuditBinaryReport] = []
        var skippedFairPlayCount = 0
        let strippedSymlinkCount = entries.strippedSymlinkCount
        if !entries.escapingSymlinks.isEmpty {
            for target in entries.escapingSymlinks {
                findings.append(IPAAuditFinding(
                    ruleID: "ESCAPING_SYMLINK",
                    title: "Escaping symlink in the IPA",
                    detail: "A symlink entry points outside the package. It was stripped, never followed.",
                    severity: .highRisk,
                    location: "IPA entries",
                    evidence: String(target.prefix(128)),
                    relatedCVE: nil))
            }
        }

        let candidates = try binaryCandidates(entries: entries, appDirectory: appDirectory, metadata: metadata)
        var extractedTotal: UInt64 = 0
        for (index, candidate) in candidates.enumerated() {
            if isCancelled() { throw IPAAuditError(L("The scan was cancelled.")) }
            progress(0.25 + 0.65 * Double(index) / Double(max(candidates.count, 1)),
                     LilaCopy.localized("检查组件 \(index + 1) / \(candidates.count)", "Checking component \(index + 1) / \(candidates.count)"))
            // Extraction budget: candidates are ordered with the
            // main executable first; if it alone no longer fits,
            // there is nothing to verdict and the audit stops.
            // Any later component that overflows the remaining
            // budget is skipped and named instead.
            if candidate.entry.uncompressedSize > UInt64(maxTotalExtracted) - extractedTotal {
                guard index > 0 else {
                    throw IPAAuditError(L("The IPA would extract to more than the size limit."))
                }
                skippedEntries.append(IPAAuditSkippedEntry(
                    path: candidate.path,
                    reason: LilaCopy.localized("超过提取总量预算，未提取检查。", "Outside the extraction budget; not extracted or scanned.")))
                continue
            }
            try autoreleasepool {
                let extracted = try extractEntry(
                    archive: archive, entry: candidate.entry, into: sandbox,
                    alreadyExtracted: extractedTotal, isCancelled: isCancelled)
                defer { try? FileManager.default.removeItem(at: extracted.url) }
                extractedTotal += extracted.byteCount
                let binaryReport = try auditBinary(
                    at: extracted.url, relativePath: candidate.path,
                    findings: &findings, skippedFairPlayCount: &skippedFairPlayCount)
                binaryReports.append(binaryReport)
            }
        }

        if binaryReports.isEmpty {
            throw IPAAuditError(L("No Mach-O binary was found in the app bundle."))
        }

        let bundleID = mainInfo.bundleID
        let verdict = IPAAuditThreatCatalog.verdict(findings: findings, bundleID: bundleID)
        let cveExposure = IPAAuditCVERadar.entries.map { entry in
            IPAAuditCVEExposure(
                entryID: entry.id,
                verifiedCVSS: entry.verifiedCVSS,
                verification: entry.verification,
                exposure: deviceOSVersion.map { IPAAuditCVERadar.exposure(of: entry, for: $0) } ?? .unknown,
                fixedVersionNote: entry.fixedVersionNote)
        }
        progress(1.0, L("Done"))
        // Whole seconds: `jsonData()` encodes `auditedAt` with
        // `.iso8601`, which drops fractional seconds, so a report
        // built from `Date()` would not survive a JSON round trip
        // (`decoded.auditedAt != report.auditedAt`). The audit is
        // displayed at second precision everywhere, so nothing is
        // lost by storing it truncated.
        let auditedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        return IPAAuditReport(
            id: UUID().uuidString,
            auditedAt: auditedAt,
            scannerVersion: scannerVersion,
            fileName: fileName,
            fileSize: fileSize,
            fileSHA256: fileSHA256,
            bundleID: bundleID,
            appName: mainInfo.appName,
            appVersion: mainInfo.appVersion,
            verdict: verdict,
            findings: findings,
            binaries: binaryReports,
            cveExposure: cveExposure,
            skippedFairPlayCount: skippedFairPlayCount,
            strippedSymlinkCount: strippedSymlinkCount,
            skippedEntries: skippedEntries,
            coverageNote: coverageNote(
                skippedFairPlayCount: skippedFairPlayCount,
                skippedEntryCount: skippedEntries.count,
                bundleID: bundleID))
    }

    // MARK: - IPA validation

    private static func validatedIPAFileSize(_ url: URL) throws -> Int {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= maxArchiveBytes else {
            throw IPAAuditError(LilaCopy.localized("文件为空、不是普通文件或大于 2 GiB。请选择已完整下载的 IPA。",
                                                  "Choose a downloaded IPA file between 1 byte and 2 GiB."))
        }
        return size
    }

    /// The validated entry list: safe relative paths, no
    /// duplicates, per-entry and total size caps, compression-ratio
    /// bomb check. Symlink entries are stripped (never followed):
    /// escaping targets become findings, the rest are counted.
    private struct IndexedEntry {
        let path: String
        let entry: Entry
    }

    private struct ValidatedEntries {
        let appDirectory: String?
        let all: [IndexedEntry]
        let strippedSymlinkCount: Int
        let escapingSymlinks: [String]
        let skipped: [IPAAuditSkippedEntry]
    }

    private static func validatedEntries(of archive: Archive, isCancelled: () -> Bool) throws -> ValidatedEntries {
        var all: [IndexedEntry] = []
        var seen = IPAEntryPath.Index()
        var roots = Set<String>()
        var strippedSymlinks = 0
        var escapingSymlinks: [String] = []
        var skipped: [IPAAuditSkippedEntry] = []
        var expectedTotal: UInt64 = 0
        var count = 0
        for entry in archive {
            if isCancelled() { throw IPAAuditError(L("The scan was cancelled.")) }
            count += 1
            guard count <= maxEntries else {
                throw IPAAuditError(L("The IPA contains too many entries."))
            }
            // Unsafe paths (zip-slip and friends) stay a hard
            // rejection: they are an attack signal, not a size or
            // parse-tolerance case.
            guard let logical = try IPAEntryPath.parse(entry) else { continue }
            guard seen.insert(logical) else { throw IPAAuditError(L("The IPA contains duplicate entries.")) }
            let path = logical.name
            let parts = path.split(separator: "/")
            if parts.count >= 2, parts[0] == "Payload", parts[1].hasSuffix(".app"), !parts[1].hasPrefix(".") {
                roots.insert("Payload/\(parts[1])")
                guard roots.count == 1 else {
                    throw IPAAuditError(LilaCopy.localized("Payload 中存在多个主应用，请分别导出。", "Multiple main apps in Payload. Export them separately."))
                }
            }
            if logical.isDirectory { continue }
            guard entry.uncompressedSize <= maxIndexedEntrySize else {
                skipped.append(IPAAuditSkippedEntry(
                    path: path,
                    reason: LilaCopy.localized("单项超过 2 GiB 上限，未提取。", "Exceeds the 2 GiB per-entry limit; not extracted.")))
                continue
            }
            // A lying declaration (huge uncompressed size over a
            // tiny stored payload) also stays a hard rejection:
            // it is the decompression-bomb shape, and honest
            // large files compress far below this ratio.
            if entry.uncompressedSize > 1_048_576,
               entry.compressedSize == 0 || entry.uncompressedSize / max(1, entry.compressedSize) > maxCompressionRatio {
                throw IPAAuditError(L("An entry in the IPA exceeds the size limit."))
            }
            expectedTotal += entry.uncompressedSize
            guard expectedTotal <= SigningArchive.maxIPATotalBytes else {
                throw IPAAuditError(L("The IPA would extract to more than the size limit."))
            }
            if entry.type == .symlink {
                strippedSymlinks += 1
                if entry.uncompressedSize <= 1024, let target = try? readSymlinkTarget(archive: archive, entry: entry),
                   !target.isEmpty, !isEscapingSymlinkTarget(target) {
                    // Keep a count only. Never materialize or follow archive links.
                } else {
                    escapingSymlinks.append(String(path.prefix(128)))
                }
                continue
            }
            all.append(IndexedEntry(path: path, entry: entry))
        }
        guard count > 0 else {
            throw IPAAuditError(L("The IPA contains no entries."))
        }
        return ValidatedEntries(
            appDirectory: roots.first, all: all,
            strippedSymlinkCount: strippedSymlinks, escapingSymlinks: escapingSymlinks,
            skipped: skipped)
    }

    /// A relative path inside the package: no leading slash, no
    /// backslash, no NUL, no empty / "." / ".." components.
    static func safeRelativePath(_ path: String) throws -> String {
        do { return try IPAEntryPath.canonical(path, directory: false) }
        catch { throw IPAAuditError(L("The IPA contains an unsafe entry path.")) }
    }

    private static func readSymlinkTarget(archive: Archive, entry: Entry) throws -> String {
        var bytes = Data()
        let crc = try archive.extract(entry, bufferSize: 1_024) { chunk in
            bytes.append(chunk)
            guard bytes.count <= 1_024 else {
                throw IPAAuditError(L("The IPA contains an unsafe entry path."))
            }
        }
        guard bytes.count == Int(entry.uncompressedSize), crc == entry.checksum else {
            throw IPAAuditError(L("An entry in the IPA failed its checksum."))
        }
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    private static func isEscapingSymlinkTarget(_ target: String) -> Bool {
        target.hasPrefix("/") || target.contains("\\") || target.utf8.contains(0) ||
            target.contains(":") || target.split(separator: "/").contains("..")
    }

    // MARK: - Info.plist

    private struct MainInfo {
        let bundleID: String?
        let appName: String?
        let appVersion: String?
        let executableName: String?
    }

    /// Component metadata from Info.plist files. The main app's
    /// own plist is load-bearing (identity + declared
    /// executable), so its failures still stop the audit; a
    /// broken extension or framework plist only removes that
    /// component from the scan and is named in the report.
    private static func bundleMetadata(archive: Archive, entries: ValidatedEntries,
                                       appDirectory: String, isCancelled: () -> Bool)
        throws -> (metadata: [String: MainInfo], skipped: [IPAAuditSkippedEntry]) {
        var result = [String: MainInfo]()
        var skipped: [IPAAuditSkippedEntry] = []
        var readBytes = 0
        for file in entries.all where file.path.hasPrefix(appDirectory + "/") && file.path.hasSuffix("/Info.plist") {
            let parent = String(file.path.dropLast("/Info.plist".count))
            guard [".app", ".appex", ".framework"].contains(where: { parent.hasSuffix($0) }) else { continue }
            let isMain = parent == appDirectory
            let entry = file.entry
            guard result.count < 512 else {
                throw IPAAuditError(L("The IPA contains too many entries."))
            }
            guard entry.uncompressedSize <= UInt64(maxPlistBytes) else {
                if isMain { throw IPAAuditError(L("An entry in the IPA exceeds the size limit.")) }
                skipped.append(IPAAuditSkippedEntry(
                    path: file.path,
                    reason: LilaCopy.localized("Info.plist 超过检查上限，未读取。", "Info.plist exceeds the scan limit; not read.")))
                continue
            }
            do {
                var data = Data()
                let crc = try archive.extract(entry, bufferSize: chunkSize) { chunk in
                    if isCancelled() { throw IPAAuditError(L("The scan was cancelled.")) }
                    readBytes += chunk.count
                    guard readBytes <= 32 << 20, UInt64(data.count + chunk.count) <= entry.uncompressedSize else {
                        throw IPAAuditError(L("The IPA would extract to more than the size limit."))
                    }
                    data.append(chunk)
                }
                guard UInt64(data.count) == entry.uncompressedSize, crc == entry.checksum else {
                    throw IPAAuditError(L("An entry in the IPA failed its checksum."))
                }
                guard let raw = try? PropertyListSerialization.propertyList(from: data, format: nil),
                      let plist = raw as? [String: Any] else {
                    throw IPAAuditError(LilaCopy.localized("应用或扩展的 Info.plist 格式有误。", "Malformed app or extension Info.plist."))
                }
                let executable = plist["CFBundleExecutable"] as? String
                if let executable {
                    guard !executable.isEmpty, !executable.contains("/"), !executable.contains("\\"),
                          !executable.utf8.contains(0), executable != ".", executable != ".." else {
                        throw IPAAuditError(LilaCopy.localized("组件的可执行文件名异常。", "Invalid component executable name."))
                    }
                }
                result[parent] = MainInfo(bundleID: plist["CFBundleIdentifier"] as? String,
                    appName: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
                    appVersion: plist["CFBundleShortVersionString"] as? String, executableName: executable)
            } catch {
                if isCancelled() { throw IPAAuditError(L("The scan was cancelled.")) }
                if isMain { throw error }
                skipped.append(IPAAuditSkippedEntry(
                    path: file.path,
                    reason: LilaCopy.localized("Info.plist 无法解析，该组件未纳入检查。", "Info.plist could not be read; component not scanned.")))
            }
        }
        return (result, skipped)
    }

    private static func binaryCandidates(entries: ValidatedEntries, appDirectory: String,
                                         metadata: [String: MainInfo]) throws -> [IndexedEntry] {
        guard let mainName = metadata[appDirectory]?.executableName else {
            throw IPAAuditError(LilaCopy.localized("主应用没有声明可执行文件。", "No main executable is declared."))
        }
        let main = appDirectory + "/" + mainName
        var declared = Set(metadata.compactMap { folder, info in info.executableName.map { folder + "/" + $0 } })
        var candidates = [IndexedEntry]()
        for file in entries.all where file.path.hasPrefix(appDirectory + "/") {
            if declared.remove(file.path) != nil || file.path.hasSuffix(".dylib") {
                candidates.append(file)
                continue
            }
            // Some frameworks lack a plist. Use the standard basename only for
            // such embedded components; never substitute for a declared binary.
            guard let slash = file.path.lastIndex(of: "/") else { continue }
            let parent = String(file.path[..<slash])
            guard metadata[parent]?.executableName == nil,
                  let folder = parent.split(separator: "/").last,
                  folder.hasSuffix(".framework") || folder.hasSuffix(".appex") else { continue }
            let name = String(folder).dropSuffix(".framework").dropSuffix(".appex")
            if file.path == parent + "/" + name { candidates.append(file) }
        }
        guard declared.isEmpty, let mainIndex = candidates.firstIndex(where: { $0.path == main }) else {
            throw IPAAuditError(LilaCopy.localized("主程序或扩展缺失，文件名与 Info.plist 不符。请重新下载完整的 IPA。",
                                                  "A declared executable is missing. Download a complete IPA."))
        }
        guard candidates.count <= 1024 else { throw IPAAuditError(L("The IPA contains too many entries.")) }
        candidates.swapAt(0, mainIndex)
        return candidates
    }

    /// Private, randomly generated single-level files. Never interpret archive
    /// paths as filesystem paths, even for validated entries or symlinks.
    private static func extractEntry(
        archive: Archive, entry: Entry, into sandbox: URL, alreadyExtracted: UInt64,
        isCancelled: () -> Bool
    ) throws -> (url: URL, byteCount: UInt64) {
        let target = sandbox.appendingPathComponent(UUID().uuidString, isDirectory: false)
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw IPAAuditError(L("The IPA could not be extracted."))
        }
        let handle = try FileHandle(forWritingTo: target)
        var extracted: UInt64 = 0
        do {
            let crc = try archive.extract(entry, bufferSize: chunkSize) { chunk in
                if isCancelled() { throw IPAAuditError(L("The scan was cancelled.")) }
                extracted += UInt64(chunk.count)
                guard extracted <= entry.uncompressedSize, extracted <= maxIndexedEntrySize,
                      extracted + alreadyExtracted <= UInt64(maxTotalExtracted) else {
                    throw IPAAuditError(L("The IPA would extract to more than the size limit."))
                }
                try handle.write(contentsOf: chunk)
            }
            try handle.close()
            guard crc == entry.checksum, extracted == entry.uncompressedSize else {
                throw IPAAuditError(L("An entry in the IPA failed its checksum."))
            }
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        return (target, extracted)
    }

    // MARK: - Per-binary audit

    private static func auditBinary(
        at url: URL, relativePath: String,
        findings: inout [IPAAuditFinding], skippedFairPlayCount: inout Int
    ) throws -> IPAAuditBinaryReport {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let slices = try IPAAuditMachOParser.parse(data)

        var linkedDylibs: [String] = []
        var symbols: [String] = []
        var strings: [String] = []
        var architectures: [String] = []
        var hasDirectSyscall = false
        var directSyscallCount = 0
        var allFairPlayEncrypted = true
        var mergedEntitlements: [String: Any] = [:]
        var xmlKeys = Set<String>()
        var derKeys = Set<String>()
        var isAdHoc = false
        var hasCMSSignature = false
        var codeDirectoryIdent: String?
        var hasXMLEntitlements = false
        var hasDEREntitlements = false

        var visitedLibraries = Set<String>(), visitedSymbols = Set<String>(), visitedStrings = Set<String>()
        for slice in slices {
            try Task.checkCancellation()
            architectures.append(slice.architecture)
            if slice.isFairPlayEncrypted { continue }
            for item in slice.linkedDylibs where visitedLibraries.insert(item).inserted { linkedDylibs.append(item) }
            for item in slice.symbols where visitedSymbols.insert(item).inserted { symbols.append(item) }
            for item in slice.cstrings where visitedStrings.insert(item).inserted { strings.append(item) }
            for item in slice.objcSelectors where visitedStrings.insert(item).inserted { strings.append(item) }
            hasDirectSyscall = hasDirectSyscall || slice.hasDirectSyscall
            directSyscallCount += slice.directSyscallCount
            allFairPlayEncrypted = false
            guard let signatureData = slice.codeSignature else { continue }
            do {
                let slots = try IPAAuditCSBlobParser.parseDictionaries(signatureData)
                hasXMLEntitlements = hasXMLEntitlements || slots.hasXML
                hasDEREntitlements = hasDEREntitlements || slots.hasDER
                isAdHoc = isAdHoc || slots.isAdHoc
                hasCMSSignature = hasCMSSignature || slots.hasCMSSignature
                codeDirectoryIdent = codeDirectoryIdent ?? slots.codeDirectoryIdent
                // Merge this slice's XML+DER dictionaries (DER
                // wins within the slice) into the binary-wide
                // merge with the anti-shadowing rules, so a second
                // fat slice cannot hide a privilege.
                let sliceMerged = IPAAuditCSBlobParser.mergeEntitlementDictionaries(
                    slots.xml, slots.der)
                mergedEntitlements = IPAAuditCSBlobParser.mergeEntitlementDictionaries(
                    mergedEntitlements, sliceMerged)
                xmlKeys.formUnion(slots.xml.keys)
                derKeys.formUnion(slots.der.keys)
            } catch {
                // A malformed signature blob is evidence, not a
                // reason to stop the whole scan: record it and
                // keep auditing the binary's code.
                findings.append(IPAAuditFinding(
                    ruleID: "SIGNATURE_MALFORMED",
                    title: "Malformed code signature",
                    detail: "The LC_CODE_SIGNATURE blob could not be parsed: \(error.localizedDescription)",
                    severity: .caution,
                    location: relativePath,
                    evidence: "LC_CODE_SIGNATURE",
                    relatedCVE: nil))
            }
        }

        let renderedEntitlements = IPAAuditCSBlobParser.renderEntitlements(
            mergedEntitlements, xmlKeys: xmlKeys, derKeys: derKeys)
        let signature = IPAAuditCodeSignature(
            hasXMLEntitlements: hasXMLEntitlements,
            hasDEREntitlements: hasDEREntitlements,
            mergedEntitlements: renderedEntitlements,
            appGroups: (mergedEntitlements[IPAAuditCSBlobParser.appGroupsKey] as? [String]) ?? [],
            codeDirectoryIdent: codeDirectoryIdent,
            isAdHoc: isAdHoc,
            hasCMSSignature: hasCMSSignature)

        let wasSkipped = allFairPlayEncrypted && !slices.isEmpty
        if slices.contains(where: \.isFairPlayEncrypted), !wasSkipped {
            findings.append(IPAAuditFinding(
                ruleID: "PARTIAL_BINARY_COVERAGE", title: "Some architectures were skipped",
                detail: "Only unprotected architectures were inspected.", severity: .caution,
                location: relativePath, evidence: "", relatedCVE: nil))
        }
        if slices.contains(where: { $0.symbolsTruncated || $0.stringsTruncated }) {
            findings.append(IPAAuditFinding(
                ruleID: "LIMITED_BINARY_COVERAGE", title: "Analysis limit reached",
                detail: "Some symbols or strings exceeded the inspection budget.", severity: .caution,
                location: relativePath, evidence: "", relatedCVE: nil))
        }
        if wasSkipped {
            skippedFairPlayCount += 1
            findings.append(IPAAuditFinding(
                ruleID: "FAIRPLAY_ENCRYPTED_SKIPPED",
                title: "FairPlay-encrypted binary skipped",
                detail: "The __TEXT segment is FairPlay-encrypted (cryptid != 0), so static analysis of this binary was skipped. The verdict does not cover it.",
                severity: .caution,
                location: relativePath,
                evidence: "LC_ENCRYPTION_INFO cryptid != 0",
                relatedCVE: nil))
        } else {
            let matched = IPAAuditThreatCatalog.match(
                dylibs: linkedDylibs, symbols: symbols, strings: strings,
                entitlements: renderedEntitlements)
            for finding in matched {
                findings.append(IPAAuditFinding(
                    ruleID: finding.ruleID, title: finding.title, detail: finding.detail,
                    severity: finding.severity, location: "\(relativePath) · \(finding.location)",
                    evidence: finding.evidence, relatedCVE: finding.relatedCVE))
            }
        }

        return IPAAuditBinaryReport(
            relativePath: relativePath,
            architectures: architectures,
            isFat: slices.first?.isFat ?? false,
            isFairPlayEncrypted: allFairPlayEncrypted,
            wasSkipped: wasSkipped,
            hasDirectSyscall: hasDirectSyscall,
            directSyscallCount: directSyscallCount,
            linkedDylibs: Array(linkedDylibs.prefix(200)),
            signature: signature)
    }

    private static func coverageNote(
        skippedFairPlayCount: Int, skippedEntryCount: Int, bundleID: String?
    ) -> String {
        var parts: [String] = []
        if skippedFairPlayCount > 0 {
            parts.append(L("FairPlay-encrypted binaries were skipped, so the verdict does not cover them."))
        }
        if skippedEntryCount > 0 {
            parts.append(LilaCopy.localized(
                "另有 \(skippedEntryCount) 个条目因超限或无法解析被跳过（见报告的跳过清单），结论不覆盖它们。",
                "\(skippedEntryCount) entries were skipped as oversized or unreadable (see the skipped list); the verdict does not cover them."))
        }
        if let bundleID, IPAAuditThreatCatalog.trustedBundleIDs.contains(bundleID) {
            parts.append(L("This is a LilaShift build. Rule needles are stored as plain strings in this app, so scanning LilaShift's own IPA can match string rules from the catalog itself; dylib and symbol rules cannot match that way."))
        }
        parts.append(L("Static analysis only reports what was found in this binary. It cannot prove an app is safe."))
        return parts.joined(separator: " ")
    }
}

private extension String {
    /// Drops `suffix` when present, e.g. "Foo.framework" → "Foo".
    func dropSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
