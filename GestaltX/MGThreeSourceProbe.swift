// SPDX-License-Identifier: GPL-3.0-only
//
//  MGThreeSourceProbe.swift
//  Line I1 / 2-46: MobileGestalt three-source slot probe —
//  factory backup value vs current configuration value vs the
//  live MGCopyAnswer value, side by side, plus the full slot
//  table of the resolved cache layout and a free key-name probe.
//
//  Follows Erosion-CN v1.0.19's MGInspectorView (Kianuni,
//  GPL-3.0) in organisation; all three sources are LilaShift's
//  own: the earliest verified backup record (GestaltFileStore),
//  the current device document (GestaltFileStore.loadDevice),
//  and LiveGestaltProbe for the live answer. The page is
//  read-only — it never stages or writes anything. A source
//  that cannot be read is shown as unreadable, not as equal.
//  See Licenses/ThirdPartyNotices.txt.

import Foundation
import SwiftUI

enum MGThreeSourceProbe {
    struct Row: Identifiable, Equatable, Sendable {
        let key: String
        let factoryValue: String?
        let currentValue: String?
        let liveValue: String?
        var id: String { key }
        var allAgree: Bool {
            factoryValue != nil && factoryValue == currentValue && currentValue == liveValue
        }
    }

    static func describe(_ value: Any?) -> String? {
        switch value {
        case nil: return nil
        case let number as NSNumber: return number.stringValue
        case let text as String: return text
        case let data as Data: return "<\(data.count) bytes>"
        case let array as [Any]: return "<\(array.count) items>"
        case let dict as [String: Any]: return "<\(dict.count) keys>"
        default: return String(describing: value!)
        }
    }

    /// Builds one comparison row for a key from the three
    /// documents/answers. Pure: callers supply the values.
    static func row(key: String, factory: GestaltDocument?,
                    current: GestaltDocument?) -> Row {
        Row(key: key,
            factoryValue: describe(factory?.extra[key]),
            currentValue: describe(current?.extra[key]),
            liveValue: describe(LiveGestaltProbe.query(key)))
    }

    /// The curated key set the comparison opens with: identity,
    /// region and the headline capability keys.
    static let defaultKeys: [String] = [
        GestaltKeys.productType, GestaltKeys.hardwareModel, GestaltKeys.cpu,
        GestaltKeys.regionCode, GestaltKeys.artwork,
        GestaltBootSafetyPolicy.CapabilityKey.dynamicIsland,
        GestaltBootSafetyPolicy.CapabilityKey.aod,
        GestaltBootSafetyPolicy.CapabilityKey.appIntelligence,
        GestaltBootSafetyPolicy.CapabilityKey.chargeLimit,
        GestaltBootSafetyPolicy.CapabilityKey.stageManager,
    ]
}

struct MGThreeSourceProbeView: View {
    @State private var rows: [MGThreeSourceProbe.Row] = []
    @State private var slotSummary: String?
    @State private var freeKey = ""
    @State private var freeRow: MGThreeSourceProbe.Row?
    @State private var status: String?
    @State private var isLoading = false

    var body: some View {
        List {
            Section {
                Text(L("For each key, three sources are compared: the factory backup value, the current configuration value, and the live system answer. Disagreement is shown, not hidden. This page is read-only."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Button(L("Compare now")) { load() }
                    .disabled(isLoading)
                if isLoading { ProgressView() }
                if let slotSummary {
                    Text(slotSummary).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("MG Three-Source Probe"))
            }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.key).font(.caption).lineLimit(1)
                            Text(String(format: L("Factory: %@ · Current: %@ · Live: %@"),
                                        row.factoryValue ?? L("Unreadable"),
                                        row.currentValue ?? L("Unreadable"),
                                        row.liveValue ?? L("Unreadable")))
                                .font(.caption2).foregroundStyle(.secondary)
                            if !row.allAgree {
                                Text(L("Sources disagree"))
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                        }
                    }
                } header: {
                    Text(L("Key comparison"))
                }
            }
            Section {
                TextField(L("Free key name"), text: $freeKey)
                    .autocorrectionDisabled()
                Button(L("Probe this key")) { probeFreeKey() }
                    .disabled(freeKey.isEmpty)
                if let freeRow {
                    Text(String(format: L("Factory: %@ · Current: %@ · Live: %@"),
                                freeRow.factoryValue ?? L("Unreadable"),
                                freeRow.currentValue ?? L("Unreadable"),
                                freeRow.liveValue ?? L("Unreadable")))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Free key probe"))
            }
            if let status {
                Section { Text(status).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(L("MG Three-Source Probe"))
        .task { load() }
    }

    private func load() {
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let store = GestaltFileStore.live()
            let current = try? await store.loadDevice()
            var factory: GestaltDocument?
            var slots: String?
            if let current {
                if let records = try? await store.backups(),
                   let earliest = records.last,
                   let data = try? await store.readBackupForSandboxRestore(earliest) {
                    factory = try? GestaltDocument(data: data)
                }
                if let layout = try? LayoutResolver.resolve(
                    cacheUUID: current.document.cacheUUID,
                    cacheData: current.document.cacheData) {
                    slots = String(format: L("Cache layout resolved: %d slots, CacheUUID %@"),
                                   layout.slotCount, current.document.cacheUUID ?? "—")
                }
            }
            let built = MGThreeSourceProbe.defaultKeys.map {
                MGThreeSourceProbe.row(key: $0, factory: factory,
                                       current: current?.document)
            }
            await MainActor.run {
                rows = built
                slotSummary = slots
                status = current == nil
                    ? L("The current configuration could not be loaded on this device.")
                    : nil
                isLoading = false
            }
        }
    }

    private func probeFreeKey() {
        Task.detached(priority: .userInitiated) {
            let store = GestaltFileStore.live()
            let current = try? await store.loadDevice()
            var factory: GestaltDocument?
            if let records = try? await store.backups(),
               let earliest = records.last,
               let data = try? await store.readBackupForSandboxRestore(earliest) {
                factory = try? GestaltDocument(data: data)
            }
            let row = MGThreeSourceProbe.row(key: freeKey, factory: factory,
                                             current: current?.document)
            await MainActor.run { freeRow = row }
        }
    }
}
