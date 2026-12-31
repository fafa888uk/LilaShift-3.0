// SPDX-License-Identifier: GPL-3.0-only
// IPA install pipeline: stage a package on the device over AFC
// and install it through InstallationProxy, on top of the
// session's existing RSD tunnel (task 20261210-1537).
//
// SCOPE (read before extending)
// ------------------------------
// In scope: unencrypted IPAs only — upload to the AFC
// `PublicStaging` area in chunks, then Install (fresh) or
// Upgrade (already present), decided by a lookup BEFORE the
// install and verified by a lookup AFTER it.
//
// Out of scope, deliberately:
//  * SINF injection and every form of FairPlay decryption.
//    A package whose executable reports a non-zero cryptid is
//    REJECTED by the inspector before anything is uploaded
//    (the tf_* shim's licence could not be verified — audit
//    20261210-1538, conclusion C: unusable).
//  * Any new connection management. The production transport
//    (`DVTFFIInstallTransport`) borrows the adapter + RSD
//    handshake of the live `DVTFFITransport` tunnel, exactly
//    like the location-simulation channel does; pairing,
//    lease and teardown discipline stay with the session.
//
// STAGE MODEL
// -----------
// validate -> lookupBefore -> upload -> installOrUpgrade ->
// lookupAfter -> cleanup. Every failure names its stage
// (`DVTInstallError.transport(stage:underlying:)`); errors and
// log lines carry stage tokens and bundle identifiers only —
// never package bytes, paths on the host, or server text.
// Progress is reported per stage as a 0...1 fraction; mapping
// stages onto one global bar is a UI concern, not done here.
import Foundation
import ZIPFoundation

/// One installed application, as reported by a device lookup.
/// Versions are optional because a lookup entry can omit them;
/// the post-install comparison only fails on a KNOWN mismatch.
struct DVTInstalledAppInfo: Equatable, Sendable {
    let bundleID: String
    let version: String?
    let build: String?
}

