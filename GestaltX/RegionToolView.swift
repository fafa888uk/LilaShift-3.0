// SPDX-License-Identifier: GPL-3.0-only
// Region tool page (line I2, 1-3 + 3-13): 15-country single-select
// list; choosing a country stages BOTH the region code and the
// linked sales region through the existing region write path
// (GestaltManager.regionCodeID / regionID -> applyRegion, whose
// iOS 27 guard only writes RegionInfo keys already in the cache).
// The page keeps its OWN original-value backup so it can restore
// exactly what it changed, independent of other tools.
import SwiftUI

/// The region tool's own originals, captured the first time the
/// page stages a change (before any of its writes are applied).
enum RegionToolOriginalStore {
    static let storageKey = "lila.regionTool.originals.v1"
    struct Originals: Codable {
        var regionCode: String?
        var regionInfo: String?
        var legacyRegionInfo: String?
    }
    static func load() -> Originals? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(Originals.self, from: data)
    }
    static func save(_ originals: Originals) {
        if let data = try? JSONEncoder().encode(originals) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: storageKey) }
}

struct RegionToolView: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var originals = RegionToolOriginalStore.load()
    @State private var message: String?

    private var countries: [RegionPreset] { RegionPreset.all.filter { $0.id != "keep" } }

    var body: some View {
        List {
            Section {
                Text(L("Pick a country to stage its region code and the linked sales region together. Changes are staged only — review and apply them like any other change; a restart may be required."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                ForEach(countries) { preset in
                    Button {
                        select(preset)
                    } label: {
                        HStack {
                            Text(L(preset.title))
                            Spacer()
                            Text(preset.info).font(.caption).foregroundStyle(.secondary)
                            if model.regionCodeID == preset.id {
                                Image(systemName: "checkmark").foregroundStyle(Color.gestaltAccent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: { Text(L("Region")) }

            Section {
                if let originals {
                    LabeledContent(L("Original Region Code"), value: originals.regionCode ?? L("Not Set"))
                    LabeledContent(L("Original Sales Region"), value: originals.regionInfo ?? originals.legacyRegionInfo ?? L("Not Set"))
                    Button(L("Restore Original Region")) { restoreOriginals() }
                } else {
                    Text(L("No region backup yet. The first change made on this page records the current values here."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text(L("Original Values")) }

            // 3-13 EU eligibility: the alternative-marketplace /
            // browser-engine eligibility domain is not reachable
            // through the MobileGestalt cache channel this page
            // writes, so it is labelled unavailable rather than
            // presented as a working switch.
            Section {
                LabeledContent(L("EU Eligibility (Alternative Stores / Browser Engines)"),
                               value: L("Unavailable"))
                Text(L("This eligibility is decided in a separate system eligibility domain that the region-code write path cannot reach. Changing the region code alone does not grant it, so this page does not offer a switch for it."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: { Text(L("European Union")) }
        }
        .navigationTitle(L("Region"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func select(_ preset: RegionPreset) {
        if originals == nil, let snapshot = model.snapshot {
            let captured = RegionToolOriginalStore.Originals(
                regionCode: snapshot.originalValue(for: GestaltKeys.regionCode) as? String,
                regionInfo: snapshot.originalValue(for: GestaltKeys.regionInfo) as? String,
                legacyRegionInfo: snapshot.originalValue(for: GestaltKeys.legacyRegionInfo) as? String)
            RegionToolOriginalStore.save(captured)
            originals = captured
        }
        // Sales-region linkage: both pickers move together on this page.
        model.regionCodeID = preset.id
        model.regionID = preset.id
        message = L("Region staged. Review and apply to write it.")
    }

    private func restoreOriginals() {
        guard let originals else { return }
        // Stage the page's own originals back through the field
        // staging path; keys that were absent are removed again.
        if let code = originals.regionCode {
            try? model.stage(FieldDraft(originalKey: GestaltKeys.regionCode, key: GestaltKeys.regionCode,
                                        kind: .string, text: code, originalValue: code as NSString))
        } else { model.removeField(GestaltKeys.regionCode) }
        if let info = originals.regionInfo {
            try? model.stage(FieldDraft(originalKey: GestaltKeys.regionInfo, key: GestaltKeys.regionInfo,
                                        kind: .string, text: info, originalValue: info as NSString))
        } else { model.removeField(GestaltKeys.regionInfo) }
        if let legacy = originals.legacyRegionInfo {
            try? model.stage(FieldDraft(originalKey: GestaltKeys.legacyRegionInfo, key: GestaltKeys.legacyRegionInfo,
                                        kind: .string, text: legacy, originalValue: legacy as NSString))
        } else { model.removeField(GestaltKeys.legacyRegionInfo) }
        model.regionCodeID = "keep"; model.regionID = "keep"
        message = L("Original region staged. Review and apply to write it.")
    }
}
