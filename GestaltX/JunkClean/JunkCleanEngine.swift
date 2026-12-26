// SPDX-License-Identifier: GPL-3.0-only
//
//  JunkCleanEngine.swift
//  照片垃圾清理（自研）：基于 Photos 框架（PHAsset）的扫描与删除。
//
//  Three scan shapes, all read-only until the user acts:
//  - Duplicate photos: an APPROXIMATE match — same pixel size,
//    same creation date and same resource file size. The page
//    says plainly that this is approximate; it is not a content
//    hash and must never be presented as exact.
//  - Screenshots: the system's Screenshots smart album,
//    clustered by calendar day.
//  - Large videos: every video asset, sorted by measured
//    resource size, largest first.
//
//  Deletion discipline (hard rules, not UI hints):
//  - Nothing is deleted automatically or in the background.
//    The only delete path is `delete(identifiers:)`, called by
//    the store after the user selected items by hand and
//    confirmed a second time in the page's dialog.
//  - Deletion goes through `PHAssetChangeRequest.deleteAssets`,
//    so items land in the Photos "Recently Deleted" album and
//    stay recoverable there for 30 days.
//  - An asset whose resource size Photos does not report keeps
//    `fileSize == nil` and is shown as "Unknown size" — a size
//    is never invented, and such assets cannot form a duplicate
//    group (the size leg of the match is unprovable).

import Foundation
import Photos

/// The three junk categories this module scans for.
enum JunkCleanCategory: String, Sendable {
    case duplicates
    case screenshots
    case largeVideos
}

/// One photo or video asset in a scan result.
struct JunkCleanItem: Identifiable, Equatable, Sendable {
    /// `PHAsset.localIdentifier`.
    let id: String
    let category: JunkCleanCategory
    let creationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    /// Measured resource size in bytes, or `nil` when Photos
    /// does not report one. Never estimated.
    let fileSize: Int64?
    /// Seconds; 0 for still images.
    let duration: TimeInterval
}

/// One display group of scan results (one duplicate set, one
/// day of screenshots, or the whole large-video list).
struct JunkCleanGroup: Identifiable, Equatable, Sendable {
    let id: String
    let category: JunkCleanCategory
    /// Localized-ready group heading data: for screenshots the
    /// day; for duplicates the shared dimensions; unused (nil)
    /// for the large-video list.
    let day: Date?
    let items: [JunkCleanItem]

    /// Sum of the sizes that were actually measured. Unknown
    /// sizes contribute nothing and are counted separately.
    var knownBytes: Int64 {
        items.compactMap(\.fileSize).reduce(0, +)
    }
    var unknownSizeCount: Int {
        items.filter { $0.fileSize == nil }.count
    }
}

enum JunkCleanEngine {
    /// The large-video list is capped so a huge library cannot
    /// stall the page; the cap applies after sorting, so the
    /// largest videos are always the ones shown.
    static let largeVideoLimit = 300

    // MARK: - Pure grouping (unit-testable, no Photos calls)

    /// The duplicate key: pixel size + creation date + file
    /// size. Assets missing a creation date or a measured size
    /// cannot match — the unprovable leg excludes them instead
    /// of guessing.
    static func duplicateKey(for item: JunkCleanItem) -> String? {
        guard let creationDate = item.creationDate,
              let fileSize = item.fileSize else { return nil }
        return "\(item.pixelWidth)x\(item.pixelHeight)"
            + "|\(creationDate.timeIntervalSince1970)"
            + "|\(fileSize)"
    }

    /// Groups still images into duplicate sets (2+ items per
    /// set), largest total size first.
    static func duplicateGroups(from items: [JunkCleanItem]) -> [JunkCleanGroup] {
        var byKey: [String: [JunkCleanItem]] = [:]
        for item in items where item.category == .duplicates {
            guard let key = duplicateKey(for: item) else { continue }
            byKey[key, default: []].append(item)
        }
        return byKey
            .filter { $0.value.count >= 2 }
            .map { key, group in
                JunkCleanGroup(id: "dup|\(key)", category: .duplicates,
                               day: nil, items: group)
            }
            .sorted { $0.knownBytes > $1.knownBytes }
    }

