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

struct FeatureCatalogProjection: Sendable {
    let request: FeatureCatalogProjectionRequest
    let items: [FeatureCatalogItem]
    let groups: [FeatureCatalog.SearchGroup]

    static func build(_ request: FeatureCatalogProjectionRequest) throws -> Self {
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("ProjectFeatureCatalog", id: trace.makeSignpostID())
        defer { trace.endInterval("ProjectFeatureCatalog", interval) }
        try Task.checkCancellation()
        if request.group == .aboutHelp { return Self(request: request, items: [], groups: []) }
        var items = FeatureCatalog.apply(
            FeatureCatalog.allItems, query: request.query, category: request.category, riskLevel: request.riskLevel,
            settings: request.settings, catalogSort: request.sort, favoritesFirst: request.favoritesFirst,
            favoriteIDs: request.favoriteIDs)
        if let group = request.group { items = items.filter { FeatureCategoryGroup.group(for: $0) == group } }
        try Task.checkCancellation()
        let groups = request.isSearching && request.group == nil ? FeatureCatalog.groupByCategory(items) : []
        return Self(request: request, items: items, groups: groups)
    }
}
