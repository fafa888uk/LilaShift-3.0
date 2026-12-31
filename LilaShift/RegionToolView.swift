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
                Text(LilaCopy.localized("选择一个国家，同时暂存其地区码与联动的销售地区。改动只是暂存——像其他改动一样审查并应用；可能需要重启。", "Pick a country to stage its region code and the linked sales region together. Changes are staged only — review and apply them like any other change; a restart may be required."))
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
                    LabeledContent(LilaCopy.localized("原地区码", "Original Region Code"), value: originals.regionCode ?? LilaCopy.localized("未设置", "Not Set"))
                    LabeledContent(LilaCopy.localized("原销售地区", "Original Sales Region"), value: originals.regionInfo ?? originals.legacyRegionInfo ?? LilaCopy.localized("未设置", "Not Set"))
                    Button(LilaCopy.localized("恢复原地区", "Restore Original Region")) { restoreOriginals() }
                } else {
                    Text(LilaCopy.localized("尚无地区备份。本页第一次改动时会把当前值记录在这里。", "No region backup yet. The first change made on this page records the current values here."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } header: { Text(LilaCopy.localized("原值", "Original Values")) }

            // 3-13 EU eligibility: the alternative-marketplace /
            // browser-engine eligibility domain is not reachable
            // through the MobileGestalt cache channel this page
            // writes, so it is labelled unavailable rather than
            // presented as a working switch.
            Section {
                LabeledContent(LilaCopy.localized("欧盟资格（替代商店 / 浏览器引擎）", "EU Eligibility (Alternative Stores / Browser Engines)"),
                               value: L("Unavailable"))
                Text(LilaCopy.localized("这项资格由单独的系统资格域决定，地区码写入路径够不到。只改地区码不会授予这项资格，因此本页不提供它的开关。", "This eligibility is decided in a separate system eligibility domain that the region-code write path cannot reach. Changing the region code alone does not grant it, so this page does not offer a switch for it."))
                    .font(.footnote).foregroundStyle(.secondary)
            } header: { Text(LilaCopy.localized("欧盟", "European Union")) }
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
        message = LilaCopy.localized("地区已暂存。审查并应用后写入。", "Region staged. Review and apply to write it.")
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
        message = LilaCopy.localized("原地区已暂存。审查并应用后写入。", "Original region staged. Review and apply to write it.")
    }
}
