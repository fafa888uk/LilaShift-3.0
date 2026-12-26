// SPDX-License-Identifier: GPL-3.0-only
//
//  R2AirDrop.swift
//  Checklist 187: AirDrop "Everyone" without the 10-minute fallback.
//
//  Writes `OverrideTimeLimitEveryoneMode = true` in the sharingd
//  preference domain, which removes the 10-minute revert to
//  Contacts Only — including on China-model devices. Optionally
//  also writes `DiscoverableMode = Everyone`. Turning the tool off
//  removes only the override key; the discoverable mode is left
//  as the user last set it. Takes effect immediately, no restart
//  or respring needed, and the page copy says exactly that.

import Combine
import SwiftUI
import Foundation

enum R2AirDropStore {
    static let overrideKey = "OverrideTimeLimitEveryoneMode"
    static let discoverableKey = "DiscoverableMode"
    static let everyoneValue = "Everyone"

    static var overrideOn: Bool {
        (PlistStore.shared.value(forKey: overrideKey, domain: .sharingd) as? NSNumber)?.boolValue == true
    }
    static var discoverableEveryone: Bool {
        PlistStore.shared.value(forKey: discoverableKey, domain: .sharingd) as? String == everyoneValue
    }

    static func setOn(includeDiscoverable: Bool) throws {
        var changes: [String: Any?] = [overrideKey: NSNumber(value: true)]
        if includeDiscoverable { changes[discoverableKey] = everyoneValue }
        _ = try PlistStore.shared.write(.sharingd, changes: changes, owner: .r2Tools, log: { _ in })
        guard overrideOn else {
            throw Hotd0gError.io(LilaCopy.localized(
                "写入后回读不一致，状态未确认。", "Read-back mismatch; state not confirmed."))
        }
    }

    /// Removes only the override key (the PlistStore snapshot keeps
    /// the original value restorable from the backups page).
    static func setOff() throws {
        _ = try PlistStore.shared.write(
            .sharingd, changes: [overrideKey: nil], owner: .r2Tools, log: { _ in })
        guard !overrideOn else {
            throw Hotd0gError.io(LilaCopy.localized(
                "关闭后回读仍显示开启，状态未确认。", "Read-back still shows on after turning off."))
        }
    }
}

@MainActor
final class R2AirDropModel: ObservableObject {
    @Published var on = false
    @Published var alsoEveryone = true
    @Published var busy = false
    @Published var status: String?

    func load() {
        on = R2AirDropStore.overrideOn
        alsoEveryone = R2AirDropStore.discoverableEveryone
    }

    func setOn(_ value: Bool) {
        guard !busy else { return }
        busy = true
        let include = alsoEveryone
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("隔空投送", "AirDrop"), seconds: 30) {
                if value { try R2AirDropStore.setOn(includeDiscoverable: include) }
                else { try R2AirDropStore.setOff() }
                return R2AirDropStore.overrideOn
            }
            busy = false
            switch result {
            case .success(let state):
                on = state
                status = LilaCopy.localized("已按回读结果更新，即时生效。",
                                             "Updated and read back. Effective immediately.")
            case .failure(let error):
                status = error.localizedDescription
                load()
            }
        }
    }
}

struct R2AirDropView: View {
    @StateObject private var model = R2AirDropModel()

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Toggle(isOn: Binding(
                    get: { model.on },
                    set: { model.setOn($0) }
                )) {
                    Text(LilaCopy.localized("所有人常开", "Everyone, Always On"))
                }
                .disabled(model.busy)
                Toggle(isOn: $model.alsoEveryone) {
                    Text(LilaCopy.localized("同时设为可被所有人发现", "Also set discoverable by everyone"))
                }
                .disabled(model.busy || model.on)
            } footer: {
                Text(LilaCopy.localized(
                    "开启后隔空投送保持「所有人」超过 10 分钟也不回退，国行机型同样适用；即时生效，不需要重启或注销。关闭只移除常开键，不动可发现模式。",
                    "Keeps AirDrop on Everyone past the 10-minute fallback, including on China-model devices. Effective immediately — no restart or respring needed. Turning off removes only the always-on key and leaves the discoverable mode alone."))
            }
        }
        .navigationTitle(LilaCopy.localized("隔空投送常开", "AirDrop Always On"))
        .task { model.load() }
        .overlay { if model.busy { ProgressView() } }
    }
}
