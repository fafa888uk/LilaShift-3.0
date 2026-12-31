// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One in-process owner serializes foreground and background writes. Never
/// replace an unreadable library with defaults, or let an older queued write
/// overwrite newer data after a slow read/encode.
actor SideloadTrackingStore {
    private let location: URL?
    private var loaded = false
    private var lastRevision: UInt64 = 0

    init(location: URL? = nil) { self.location = location }

    func load() throws -> SideloadUpdateLibrary {
        let library = try SideloadUpdateStorage.load(from: location ?? SideloadUpdateStorage.fileURL)
        loaded = true
        return library
    }

    func save(_ library: SideloadUpdateLibrary, revision: UInt64) throws {
        guard loaded else { throw SideloadIssue.storage }
        guard revision > lastRevision else { return }
        lastRevision = revision
        try SideloadUpdateStorage.save(library, to: location ?? SideloadUpdateStorage.fileURL)
    }

    func credential() -> String? { SideloadTokenStore.load() }

    func saveCredential(_ value: String) -> Bool { SideloadTokenStore.save(value) }
}

/// Catalog membership does not mean installed. Re-importing a name list
/// must never blank out a locally recorded version, repository or channel.
extension SideloadUpdateLibrary {
    func currentIndex(for snapshot: TrackedSideloadApp) -> Int? {
        apps.firstIndex {
            $0.id == snapshot.id && $0.repo == snapshot.repo && $0.channel == snapshot.channel
                && $0.monitorUpdates == snapshot.monitorUpdates
        }
    }

    mutating func merge(_ additions: [TrackedSideloadApp]) throws {
        var indices = Dictionary(uniqueKeysWithValues: apps.enumerated().map { ($0.element.id, $0.offset) })
        let newIDs = Set(additions.map(\.id)).subtracting(indices.keys)
        guard newIDs.isEmpty || apps.count + newIDs.count <= SideloadImporter.appLimit else {
            throw SideloadImportError.malformed
        }
        for value in additions {
            guard let index = indices[value.id] else {
                indices[value.id] = apps.count
                apps.append(value)
                continue
            }
            var row = apps[index]
            if !value.name.isEmpty && value.name != value.bundleId { row.name = value.name }
            if !value.repo.isEmpty && (row.repo != value.repo || row.channel != value.channel) {
                row.repo = value.repo
                row.channel = value.channel
                row.monitorUpdates = value.monitorUpdates
                row.latestRelease = nil
                row.lastChecked = nil
                row.lastNotifiedTag = nil
                row.notifiedReleases = []
                row.downloadedReleaseTag = nil
                pendingInstalls.removeAll { $0.appID == row.id }
            }
            if !value.installedVersion.isEmpty {
                row.installedVersion = value.installedVersion
                row.installedBuild = value.installedBuild
                row.installationConfirmed = value.installationConfirmed
            }
            apps[index] = row
        }
    }

    /// Only a completed share creates a pending record. There is no
    /// automatic "installed" claim, even after an installer accepts the file.
    mutating func recordHandoff(app: TrackedSideloadApp, tag: String,
                                asset: SideloadReleaseAsset, package: SideloadVerifiedPackage,
                                date: Date = Date()) throws {
        guard let index = currentIndex(for: app), var release = apps[index].latestRelease,
              release.tag == tag, release.ipaAssets.contains(asset),
              SideloadUpdateEvaluator.hasUpdate(apps[index]),
              SideloadTrackingDownload.matches(package, app: apps[index], release: release)
        else { throw SideloadIssue.mismatch }
        release.verifiedPackage = package
        release.build = package.build
        apps[index].latestRelease = release
        apps[index].downloadedReleaseTag = tag
        pendingInstalls.removeAll { $0.appID == app.id }
        pendingInstalls.append(PendingSideloadInstall(
            appID: app.id, offeredVersion: package.version, offeredBuild: package.build,
            handedOverAt: date, verifiedBundleID: package.bundleId, releaseTag: tag))
    }

    mutating func confirm(_ pending: PendingSideloadInstall) throws {
        guard pendingInstalls.contains(pending),
              let index = apps.firstIndex(where: { $0.id == pending.appID }),
              let release = apps[index].latestRelease, release.tag == pending.releaseTag,
              let verified = release.verifiedPackage, pending.verifiedBundleID == verified.bundleId,
              pending.offeredVersion == verified.version, pending.offeredBuild == verified.build,
              SideloadTrackingDownload.matches(verified, app: apps[index], release: release),
              SideloadUpdateEvaluator.hasUpdate(apps[index])
        else { throw SideloadIssue.mismatch }
        apps[index].installedVersion = verified.version
        apps[index].installedBuild = verified.build
        apps[index].confirmedBundleID = verified.bundleId
        apps[index].installationConfirmed = true
        apps[index].downloadedReleaseTag = nil
        pendingInstalls.removeAll { $0.appID == pending.appID }
    }
}

