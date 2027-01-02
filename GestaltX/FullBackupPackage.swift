// SPDX-License-Identifier: GPL-3.0-only
//
//  FullBackupPackage.swift
//  Line I1 / T-17: the full-package shape for LilaShift's OWN
//  data — every sandbox Gestalt backup plus the Home Screen
//  layout snapshot index, packed into one self-describing
//  archive with a manifest (per-item path, byte count and
//  SHA-256). Package shape follows 3106 v3.2.14's
//  .3106fullbackup organisation (QuinnTangO/3106, GPL-3.0);
//  the contents are strictly LilaShift's own data — no other
//  app's data is read or packed (cross-app data backup is out
//  of scope by decision).
//
//  Three-piece discipline: building verifies the finished
//  archive by re-opening it and re-hashing every member
//  against the manifest before it is offered for sharing;
//  inspecting an incoming package validates the manifest and
//  every item hash and parses each Gestalt plist before
//  anything is extracted; extraction lands in Documents,
//  from where the existing backup-import flow takes over —
//  the live cache is never written by this file.
//  See Licenses/ThirdPartyNotices.txt.

import Foundation
import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

enum FullBackupPackage {
    static let formatID = "lilashift.fullbackup"
    static let maxPackageBytes = 512 * 1024 * 1024

    struct Item: Codable, Equatable, Sendable {
        let path: String
        let byteCount: Int
        let sha256: String
        let kind: String
    }

    struct Manifest: Codable, Equatable, Sendable {
        let format: String
        let formatVersion: Int
        let createdAt: Date
        let appVersion: String?
        let items: [Item]
    }

    struct PackageInfo: Equatable, Sendable {
        let manifest: Manifest
        var itemCount: Int { manifest.items.count }
        var totalBytes: Int { manifest.items.reduce(0) { $0 + $1.byteCount } }
    }

    enum PackageError: LocalizedError {
        case invalidPackage
        var errorDescription: String? {
            L("The selected file is not a valid full backup package, or an item failed its SHA-256 check.")
        }
    }

