// SPDX-License-Identifier: GPL-3.0-only
//
//  R2WatchPairing.swift
//  Cross-version Apple Watch pairing: relaxes the
//  NanoRegistry compatibility bounds so this iPhone can pair
//  a watch running a newer watchOS, or a retired / older
//  Watch model, without updating or downgrading either side.
//
//  Write set (5 keys in com.apple.NanoRegistry, nothing else):
//  - maxPairingCompatibilityVersion: raised to a user-chosen
//    target (28...99, default 37; the stock iOS 27 ceiling is
//    27) for newer-watchOS pairing.
//  - minPairingCompatibilityVersion,
//    minPairingCompatibilityVersionWithChipID and
//    minQuickSwitchCompatibilityVersion: lowered to 1, and
//    IOS_PAIRING_EOL_MIN_PAIRING_COMPATIBILITY_VERSION_CHIPIDS
//    set to the empty string (a string, never an array and
//    never a deletion) for legacy-Watch pairing.
//  Turning a switch off removes only that switch's keys. The
//  PlistStore per-key first-write snapshot keeps the true
//  originals (including "key was absent"), and Restore writes
//  exactly those back — the domain file is never replaced
//  wholesale. Every apply is verified by read-back before the
//  page reports success. Already-paired Watch data is not
//  touched. Effect: reopen the Watch app after applying; if
//  the pairing daemon has cached the old table since boot,
//  one iPhone restart is needed — the page says so, it does
//  not promise instant effect.

import Combine
import SwiftUI
import Foundation

enum R2WatchPairingStore {
    static let maxVerKey = "maxPairingCompatibilityVersion"
    static let minVerKey = "minPairingCompatibilityVersion"
    static let minChipVerKey = "minPairingCompatibilityVersionWithChipID"
    static let minQuickSwitchKey = "minQuickSwitchCompatibilityVersion"
    static let eolChipIDsKey = "IOS_PAIRING_EOL_MIN_PAIRING_COMPATIBILITY_VERSION_CHIPIDS"

    static let allKeys: Set<String> = [
        maxVerKey, minVerKey, minChipVerKey, minQuickSwitchKey, eolChipIDsKey,
    ]

    /// Stock ceiling on iOS 27: a stored max above this means
    /// the newer-watchOS unlock is on disk.
    static let stockMaxVersion = 27
    static let defaultTargetMaxVersion = 37
    static let targetMaxRange = 28...99

    struct State: Equatable {
        var activeMaxVersion: Int?
        var activeMinVersion: Int?
        var activeMinChipVersion: Int?
        var activeMinQuickSwitchVersion: Int?
        var activeEOLChipIDs: String?
        var newerOn: Bool { (activeMaxVersion ?? 0) > stockMaxVersion }
        /// Legacy pairing writes five keys as one state; it
        /// counts as on only when every one of them reads back
        /// as written. A subset is a partial record — reported
        /// as such, never as fully on.
        var legacyOn: Bool {
            activeMinVersion == 1 && activeMinChipVersion == 1
                && activeMinQuickSwitchVersion == 1 && activeEOLChipIDs == ""
        }
        var legacyPartial: Bool {
            !legacyOn && (activeMinVersion == 1 || activeMinChipVersion == 1
                || activeMinQuickSwitchVersion == 1 || activeEOLChipIDs != nil)
        }
    }

    static func loadState() -> State {
        let dict = PlistStore.shared.dictionary(for: .nanoRegistry)
        return State(
            activeMaxVersion: (dict[maxVerKey] as? NSNumber)?.intValue,
            activeMinVersion: (dict[minVerKey] as? NSNumber)?.intValue,
            activeMinChipVersion: (dict[minChipVerKey] as? NSNumber)?.intValue,
            activeMinQuickSwitchVersion: (dict[minQuickSwitchKey] as? NSNumber)?.intValue,
            activeEOLChipIDs: dict[eolChipIDsKey] as? String)
    }

    static var hasBackup: Bool { PlistStore.shared.hasBackup(.nanoRegistry) }

