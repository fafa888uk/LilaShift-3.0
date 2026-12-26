// SPDX-License-Identifier: GPL-3.0-only
//
//  R2OTABlock.swift
//  Checklist 180: two-layer system OTA block.
//
//  Preference layer: `SUQueryCustomerBuilds` in the two software
//  update preference domains, written through PlistStore. Blocking
//  writes NO; restoring writes an explicit YES — never a key
//  removal, because cfprefsd caches the domain and re-flushes its
//  old NO over a plain removal, which would leave the block in
//  place while the UI claims it is gone.
//
//  Gestalt layer: the three internal flags
//  LBJfwOEzExRxzlAnSuI7eg / EqrsVvjcYDdxHBiQmGhAWw /
//  Oji6HRoPi7rH7HPdWVakuw set to integer 1, staged through the
//  same GestaltManager field-edit write path the single internal
//  presets (checklist 225–227) use, so both pages always agree on
//  the state. Blocking is only reported when a read-back of both
//  layers matches; each layer can be toggled on its own.

import Combine
import SwiftUI
import Foundation

enum R2OTAStore {
    static let key = "SUQueryCustomerBuilds"
    static let domains: [PlistDomain] = [.softwareUpdateServices, .mobileSoftwareUpdate]
    static let gestaltKeys = [
        "LBJfwOEzExRxzlAnSuI7eg",
        "EqrsVvjcYDdxHBiQmGhAWw",
        "Oji6HRoPi7rH7HPdWVakuw",
    ]

    /// True only when BOTH preference domains read back NO.
    static func prefsBlocked() -> Bool {
        domains.allSatisfy {
            (PlistStore.shared.value(forKey: key, domain: $0) as? NSNumber)?.boolValue == false
        }
    }

    static func setPrefsBlocked(_ blocked: Bool) throws {
        for domain in domains {
            _ = try PlistStore.shared.write(
                domain,
                changes: [key: NSNumber(value: !blocked)],
                owner: .r2Tools,
                log: { _ in })
        }
        guard prefsBlocked() == blocked else {
            throw Hotd0gError.io(LilaCopy.localized(
                "偏好层写入后回读不一致，状态未确认。",
                "Preference layer read-back mismatch; state not confirmed."))
        }
    }

    /// True only when all three Gestalt flags read back integer 1.
    static func gestaltBlocked(in extra: [String: Any]?) -> Bool {
        guard let extra else { return false }
        return gestaltKeys.allSatisfy { (extra[$0] as? NSNumber)?.intValue == 1 }
    }
}

@MainActor
final class R2OTAModel: ObservableObject {
    @Published var prefsBlocked = false
    @Published var busy = false
    @Published var status: String?

    func refreshPrefs() {
        prefsBlocked = R2OTAStore.prefsBlocked()
    }

    func setPrefs(_ blocked: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("OTA 偏好层", "OTA preference layer"), seconds: 30) {
                try R2OTAStore.setPrefsBlocked(blocked)
                return R2OTAStore.prefsBlocked()
            }
            busy = false
            switch result {
            case .success(let value):
                prefsBlocked = value
                status = LilaCopy.localized("偏好层已按回读结果更新。", "Preference layer updated and read back.")
            case .failure(let error):
                status = error.localizedDescription
                refreshPrefs()
            }
        }
    }
}

struct R2OTABlockView: View {
    @StateObject private var model = R2OTAModel()
    @EnvironmentObject private var gestalt: GestaltManager
    @State private var gestaltBusy = false

    private var gestaltBlocked: Bool {
        R2OTAStore.gestaltBlocked(in: gestalt.preview?.extra)
    }

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Toggle(isOn: Binding(
                    get: { model.prefsBlocked },
                    set: { model.setPrefs($0) }
                )) {
                    Text(LilaCopy.localized("阻断系统更新查询", "Block update queries"))
                }
                .disabled(model.busy)
            } header: {
                Text(LilaCopy.localized("偏好层", "Preference Layer"))
            } footer: {
                Text(LilaCopy.localized(
                    "在两个系统更新偏好域写入查询开关。恢复时写入显式开启值而不是删键，避免系统缓存把旧的关闭值刷回来。",
                    "Writes the query switch in both software-update preference domains. Restoring writes an explicit on value instead of deleting the key, so the system cache cannot flush the old off value back."))
            }

            Section {
                Toggle(isOn: Binding(
                    get: { gestaltBlocked },
                    set: { setGestalt($0) }
                )) {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(LilaCopy.localized("内部标志层", "Internal Flags Layer"))
                    }
                }
                .disabled(gestaltBusy || !gestalt.hasDocument)
            } header: {
                Text(LilaCopy.localized("设备标志层", "Device Flags Layer"))
            } footer: {
                Text(LilaCopy.localized(
                    "把设备标记为内部设备，系统改为查询内部更新目录。风险：部分系统服务行为可能异常。与内部设置单项预设共用同一写路，状态一致。改动先暂存，再点本页的「应用」写入设备。",
                    "Marks the device as internal so the system queries internal update catalogs. Risk: some system services may behave unusually. Shares the write path with the internal-settings presets, so both pages agree. Changes are staged first; use Apply on this page to write them."))
            }
            if gestalt.hasDocument {
                Button(LilaCopy.localized("应用已暂存的改动", "Apply Staged Changes")) {
                    Task { await gestalt.apply() }
                }
                .disabled(gestaltBusy || gestalt.changeCount == 0)
            } else {
                Button(LilaCopy.localized("读取设备数据", "Read Device Data")) {
                    Task { await gestalt.connectForAuroraIfNeeded(showErrorAlert: true) }
                }
            }
        }
        .navigationTitle(LilaCopy.localized("OTA 更新阻断", "OTA Update Block"))
        .task { model.refreshPrefs() }
    }

    private func setGestalt(_ blocked: Bool) {
        gestaltBusy = true
        defer { gestaltBusy = false }
        do {
            if blocked {
                for key in R2OTAStore.gestaltKeys {
                    let current = gestalt.preview?.extra[key]
                    let draft = FieldDraft(
                        originalKey: key, key: key, kind: .integer, text: "1",
                        originalValue: current)
                    try gestalt.stage(draft)
                }
            } else {
                for key in R2OTAStore.gestaltKeys { gestalt.removeField(key) }
            }
            model.status = LilaCopy.localized(
                "设备标志层已暂存，点「应用」写入并重启后生效。",
                "Device flags staged. Apply, then restart for them to take effect.")
        } catch {
            model.status = error.localizedDescription
        }
    }
}