/// The install seam (unit tests drive the pipeline against a
/// fake, never the FFI — same pattern as `DVTTransport`).
/// Implementations throw `DVTError` for FFI failures and
/// `DVTInstallError.cancelled` when an upload observes
/// cancellation between chunks.
protocol DVTInstallTransport: Sendable {
    /// Looks up one bundle id on the device; nil = not installed.
    func lookupInstalledApp(bundleID: String) async throws -> DVTInstalledAppInfo?
    /// Creates the AFC staging directory if needed.
    func ensureStagingDirectory() async throws
    /// Uploads `fileURL` to `stagingPath` in chunks, reporting
    /// the uploaded fraction. `shouldContinue` is polled
    /// between chunks; false aborts the upload.
    func uploadPackage(
        from fileURL: URL, to stagingPath: String,
        shouldContinue: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws
    /// Installs (upgrade == false) or upgrades the staged
    /// package; `progress` receives the device-reported
    /// percent (0...100).
    func installPackage(
        at stagingPath: String, upgrade: Bool,
        progress: @escaping @Sendable (Int) -> Void
    ) async throws
    /// Removes a staged item; used for cleanup on every path.
    func removeStagedItem(at path: String) async throws
}

/// The pipeline's stages, in execution order. Raw values are
/// stable log tokens.
enum DVTInstallStage: String, Sendable, CaseIterable {
    case validate
    case lookupBefore
    case upload
    case installOrUpgrade
    case lookupAfter
    case cleanup
}

/// Pipeline failures. `underlying` is a `DVTError`, whose
/// contract already forbids secret material in its payload.
enum DVTInstallError: Error, Sendable {
    /// The package failed inspection (reason is a local token,
    /// never file content).
    case invalidPackage(String)
    /// The executable is FairPlay-encrypted; SINF/decryption is
    /// out of scope, so the package is refused before upload.
    case fairPlayEncrypted(bundleID: String)
    /// A second install was attempted while one is running.
    case alreadyInProgress
    /// Cancellation was requested at a stage boundary or
    /// observed by the transport between upload chunks.
    case cancelled
    /// The post-install lookup did not confirm the package
    /// (missing, or a known version/build mismatch).
    case lookupMismatch(detail: String)
    /// A renewal expected the recorded version to still be
    /// installed, but the lookup found nothing: renewing
    /// would resurrect an app the user uninstalled.
    case notInstalled(bundleID: String)
    /// A renewal expected the recorded version, but a
    /// different (or unverifiable) version is installed:
    /// renewing would overwrite it with the older cache.
    case installedMismatch(bundleID: String)
    /// A transport call failed at `stage`.
    case transport(stage: DVTInstallStage, underlying: DVTError)
    /// A non-FFI failure at `stage` (message is a local token).
    case generic(stage: DVTInstallStage, message: String)
}

/// What the pre-install lookup must find. Manual installs
/// accept any state (first install or upgrade). Renewals
/// require exactly the recorded version to still be
/// installed, checked immediately before upload so an
/// uninstall or external upgrade racing the signing work
/// is still caught.
enum DVTInstallExpectation: Equatable, Sendable {
    case any
    case renewal(version: String, build: String)
}

/// Per-stage progress: `fraction` is 0...1 WITHIN the stage.
struct DVTInstallProgress: Equatable, Sendable {
    let stage: DVTInstallStage
    let fraction: Double
}

// MARK: - Package inspection

/// What the pipeline needs to know about a package before it
/// is allowed anywhere near the device.
struct DVTIPAPackageInfo: Equatable, Sendable {
    let bundleID: String
    let version: String?
    let build: String?
    let isFairPlayEncrypted: Bool
}

/// Reads `Payload/<App>.app/Info.plist` and the main
/// executable out of the IPA (a ZIP) without extracting to
/// disk, and reuses `IPAAuditMachOParser` for the cryptid so
/// the encryption verdict comes from the audited parser, not
/// a second implementation.
enum DVTIPAPackageInspector {
    static func inspect(_ fileURL: URL) throws -> DVTIPAPackageInfo {
        let archive: Archive
        do {
            archive = try Archive(url: fileURL, accessMode: .read)
        } catch {
            throw DVTInstallError.invalidPackage("not-a-readable-zip")
        }
        let (info, appPrefix) = try readMetadata(in: archive)
        guard let bundleID = info["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty,
              let executable = info["CFBundleExecutable"] as? String,
              !executable.isEmpty, executable != ".", executable != "..",
              !executable.contains("/"), !executable.contains("\\"), !executable.utf8.contains(0) else {
            throw DVTInstallError.invalidPackage("info-plist-missing-keys")
        }
        let reports = try executableReports(archive, appPrefix + "/" + executable)
        return DVTIPAPackageInfo(
            bundleID: bundleID,
            version: info["CFBundleShortVersionString"] as? String,
            build: info["CFBundleVersion"] as? String,
            isFairPlayEncrypted: reports.contains { $0.isFairPlayEncrypted })
    }

    /// Read-only tracking needs the same unique app, canonical ZIP paths,
    /// checksum and bounded plist as signing, but never runs an executable.
    static func readMetadata(in archive: Archive) throws -> ([String: Any], String) {
        var mainInfo: Entry?
        var mainPrefix: String?
        var index = IPAEntryPath.Index()
        var applicationFolders = Set<String>()
        var count = 0, total: UInt64 = 0
        for entry in archive {
            try Task.checkCancellation()
            count += 1
            guard count <= 40_000 else { throw DVTInstallError.invalidPackage("too-many-entries") }
            guard entry.type != .symlink, entry.uncompressedSize <= SigningArchive.maxIPAEntryBytes else {
                throw DVTInstallError.invalidPackage("invalid-archive-entry")
            }
            total += UInt64(entry.uncompressedSize)
            guard total <= SigningArchive.maxIPATotalBytes else { throw DVTInstallError.invalidPackage("archive-too-large") }
            let logical: IPAEntryPath
            do {
                guard let item = try IPAEntryPath.parse(entry) else { continue }
                logical = item
            } catch { throw DVTInstallError.invalidPackage("invalid-entry-path") }
            guard index.insert(logical) else { throw DVTInstallError.invalidPackage("ambiguous-entry") }
            let parts = logical.name.split(separator: "/")
            if parts.count >= 2, parts[0] == "Payload", parts[1].hasSuffix(".app") {
                applicationFolders.insert(String(parts[1]))
                guard applicationFolders.count == 1 else { throw DVTInstallError.invalidPackage("ambiguous-app-info-plist") }
            }
            guard entry.type == .file, !logical.isDirectory else { continue }
            guard parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"),
                  parts[2] == "Info.plist" else { continue }
            guard mainInfo == nil else { throw DVTInstallError.invalidPackage("ambiguous-app-info-plist") }
            mainInfo = entry
            mainPrefix = parts.dropLast().joined(separator: "/")
        }
        guard let infoEntry = mainInfo, let appPrefix = mainPrefix else {
            throw DVTInstallError.invalidPackage("missing-app-info-plist")
        }
        let infoData = try entryData(archive, infoEntry.path)
        let plistObject: Any
        do {
            plistObject = try PropertyListSerialization.propertyList(
                from: infoData, options: [], format: nil)
        } catch {
            throw DVTInstallError.invalidPackage("info-plist-unreadable")
        }
        guard let info = plistObject as? [String: Any] else {
            throw DVTInstallError.invalidPackage("info-plist-unreadable")
        }
        return (info, appPrefix)
    }

    /// Hard cap for the one entry read into memory whole
    /// (the app Info.plist), aligned with the signing
    /// pipeline's Info.plist limit (SigningArchive: 2 MiB).
    /// This path used to accumulate the entry with no bound
    /// at all (audit stability #3): a package whose plist
    /// entry inflates to hundreds of megabytes would exhaust
    /// memory before any inspection verdict existed.
    static let maxInfoPlistBytes = 2 << 20

    private static func entryData(_ archive: Archive, _ path: String) throws -> Data {
        guard let entry = archive[path], entry.type == .file else {
            throw DVTInstallError.invalidPackage("missing-entry")
        }
        // The declared size is only a claim, so it is checked
        // first AND the actual bytes are counted as they land:
        // an entry that inflates past the cap aborts the
        // extraction mid-stream instead of after the fact.
        guard entry.uncompressedSize <= UInt64(maxInfoPlistBytes) else {
            throw DVTInstallError.invalidPackage("info-plist-too-large")
        }
        var data = Data()
        data.reserveCapacity(Int(entry.uncompressedSize))
        do {
            let crc = try archive.extract(entry) { chunk in
                try appendBounded(&data, chunk)
            }
            guard crc == entry.checksum, data.count == Int(entry.uncompressedSize) else {
                throw DVTInstallError.invalidPackage("entry-extract-failed")
            }
        } catch let error as DVTInstallError {
            throw error
        } catch {
            throw DVTInstallError.invalidPackage("entry-extract-failed")
        }
        return data
    }

    /// The accumulation guard behind `entryData`, kept pure so
    /// the cap is testable without an archive: appending a
    /// chunk that would cross the limit throws and leaves the
    /// buffer untouched.
    static func appendBounded(_ data: inout Data, _ chunk: Data,
                              limit: Int = maxInfoPlistBytes) throws {
        guard data.count + chunk.count <= limit else {
            throw DVTInstallError.invalidPackage("info-plist-too-large")
        }
        data.append(chunk)
    }

    /// Parse the main executable without holding it in memory:
    /// the executable of a large app can run to hundreds of
    /// megabytes, so stream the entry to a scratch file in
    /// chunks and hand the parser a memory-mapped view, the
    /// same pattern the archive verifier uses for executables.
    private static func executableReports(_ archive: Archive, _ path: String) throws -> [IPAAuditMachOReport] {
        var executableEntry: Entry?
        for candidate in archive where candidate.type == .file {
            try Task.checkCancellation()
            guard (try? IPAEntryPath.canonical(candidate.path, directory: false)) == path else { continue }
            guard executableEntry == nil else { throw DVTInstallError.invalidPackage("ambiguous-entry") }
            executableEntry = candidate
        }
        guard let entry = executableEntry else {
            throw DVTInstallError.invalidPackage("missing-entry")
        }
        guard entry.uncompressedSize <= SigningArchive.maxIPAEntryBytes else {
            throw DVTInstallError.invalidPackage("executable-too-large")
        }
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("IPAInspect-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        } catch {
            throw DVTInstallError.invalidPackage("entry-extract-failed")
        }
        defer { try? FileManager.default.removeItem(at: scratch) }
        let file = scratch.appendingPathComponent("executable")
        do {
            guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
                throw DVTInstallError.invalidPackage("entry-extract-failed")
            }
            let handle = try FileHandle(forWritingTo: file)
            do {
                var size: UInt64 = 0
                let crc = try archive.extract(entry, bufferSize: 65536) { chunk in
                    try Task.checkCancellation()
                    size += UInt64(chunk.count)
                    guard size <= entry.uncompressedSize else { throw DVTInstallError.invalidPackage("entry-extract-failed") }
                    try handle.write(contentsOf: chunk)
                }
                guard size == entry.uncompressedSize, crc == entry.checksum else {
                    throw DVTInstallError.invalidPackage("entry-extract-failed")
                }
                try handle.close()
            } catch {
                try? handle.close()
                throw error
            }
        } catch let error as DVTInstallError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DVTInstallError.invalidPackage("entry-extract-failed")
        }
        let data: Data
        do {
            data = try Data(contentsOf: file, options: .mappedIfSafe)
        } catch {
            throw DVTInstallError.invalidPackage("entry-extract-failed")
        }
        do {
            return try IPAAuditMachOParser.importReports(data)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DVTInstallError.invalidPackage("executable-not-macho")
        }
    }
}