    /// Builds the package from the current sandbox backups and
    /// layout snapshot index, then verifies the finished archive
    /// by re-reading it. Returns a shareable export.
    static func build() async throws -> TemporaryExport {
        let store = GestaltFileStore.live()
        let records = try await store.backups()
        var items: [Item] = []
        var payloads: [(path: String, data: Data)] = []
        for record in records {
            let data = try await store.readBackupForSandboxRestore(record)
            let path = "gestalt-backups/\(record.filename)"
            items.append(Item(path: path, byteCount: data.count,
                              sha256: BackupEngine.sha256Hex(of: data),
                              kind: "gestalt-backup"))
            payloads.append((path, data))
        }
        if let slots = try? HomeLayoutStore.listSlots() {
            let index = slots.map { slot in
                ["id": slot.id.uuidString, "name": slot.manifest.name,
                 "createdAt": ISO8601DateFormatter().string(from: slot.manifest.createdAt)]
            }
            if let data = try? JSONSerialization.data(withJSONObject: index, options: [.sortedKeys]) {
                items.append(Item(path: "layout-snapshots/index.json",
                                  byteCount: data.count,
                                  sha256: BackupEngine.sha256Hex(of: data),
                                  kind: "layout-index"))
                payloads.append(("layout-snapshots/index.json", data))
            }
        }
        let manifest = Manifest(format: formatID, formatVersion: 1,
                                createdAt: Date(),
                                appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
                                items: items)
        let manifestData = try JSONEncoder().encode(manifest)
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: staging) }
        let archive = try Archive(url: staging, accessMode: .create)
        func add(_ path: String, _ data: Data) throws {
            try archive.addEntry(with: path, type: .file,
                                 uncompressedSize: Int64(data.count),
                                 compressionMethod: .deflate) { offset, count in
                let start = Int(offset)
                let end = min(start + count, data.count)
                guard start < end else { return Data() }
                return data.subdata(in: start..<end)
            }
        }
        try add("manifest.json", manifestData)
        for payload in payloads { try add(payload.path, payload.data) }
        let export = try TemporaryExport(copying: staging, name: "LilaShift-FullBackup.zip")
        do {
            // Read-back verification of the actual share file:
            // every manifest item must be present and re-hash
            // to its recorded digest.
            _ = try verify(packageAt: export.url)
            return export
        } catch {
            export.cleanUp()
            throw error
        }
    }

    /// Validates a package file: manifest shape, item set and
    /// every SHA-256, plus a GestaltDocument parse of each
    /// Gestalt backup item. Throws on any mismatch.
    static func verify(packageAt url: URL) throws -> PackageInfo {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
              size <= maxPackageBytes else { throw PackageError.invalidPackage }
        let archive = try Archive(url: url, accessMode: .read)
        var manifest: Manifest?
        var found: [String: Data] = [:]
        // Cumulative budget across ALL entries (CloudBackup
        // discipline): the per-entry cap alone lets a crafted
        // package park thousands of just-under-the-cap entries in
        // memory at once and get the app jetsam-killed. The entry
        // count is capped for the same reason.
        var remaining = maxPackageBytes
        var fileCount = 0
        for entry in archive where entry.type == .file {
            fileCount += 1
            guard fileCount <= 4096,
                  entry.uncompressedSize <= UInt64(remaining) else {
                throw PackageError.invalidPackage
            }
            var bytes = Data()
            _ = try archive.extract(entry, bufferSize: 64 * 1024) { chunk in
                guard chunk.count <= remaining else {
                    throw PackageError.invalidPackage
                }
                remaining -= chunk.count
                bytes.append(chunk)
            }
            guard UInt64(bytes.count) == entry.uncompressedSize else {
                throw PackageError.invalidPackage
            }
            if entry.path == "manifest.json" {
                manifest = try JSONDecoder().decode(Manifest.self, from: bytes)
            } else {
                found[entry.path] = bytes
            }
        }
        guard let manifest, manifest.format == formatID,
              manifest.formatVersion == 1 else {
            throw PackageError.invalidPackage
        }
        for item in manifest.items {
            guard let data = found[item.path], data.count == item.byteCount,
                  BackupEngine.sha256Hex(of: data) == item.sha256 else {
                throw PackageError.invalidPackage
            }
            if item.kind == "gestalt-backup" {
                guard (try? GestaltDocument(data: data)) != nil else {
                    throw PackageError.invalidPackage
                }
            }
        }
        guard found.count == manifest.items.count else {
            throw PackageError.invalidPackage
        }
        return PackageInfo(manifest: manifest)
    }

    /// Extracts a verified package's Gestalt backups into
    /// Documents/FullBackupRestore-<timestamp>/ for the existing
    /// backup-import flow. The live cache is not touched.
    static func extractForRestore(packageAt url: URL) throws -> URL {
        let info = try verify(packageAt: url)
        let archive = try Archive(url: url, accessMode: .read)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let directory = FunToolsPaths.documents
            .appendingPathComponent("FullBackupRestore-\(stamp)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let wanted = Set(info.manifest.items.filter { $0.kind == "gestalt-backup" }.map(\.path))
        let manifestByPath = Dictionary(uniqueKeysWithValues: info.manifest.items.map { ($0.path, $0) })
        // The restore pass re-reads the archive after verify();
        // it gets its own cumulative budget and re-checks each
        // item's size and digest before writing, so a package
        // swapped or corrupted between the two passes cannot
        // slip unverified bytes into the restore directory.
        var remaining = maxPackageBytes
        for entry in archive where entry.type == .file && wanted.contains(entry.path) {
            guard entry.uncompressedSize <= UInt64(remaining) else {
                throw PackageError.invalidPackage
            }
            var bytes = Data()
            _ = try archive.extract(entry, bufferSize: 64 * 1024) { chunk in
                guard chunk.count <= remaining else {
                    throw PackageError.invalidPackage
                }
                remaining -= chunk.count
                bytes.append(chunk)
            }
            guard let item = manifestByPath[entry.path],
                  bytes.count == item.byteCount,
                  BackupEngine.sha256Hex(of: bytes) == item.sha256 else {
                throw PackageError.invalidPackage
            }
            let name = (entry.path as NSString).lastPathComponent
            try bytes.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
        return directory
    }
}

struct FullBackupPackageView: View {
    @State private var export: TemporaryExport?
    @State private var importing = false
    @State private var message: String?
    @State private var isWorking = false

    var body: some View {
        List {
            Section {
                Text(L("Packs all of this app's own backups — every Gestalt backup in the sandbox vault and the Home Screen layout snapshot index — into one self-describing package with a SHA-256 manifest. The finished package is verified by reading it back before it can be shared. Other apps' data is never included."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Build full backup package")) { build() }
                    .disabled(isWorking)
                if let export {
                    ShareLink(item: export.url) {
                        Label(L("Share full backup package"), systemImage: "square.and.arrow.up")
                    }
                }
            } header: {
                Text(L("Full Backup Package"))
            }
            Section {
                Button(L("Inspect a full backup package")) { importing = true }
                Text(L("Inspecting validates the manifest and every item's SHA-256 and parses each backup. Extracted backups land in Documents for the standard backup-import flow; the live cache is not written."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: {
                Text(L("Restore from package"))
            }
            if let message {
                Section { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            }
            if isWorking { ProgressView() }
        }
        .navigationTitle(L("Full Backup Package"))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let info = try FullBackupPackage.verify(packageAt: url)
                let directory = try FullBackupPackage.extractForRestore(packageAt: url)
                message = String(format: L("Package verified: %d items, %@ total. Backups extracted to %@ for import."),
                                 info.itemCount,
                                 ByteCountFormatter.string(fromByteCount: Int64(info.totalBytes), countStyle: .file),
                                 directory.lastPathComponent)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func build() {
        isWorking = true
        Task {
            do {
                export = try await FullBackupPackage.build()
                message = L("Package built and verified by read-back.")
            } catch {
                message = error.localizedDescription
            }
            isWorking = false
        }
    }
}