    /// Clusters screenshots by calendar day, newest day first,
    /// newest shot first inside a day.
    static func screenshotGroups(from items: [JunkCleanItem],
                                 calendar: Calendar = .current) -> [JunkCleanGroup] {
        var byDay: [Date: [JunkCleanItem]] = [:]
        var undated: [JunkCleanItem] = []
        for item in items where item.category == .screenshots {
            if let date = item.creationDate {
                byDay[calendar.startOfDay(for: date), default: []].append(item)
            } else {
                undated.append(item)
            }
        }
        var groups = byDay.map { day, group in
            JunkCleanGroup(id: "shots|\(day.timeIntervalSince1970)",
                           category: .screenshots, day: day,
                           items: group.sorted {
                               ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast)
                           })
        }.sorted { ($0.day ?? .distantPast) > ($1.day ?? .distantPast) }
        if !undated.isEmpty {
            groups.append(JunkCleanGroup(id: "shots|undated", category: .screenshots,
                                         day: nil, items: undated))
        }
        return groups
    }

    /// Videos sorted by measured size, largest first; unknown
    /// sizes go last (they are listed, never ranked by a guess).
    static func sortedLargeVideos(from items: [JunkCleanItem]) -> [JunkCleanItem] {
        items.filter { $0.category == .largeVideos }.sorted { a, b in
            switch (a.fileSize, b.fileSize) {
            case let (x?, y?): return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return (a.creationDate ?? .distantPast) > (b.creationDate ?? .distantPast)
            }
        }
    }

    // MARK: - Authorization

    static func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    static func requestAuthorization() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    // MARK: - Scanning (read-only)

    /// Runs all three scans. The caller must have checked that
    /// authorization is `.authorized` or `.limited` first; with
    /// `.limited` only the user-allowed assets are visible and
    /// the page labels the result as possibly incomplete.
    static func scan() -> [JunkCleanGroup] {
        var groups: [JunkCleanGroup] = []
        groups += duplicateGroups(from: fetchItems(mediaType: .image, category: .duplicates))
        groups += screenshotGroups(from: fetchScreenshotItems())
        let videos = sortedLargeVideos(from: fetchItems(mediaType: .video, category: .largeVideos))
        if !videos.isEmpty {
            groups.append(JunkCleanGroup(
                id: "videos|all", category: .largeVideos, day: nil,
                items: Array(videos.prefix(largeVideoLimit))))
        }
        return groups
    }

    private static func fetchItems(mediaType: PHAssetMediaType,
                                   category: JunkCleanCategory) -> [JunkCleanItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: mediaType, options: options)
        var items: [JunkCleanItem] = []
        items.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            items.append(makeItem(asset, category: category))
        }
        return items
    }

    private static func fetchScreenshotItems() -> [JunkCleanItem] {
        let albums = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil)
        var items: [JunkCleanItem] = []
        albums.enumerateObjects { album, _, _ in
            let result = PHAsset.fetchAssets(in: album, options: nil)
            result.enumerateObjects { asset, _, _ in
                items.append(makeItem(asset, category: .screenshots))
            }
        }
        return items
    }

    private static func makeItem(_ asset: PHAsset, category: JunkCleanCategory) -> JunkCleanItem {
        JunkCleanItem(
            id: asset.localIdentifier,
            category: category,
            creationDate: asset.creationDate,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            fileSize: resourceSize(of: asset),
            duration: asset.duration)
    }

    /// The original resource's file size as Photos reports it,
    /// or nil when it does not report one.
    private static func resourceSize(of asset: PHAsset) -> Int64? {
        guard let resource = PHAssetResource.assetResources(for: asset).first else { return nil }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value
    }

    // MARK: - Deletion (the ONLY delete path)

    /// Deletes exactly the assets the user selected, through
    /// the Photos change request, so they land in Recently
    /// Deleted. Called only from the store after an explicit
    /// selection plus a second confirmation in the page.
    static func delete(identifiers: [String],
                       completion: @escaping (Bool, String?) -> Void) {
        guard !identifiers.isEmpty else {
            completion(false, L("Nothing was selected."))
            return
        }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard assets.count > 0 else {
            completion(false, L("The selected photos could not be found."))
            return
        }
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        } completionHandler: { success, error in
            completion(success, error?.localizedDescription)
        }
    }
}