enum SideloadTrackingDownload {
    static func matches(_ package: SideloadVerifiedPackage, app: TrackedSideloadApp,
                        release: SideloadRelease) -> Bool {
        guard SideloadImporter.validID(package.bundleId),
              let offered = release.marketingVersion, let version = SideloadVersion.parse(package.version),
              SideloadVersion.compare(offered, version) == 0,
              release.build == nil || package.build == release.build else { return false }
        if let id = app.expectedBundleID {
            return id.caseInsensitiveCompare(package.bundleId) == .orderedSame
        }
        return true
    }

    static func prepare(_ app: TrackedSideloadApp, asset: SideloadReleaseAsset,
                        transfer: AppPackageTransfer = AppPackageTransfer(),
                        retrying: @MainActor @Sendable () -> Void,
                        verifying: @MainActor @Sendable () -> Void) async throws -> SideloadShareItem {
        guard let release = app.latestRelease, release.ipaAssets.contains(asset),
              SideloadUpdateEvaluator.hasUpdate(app) else { throw SideloadIssue.mismatch }
        let version = try asset.version(repo: app.repo, tag: release.tag)
        let (file, info) = try await AppSourceReader.fetchInspected(
            version, exactSize: version.size, transfer: transfer, retrying: retrying, verifying: verifying)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let actual = info.version, actual.utf8.count <= 128, let build = info.build,
              (1...128).contains(build.utf8.count), build.rangeOfCharacter(from: .controlCharacters) == nil
        else { throw SideloadIssue.mismatch }
        let package = SideloadVerifiedPackage(bundleId: info.bundleID, version: actual, build: build)
        guard matches(package, app: app, release: release) else { throw SideloadIssue.mismatch }
        return try SideloadShareItem(app: app, tag: release.tag, asset: asset, package: package, file: file)
    }
}

final class SideloadShareItem: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let app: TrackedSideloadApp
    let tag: String
    let asset: SideloadReleaseAsset
    let package: SideloadVerifiedPackage

    fileprivate init(app: TrackedSideloadApp, tag: String, asset: SideloadReleaseAsset,
                     package: SideloadVerifiedPackage, file: URL) throws {
        self.app = app
        self.tag = tag
        self.asset = asset
        self.package = package
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("LilaShift-Update-\(id.uuidString).ipa")
        try FileManager.default.moveItem(at: file, to: target)
        self.url = target
    }

    // The share controller retains its item until dismissal. A cancellation
    // during the transfer or just before presentation also releases this file.
    deinit { try? FileManager.default.removeItem(at: url) }
}

enum SideloadTrackingInput: Sendable {
    case manifest(String)
    case source(String)
    case remote(URL)
    case ipa(URL)

    /// Run ZIP, network and JSON work away from the UI actor.
    nonisolated func read() async throws -> [TrackedSideloadApp] {
        try Task.checkCancellation()
        switch self {
        case .manifest(let value):
            guard value.utf8.count <= SideloadImporter.byteLimit else { throw SideloadImportError.malformed }
            return try SideloadImporter.importManifest(Data(value.utf8))
        case .source(let value):
            guard value.utf8.count <= SideloadImporter.byteLimit else { throw SideloadImportError.malformed }
            return try SideloadImporter.importSource(Data(value.utf8))
        case .remote(let url):
            let cap = Int64(SideloadImporter.byteLimit)
            let file = try await BoundedDownloader.shared.download(
                url, maximum: cap, budget: .sizeBased(maximum: cap), validateURL: { SideloadHTTPS.allowed($0) })
            defer { try? FileManager.default.removeItem(at: file) }
            try Task.checkCancellation()
            return try SideloadImporter.importSource(Data(contentsOf: file))
        case .ipa(let url):
            let info = try SideloadIPAParser.parse(at: url)
            return [TrackedSideloadApp(name: info.name, bundleId: info.bundleId,
                                       installedVersion: info.version, installedBuild: info.build,
                                       installationConfirmed: false, monitorUpdates: false)]
        }
    }
}
