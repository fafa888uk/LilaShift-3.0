// SPDX-License-Identifier: GPL-3.0-only
// W-07: deleting a DCIM photo or video offers two routes,
// side by side, with the difference stated on the page:
//  • Delete from Photos Library — the public Photos API
//    removes the asset and its generated thumbnails; the item
//    lands in Recently Deleted and the system clears it after
//    about 30 days. Needs photo-library authorization.
//  • Delete File Directly — removes just the file (after the
//    usual safety-net backup); thumbnails the library made can
//    remain behind, which the page says out loud.
// The media-protection folder rules (W-08: DCIM / PhotoData /
// iTunes_Control subfolders and the Purchases / Recordings /
// Books folders are never deleted as folders) are carried here
// for the delete paths this file adds — this flow only ever
// deletes single files, never a folder.
import Foundation
import Photos
import SwiftUI

enum W6MediaProtectionPolicy {
    /// Folders that must never be deleted as folders: media
    /// library internals and the store content folders.
    static func isProtectedFolder(path: String) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        guard let name = components.last else { return false }
        if ["Purchases", "Recordings", "Books"].contains(name) { return true }
        // Any subfolder inside DCIM / PhotoData / iTunes_Control.
        for anchor in ["DCIM", "PhotoData", "iTunes_Control"] {
            if let index = components.firstIndex(of: anchor), index < components.count - 1 {
                return true
            }
        }
        return false
    }
}

enum W6PhotoLibraryDelete {
    static func isDCIMMedia(_ url: URL) -> Bool {
        guard url.path.contains("/DCIM/") else { return false }
        let kind = W6MediaKind.of(url)
        return kind == .image || kind == .video
    }

    static func authorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .notDetermined {
            return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return current
    }

    /// Match a DCIM file to its PHAsset by original filename
    /// (the public PHAssetResource route).
    static func findAsset(for url: URL) -> PHAsset? {
        let mediaType: PHAssetMediaType = W6MediaKind.of(url) == .video ? .video : .image
        let assets = PHAsset.fetchAssets(with: mediaType, options: nil)
        var match: PHAsset?
        assets.enumerateObjects { asset, _, stop in
            let resources = PHAssetResource.assetResources(for: asset)
            if resources.first?.originalFilename == url.lastPathComponent {
                match = asset
                stop.pointee = true
            }
        }
        return match
    }

    /// Delete through the library; completion proves the change
    /// was accepted (the asset then sits in Recently Deleted).
    static func deleteFromLibrary(_ asset: PHAsset) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        }
        W6OperationLog.record(action: "photos-delete", path: asset.localIdentifier,
                              detail: "deleted via PHPhotoLibrary; lands in Recently Deleted")
    }

    /// Direct file deletion, safety-net backup first. Folders
    /// on the protected list are refused outright.
    static func deleteFileDirectly(_ url: URL) throws {
        guard !W6MediaProtectionPolicy.isProtectedFolder(path: url.path) else {
            throw W6PhotoDeleteError.protectedFolder
        }
        _ = try W6EditorSafety.backup(url)
        try FileManager.default.removeItem(at: url)
        W6OperationLog.record(action: "file-delete", path: url.path, detail: "backup taken before direct delete")
    }
}

enum W6PhotoDeleteError: LocalizedError {
    case protectedFolder
    var errorDescription: String? {
        L("This folder is protected media storage and is never deleted.")
    }
}

// MARK: - View

struct W6PhotoDeleteView: View {
    let url: URL

    @Environment(\.dismiss) private var dismiss
    @State private var status: String?
    @State private var failure: String?
    @State private var working = false

    var body: some View {
        List {
            Section {
                Text(L("Deleting from the Photos library moves the item to Recently Deleted, where the system keeps it for about 30 days. Its thumbnails are removed too."))
                Button(L("Delete from Photos Library")) { deleteViaLibrary() }
                    .disabled(working)
            }
            Section {
                Text(L("Deleting the file directly removes only the file. Thumbnails the Photos library generated can remain behind."))
                Button(L("Delete File Directly"), role: .destructive) { deleteDirectly() }
                    .disabled(working)
            }
            if let status { Section { Text(status).foregroundStyle(.secondary) } }
            if let failure { Section { Text(failure).foregroundStyle(.red) } }
        }
        .navigationTitle(L("Delete Media"))
    }

    private func deleteViaLibrary() {
        working = true
        Task {
            let authorization = await W6PhotoLibraryDelete.authorization()
            guard authorization == .authorized || authorization == .limited else {
                failure = L("Photos access is needed to delete from the library.")
                working = false
                return
            }
            guard let asset = W6PhotoLibraryDelete.findAsset(for: url) else {
                failure = L("No matching item was found in the Photos library.")
                working = false
                return
            }
            do {
                try await W6PhotoLibraryDelete.deleteFromLibrary(asset)
                status = L("Deleted.")
                failure = nil
                working = false
                dismiss()
            } catch {
                failure = error.localizedDescription
                working = false
            }
        }
    }

    private func deleteDirectly() {
        do {
            try W6PhotoLibraryDelete.deleteFileDirectly(url)
            status = L("Deleted.")
            failure = nil
            dismiss()
        } catch {
            failure = error.localizedDescription
        }
    }
}