    /// Applies both switches in one write, then verifies every
    /// key by read-back: an intended value must read back equal,
    /// an intended removal must read back absent. Any mismatch
    /// throws, so the page never reports a state the disk does
    /// not hold.
    static func apply(newerOn: Bool, targetMax: Int, legacyOn: Bool) throws {
        // Removals go through updateValue on purpose: assigning
        // nil through the subscript of a [String: Any?] dictionary
        // deletes the entry instead of recording a removal intent.
        var changes: [String: Any?] = [:]
        if newerOn {
            changes.updateValue(NSNumber(value: targetMax), forKey: maxVerKey)
        } else {
            changes.updateValue(nil, forKey: maxVerKey)
        }
        if legacyOn {
            changes.updateValue(NSNumber(value: 1), forKey: minVerKey)
            changes.updateValue(NSNumber(value: 1), forKey: minChipVerKey)
            changes.updateValue(NSNumber(value: 1), forKey: minQuickSwitchKey)
            changes.updateValue("", forKey: eolChipIDsKey)
        } else {
            changes.updateValue(nil, forKey: minVerKey)
            changes.updateValue(nil, forKey: minChipVerKey)
            changes.updateValue(nil, forKey: minQuickSwitchKey)
            changes.updateValue(nil, forKey: eolChipIDsKey)
        }
        _ = try PlistStore.shared.write(.nanoRegistry, changes: changes,
                                        owner: .r2Tools, log: { _ in })
        // verifiedDictionary throws when the file cannot be
        // read at all, so a dead channel cannot fake a pass
        // for intended removals.
        let after = try PlistStore.shared.verifiedDictionary(for: .nanoRegistry)
        for (key, intended) in changes {
            let readBack = after[key]
            let matches: Bool
            if intended == nil && readBack == nil {
                matches = true
            } else if let want = intended as? NSNumber,
                      let got = readBack as? NSNumber {
                matches = want == got
            } else if let want = intended as? String,
                      let got = readBack as? String {
                matches = want == got
            } else {
                matches = false
            }
            guard matches else {
                throw Hotd0gError.io(LilaCopy.localized(
                    "写入后回读不一致，状态未确认。",
                    "Read-back mismatch; state not confirmed.") + " (\(key))")
            }
        }
    }

    /// Restores the per-key originals captured before the
    /// first write (keys that were absent become absent again).
    static func restoreOriginals() throws {
        _ = try PlistStore.shared.restore(.nanoRegistry, keys: allKeys,
                                           owner: .r2Tools, log: { _ in })
    }
}

@MainActor
final class R2WatchPairingModel: ObservableObject {
    @Published var unlockNewer = false
    @Published var targetMax = R2WatchPairingStore.defaultTargetMaxVersion
    @Published var unlockLegacy = false
    @Published var legacyPartial = false
    @Published var activeMaxVersion: Int?
    @Published var activeMinVersion: Int?
    @Published var hasBackup = false
    @Published var busy = false
    @Published var status: String?

    private var baselineNewer = false
    private var baselineMax = R2WatchPairingStore.defaultTargetMaxVersion
    private var baselineLegacy = false

    var isDirty: Bool {
        unlockNewer != baselineNewer
            || (unlockNewer && targetMax != baselineMax)
            || unlockLegacy != baselineLegacy
    }

    func load() {
        let state = R2WatchPairingStore.loadState()
        activeMaxVersion = state.activeMaxVersion
        activeMinVersion = state.activeMinVersion
        hasBackup = R2WatchPairingStore.hasBackup
        unlockNewer = state.newerOn
        targetMax = state.newerOn
            ? (state.activeMaxVersion ?? R2WatchPairingStore.defaultTargetMaxVersion)
            : R2WatchPairingStore.defaultTargetMaxVersion
        unlockLegacy = state.legacyOn
        legacyPartial = state.legacyPartial
        baselineNewer = unlockNewer
        baselineMax = targetMax
        baselineLegacy = unlockLegacy
    }

    func apply() {
        guard !busy, isDirty else { return }
        busy = true
        let newer = unlockNewer, target = targetMax, legacy = unlockLegacy
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("手表配对", "Watch pairing"), seconds: 30) {
                try R2WatchPairingStore.apply(newerOn: newer, targetMax: target, legacyOn: legacy)
                return R2WatchPairingStore.loadState()
            }
            busy = false
            switch result {
            case .success(let state):
                activeMaxVersion = state.activeMaxVersion
                activeMinVersion = state.activeMinVersion
                hasBackup = R2WatchPairingStore.hasBackup
                baselineNewer = unlockNewer
                baselineMax = targetMax
                baselineLegacy = unlockLegacy
                legacyPartial = state.legacyPartial
                status = LilaCopy.localized(
                    "已写入并回读确认。重新打开手表 App 尝试配对；若配对服务自开机以来已缓存旧兼容表，重启 iPhone 一次。",
                    "Written and verified by read-back. Reopen the Watch app to pair; if the pairing service has cached the old table since boot, restart your iPhone once.")
            case .failure(let error):
                status = error.localizedDescription
                load()
            }
        }
    }

    func restore() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("手表配对", "Watch pairing"), seconds: 30) {
                try R2WatchPairingStore.restoreOriginals()
                return R2WatchPairingStore.loadState()
            }
            busy = false
            switch result {
            case .success:
                load()
                status = LilaCopy.localized(
                    "原始配对设置已按备份逐键还原。若配对服务仍持有旧兼容表，重启 iPhone 一次。",
                    "Original pairing settings restored key by key from the backup. Restart your iPhone once if the pairing service still holds the old table.")
            case .failure(let error):
                status = error.localizedDescription
                load()
            }
        }
    }
}

