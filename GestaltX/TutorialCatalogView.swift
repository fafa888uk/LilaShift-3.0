// SPDX-License-Identifier: GPL-3.0-only
//
//  TutorialCatalogView.swift
//  使用教程目录 (58000062): every bundled feature tutorial in
//  one place, reached from the Profile tab. Groups mirror the
//  Home sections — same names, same order — so a feature found
//  on Home is found again here under the same heading; features
//  that live only in the tool directory follow under their
//  directory group, and catalog presets close the list. Rows
//  open the same tutorial sheet the "?" buttons present; the
//  content is the bundled `FeatureTutorials.json` and no second
//  copy of it exists.
import SwiftUI

struct LilaTutorialCatalogView: View {
    @State private var searchText = ""
    @State private var selected: Row?

    private struct Row: Identifiable {
        /// The bundled tutorial id (`FeatureTutorials.json` key).
        let id: String
        let title: String
        let systemImage: String
    }

    private struct Group: Identifiable {
        let id: String
        let title: String
        let rows: [Row]
    }

    private var groups: [Group] {
        var placed = Set<String>()
        var result: [Group] = []

        func rows(for features: [LilaFeature]) -> [Row] {
            features.compactMap { feature in
                guard FeatureTutorialCatalog.tutorial(for: feature.tutorialID) != nil,
                      placed.insert(feature.tutorialID).inserted
                else { return nil }
                return Row(id: feature.tutorialID, title: feature.displayName,
                           systemImage: feature.systemImage)
            }
        }

        // 1. Home sections, same names and order as Home itself.
        for section in AuroraHomeCore.sections {
            let groupRows = rows(for: LilaFeatureRegistry.features(ids: section.entryIDs))
            if !groupRows.isEmpty {
                result.append(Group(id: "home.\(section.id)", title: section.title,
                                    rows: groupRows))
            }
        }
        // 2. Remaining registry features under their tool
        //    directory group, in directory order.
        for group in LilaToolGroup.allCases {
            let members = LilaFeatureRegistry.all.filter {
                LilaToolGroup.group(for: $0) == group
            }
            let groupRows = rows(for: members)
            if !groupRows.isEmpty {
                result.append(Group(id: "directory.\(group.id)", title: group.title,
                                    rows: groupRows))
            }
        }
        // 3. Catalog items no registry feature points at
        //    (the MobileGestalt presets): one closing group.
        let leftovers = FeatureCatalog.allItems.filter {
            FeatureTutorialCatalog.tutorial(for: $0.tutorialID) != nil
                && !placed.contains($0.tutorialID)
        }
        for item in leftovers { placed.insert(item.tutorialID) }
        if !leftovers.isEmpty {
            result.append(Group(
                id: "catalog.presets",
                title: LilaCopy.localized("功能预设", "Feature Presets"),
                rows: leftovers.map {
                    Row(id: $0.tutorialID, title: $0.chineseName, systemImage: $0.symbol)
                }))
        }
        return result
    }

    private var visibleGroups: [Group] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return groups }
        return groups.compactMap { group in
            let rows = group.rows.filter {
                $0.title.localizedCaseInsensitiveContains(query)
            }
            return rows.isEmpty ? nil
                : Group(id: group.id, title: group.title, rows: rows)
        }
    }

    var body: some View {
        List {
            ForEach(visibleGroups) { group in
                Section {
                    ForEach(group.rows) { row in
                        Button {
                            selected = row
                        } label: {
                            HStack(spacing: LilaSpacing.medium) {
                                Image(systemName: row.systemImage)
                                    .font(.body)
                                    .foregroundStyle(LilaColors.indigo)
                                    .frame(width: 28)
                                Text(row.title)
                                    .foregroundStyle(LilaColors.ink)
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(LilaColors.muted)
                            }
                            .frame(minHeight: LilaSpacing.minTapTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tutorial-catalog.\(row.id)")
                    }
                } header: {
                    Text(group.title)
                }
            }
        }
        .lilaContentWidth()
        .lilaPageBackground()
        .navigationTitle(LilaCopy.localized("使用教程", "Tutorials"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText,
                    prompt: LilaCopy.localized("搜索教程", "Search tutorials"))
        .sheet(item: $selected) { row in
            LilaTutorialSheet(featureID: row.id, fallbackTitle: row.title)
        }
    }
}