// MARK: - Pipeline

/// One package at a time; a concurrent attempt fails fast
/// with `alreadyInProgress` instead of interleaving uploads.
/// Cancellation is cooperative: `cancel()` is observed at
/// stage boundaries and between upload chunks. A cancelled or
/// failed run still attempts staging cleanup.
final class DVTInstallPipeline: @unchecked Sendable {
    /// AFC staging area the install service reads packages
    /// from (the media partition's public staging directory).
    static let stagingDirectory = "PublicStaging"
    /// Upload chunk size: 1 MiB balances FFI call overhead
    /// against cancellation latency (one chunk worst case).
    static let uploadChunkSize = 1 << 20

    private let transport: DVTInstallTransport
    private let lock = NSLock()
    private var inProgress = false
    private var cancelRequested = false

    init(transport: DVTInstallTransport) {
        self.transport = transport
    }

    func cancel() {
        lock.withLock { cancelRequested = true }
    }

    private var isCancelRequested: Bool {
        lock.withLock { cancelRequested }
    }

    private func throwIfCancelled() throws {
        if isCancelRequested { throw DVTInstallError.cancelled }
    }

    /// Installs or upgrades the package at `packageURL` and
    /// returns the post-install lookup entry as confirmation.
    func install(
        packageAt packageURL: URL,
        expectation: DVTInstallExpectation = .any,
        progress: @escaping @Sendable (DVTInstallProgress) -> Void = { _ in }
    ) async throws -> DVTInstalledAppInfo {
        try lock.withLock {
            if inProgress { throw DVTInstallError.alreadyInProgress }
            inProgress = true
            cancelRequested = false
        }
        defer { lock.withLock { inProgress = false } }

        // Stage: validate (local only, nothing uploaded yet).
        progress(DVTInstallProgress(stage: .validate, fraction: 0))
        let package = try DVTIPAPackageInspector.inspect(packageURL)
        if package.isFairPlayEncrypted {
            throw DVTInstallError.fairPlayEncrypted(bundleID: package.bundleID)
        }
        progress(DVTInstallProgress(stage: .validate, fraction: 1))
        try throwIfCancelled()

        let stagingPath = Self.stagingDirectory + "/lilashift-" + package.bundleID + ".ipa"
        var didStage = false
        do {
            // Stage: lookupBefore decides Install vs Upgrade.
            progress(DVTInstallProgress(stage: .lookupBefore, fraction: 0))
            let before = try await stage(.lookupBefore) {
                try await transport.lookupInstalledApp(bundleID: package.bundleID)
            }
            if case .renewal(let version, let build) = expectation {
                guard let before, before.bundleID == package.bundleID else {
                    throw DVTInstallError.notInstalled(bundleID: package.bundleID)
                }
                guard before.version == version, before.build == build else {
                    throw DVTInstallError.installedMismatch(bundleID: package.bundleID)
                }
            }
            progress(DVTInstallProgress(stage: .lookupBefore, fraction: 1))
            try throwIfCancelled()

            // Stage: upload (staging dir, then chunked upload).
            progress(DVTInstallProgress(stage: .upload, fraction: 0))
            try await stage(.upload) {
                try await transport.ensureStagingDirectory()
            }
            didStage = true
            try await stage(.upload) {
                try await transport.uploadPackage(
                    from: packageURL, to: stagingPath,
                    shouldContinue: { [weak self] in
                        !(self?.isCancelRequested ?? true)
                    },
                    progress: { fraction in
                        progress(DVTInstallProgress(stage: .upload, fraction: fraction))
                    })
            }
            try throwIfCancelled()

            // Stage: install or upgrade, progress from device.
            progress(DVTInstallProgress(stage: .installOrUpgrade, fraction: 0))
            try await stage(.installOrUpgrade) {
                try await transport.installPackage(
                    at: stagingPath, upgrade: before != nil,
                    progress: { percent in
                        progress(DVTInstallProgress(
                            stage: .installOrUpgrade,
                            fraction: Double(percent) / 100.0))
                    })
            }
            try throwIfCancelled()

            // Stage: lookupAfter must confirm the package.
            progress(DVTInstallProgress(stage: .lookupAfter, fraction: 0))
            let after = try await stage(.lookupAfter) {
                try await transport.lookupInstalledApp(bundleID: package.bundleID)
            }
            guard let after else {
                throw DVTInstallError.lookupMismatch(detail: "not-found-after-install")
            }
            if let expected = package.version, let found = after.version,
               expected != found {
                throw DVTInstallError.lookupMismatch(detail: "version-mismatch")
            }
            if let expected = package.build, let found = after.build,
               expected != found {
                throw DVTInstallError.lookupMismatch(detail: "build-mismatch")
            }
            progress(DVTInstallProgress(stage: .lookupAfter, fraction: 1))

            // Stage: cleanup (best-effort on the success path).
            progress(DVTInstallProgress(stage: .cleanup, fraction: 0))
            try? await transport.removeStagedItem(at: stagingPath)
            progress(DVTInstallProgress(stage: .cleanup, fraction: 1))
            return after
        } catch {
            // Cleanup on every failure path once staging began;
            // the original error always wins.
            if didStage {
                progress(DVTInstallProgress(stage: .cleanup, fraction: 0))
                try? await transport.removeStagedItem(at: stagingPath)
            }
            throw error
        }
    }

    /// Maps a transport failure onto its stage. Pipeline
    /// errors (cancellation, lookup mismatch) pass through.
    private func stage<T>(
        _ stage: DVTInstallStage,
        _ body: () async throws -> T
    ) async throws -> T {
        do {
            return try await body()
        } catch let error as DVTInstallError {
            throw error
        } catch let error as DVTError {
            throw DVTInstallError.transport(stage: stage, underlying: error)
        } catch {
            throw DVTInstallError.generic(stage: stage, message: "unexpected-error")
        }
    }
}
