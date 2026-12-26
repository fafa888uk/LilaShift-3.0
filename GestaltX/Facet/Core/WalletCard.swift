// SPDX-License-Identifier: GPL-3.0-only
//
//  WalletCard.swift
//  从 /private/var/mobile/Library/Passes/Cards 里读到的一张钱包卡。
//

import Foundation

struct WalletCard: Identifiable, Hashable {
    let id: String            // pass id / 文件名（不含 .pkpass）
    let directory: String     // 绝对路径
    var organization: String
    var title: String
    var network: String
    var passType: String
    var thumbnailPNG: Data?
    var appliedAt: Date?      // 本 App 写入过的时间
    var artworkHash: String   // 当前卡面 @3x 的短哈希，用于确认写没写进去

    var displayName: String {
        if !title.isEmpty { return title }
        if !organization.isEmpty { return organization }
        return id
    }

    var subtitle: String {
        var parts: [String] = []
        if !organization.isEmpty { parts.append(organization) }
        if !network.isEmpty { parts.append(network) }
        if appliedAt != nil { parts.append(L("Artwork replaced")) }
        return parts.joined(separator: " · ")
    }
}

/// Identity of one card's decoded thumbnail in
/// `FacetWalletModel.thumbnailCache`. The artwork hash and the
/// thumbnail byte count are part of the key: applying or
/// restoring a card face changes both, so a stale decoded image
/// can never be served for new artwork under the same card id.
struct WalletThumbnailKey: Hashable {
    let cardID: String
    let artworkHash: String
    let byteCount: Int

    init(_ card: WalletCard) {
        cardID = card.id
        artworkHash = card.artworkHash
        byteCount = card.thumbnailPNG?.count ?? 0
    }
}

struct BackupEntry: Identifiable, Hashable {
    let id: String            // 目录名
    let cardID: String
    let cardName: String
    let createdAt: Date
    let fileCount: Int
    let direction: String     // flash / restore
    /// Thumbnail of the artwork this backup holds (its primary
    /// skin file), so the history list shows WHAT would come back,
    /// not just when it was taken. Nil for legacy backups whose
    /// stored skin cannot be decoded.
    var thumbnailPNG: Data? = nil
}
