// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os

struct FeatureCatalogProjectionRequest: Equatable, Sendable {
    let query: String
    let category: FeatureCatalogCategory?
    let riskLevel: CapabilityRiskLevel?
    let group: FeatureCategoryGroup?
    let settings: FeatureCatalogSettings
    let sort: CatalogSort
    let favoritesFirst: Bool
    let favoriteIDs: Set<String>

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// Reuse the same language snapshot for chip counts and rows. A filter
/// should not re-scan the registry for every chip on every SwiftUI update.
struct CatalogGroupIndex: Sendable {
    let items: [FeatureCatalogItem]
    let groups: [FeatureCategoryGroup: [FeatureCatalogItem]]

    init(_ items: [FeatureCatalogItem]) {
        self.items = items
        self.groups = Dictionary(grouping: items, by: FeatureCategoryGroup.group(for:))
    }

    func count(_ group: FeatureCategoryGroup?) -> Int {
        guard let group else { return items.count }
        return group == .aboutHelp ? HelpEntry.all.count : groups[group]?.count ?? 0
    }

    func source(_ group: FeatureCategoryGroup?) -> [FeatureCatalogItem] {
        guard let group else { return items }
        return groups[group] ?? []
    }
}

struct FeatureCatalogProjection: Sendable {
    let request: FeatureCatalogProjectionRequest
    let items: [FeatureCatalogItem]
    let groups: [FeatureCatalog.SearchGroup]
    let index: CatalogGroupIndex

    static func build(_ request: FeatureCatalogProjectionRequest,
                      index: CatalogGroupIndex? = nil) throws -> Self {
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("ProjectFeatureCatalog", id: trace.makeSignpostID())
        defer { trace.endInterval("ProjectFeatureCatalog", interval) }
        try Task.checkCancellation()
        let sourceIndex = index ?? CatalogGroupIndex(FeatureCatalog.allItems)
        if request.group == .aboutHelp { return Self(request: request, items: [], groups: [], index: sourceIndex) }
        let source = sourceIndex.source(request.group)
        let items = FeatureCatalog.apply(
            source, query: request.query, category: request.category, riskLevel: request.riskLevel,
            settings: request.settings, catalogSort: request.sort, favoritesFirst: request.favoritesFirst,
            favoriteIDs: request.favoriteIDs)
        try Task.checkCancellation()
        let groups = request.isSearching && request.group == nil ? FeatureCatalog.groupByCategory(items) : []
        return Self(request: request, items: items, groups: groups, index: sourceIndex)
    }
}