struct R2WatchPairingView: View {
    @StateObject private var model = R2WatchPairingModel()
    @State private var confirmRestore = false

    private var overrideActive: Bool {
        (model.activeMaxVersion ?? 0) > R2WatchPairingStore.stockMaxVersion
            || model.activeMinVersion == 1
    }

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Label(overrideActive
                      ? LilaCopy.localized("跨版本配对已开启", "Cross-Version Pairing Active")
                      : LilaCopy.localized("系统默认配对限制生效中", "Stock Pairing Limits Active"),
                      systemImage: overrideActive ? "applewatch.checkmark" : "applewatch")
                    .font(.headline)
                if let maxV = model.activeMaxVersion {
                    LabeledContent(LilaCopy.localized("当前兼容上限", "Current Max Compatibility"),
                                   value: "\(maxV)")
                }
                if let minV = model.activeMinVersion {
                    LabeledContent(LilaCopy.localized("当前兼容下限", "Current Min Compatibility"),
                                   value: "\(minV)")
                }
            } header: {
                Text(LilaCopy.localized("状态", "Status"))
            }

            Section {
                Toggle(isOn: $model.unlockNewer) {
                    Text(LilaCopy.localized("用当前系统配对更高版本的新表", "Pair a newer watchOS Watch on this iOS"))
                }
                .disabled(model.busy)
                if model.unlockNewer {
                    Stepper(value: $model.targetMax,
                            in: R2WatchPairingStore.targetMaxRange) {
                        HStack {
                            Text(LilaCopy.localized("目标兼容上限", "Target Max Compatibility"))
                            Spacer()
                            Text("\(model.targetMax)")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(model.busy)
                }
            } header: {
                Text(LilaCopy.localized("更高版本手表", "Newer Watch"))
            } footer: {
                Text(LilaCopy.localized(
                    "抬高配对兼容上限（系统默认 27），不必升级 iPhone 即可配对运行更高版本 watchOS 的手表。",
                    "Raises the pairing compatibility ceiling (stock default 27) so a Watch on a newer watchOS can pair without updating this iPhone."))
            }

            Section {
                Toggle(isOn: $model.unlockLegacy) {
                    Text(LilaCopy.localized("配对停更 / 老款手表", "Pair a retired / older Watch"))
                }
                .disabled(model.busy)
                if model.legacyPartial {
                    Text(LilaCopy.localized(
                        "记录不完整：磁盘上的老款配对键只有一部分符合，当前按未完全开启处理；打开开关并保存可写齐，或关闭并保存可清干净。",
                        "Incomplete record: only some of the legacy pairing keys on disk match, so this is treated as not fully on. Turn it on and save to complete the set, or off and save to clear it."))
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text(LilaCopy.localized("老款手表", "Older Watch"))
            } footer: {
                Text(LilaCopy.localized(
                    "把配对兼容下限降到 1 并清空退役芯片拦截名单。已配对的手表数据不受影响。跨代差距过大时，个别新手表盘或同步功能仍可能受限。",
                    "Lowers the pairing compatibility floor to 1 and clears the retired-chip blocklist. Already-paired Watch data is preserved. Across very distant generations, some newer watch faces or sync features may still be limited."))
            }

            if model.hasBackup {
                Section {
                    Button(role: .destructive) { confirmRestore = true } label: {
                        Label(LilaCopy.localized("还原原始配对设置", "Restore original pairing settings"),
                              systemImage: "arrow.uturn.backward")
                    }
                    .disabled(model.busy)
                    .confirmationDialog(
                        LilaCopy.localized("还原原始配对设置？", "Restore original pairing settings?"),
                        isPresented: $confirmRestore, titleVisibility: .visible) {
                        Button(LilaCopy.localized("还原", "Restore"), role: .destructive) {
                            model.restore()
                        }
                        Button(LilaCopy.localized("取消", "Cancel"), role: .cancel) {}
                    }
                }
            }
        }
        .navigationTitle(LilaCopy.localized("手表跨版本配对", "Watch Cross-Version Pairing"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(LilaCopy.localized("应用", "Apply")) { model.apply() }
                    .fontWeight(.semibold)
                    .disabled(model.busy || !model.isDirty)
            }
        }
        .task { model.load() }
        .overlay { if model.busy { ProgressView() } }
    }
}
