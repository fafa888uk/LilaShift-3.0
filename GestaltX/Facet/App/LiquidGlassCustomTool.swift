// SPDX-License-Identifier: GPL-3.0-only
//
//  LiquidGlassCustomTool.swift
//  液态玻璃定制 (system-level Liquid Glass customization).
//
//  Independent implementation over LilaShift's existing write
//  channel: every switch is a boolean key in the global
//  preference domain (.GlobalPreferences.plist), written through
//  PlistStore via the hotd0g / blobswap access channel — the same
//  path the SpringBoard tweaks page uses for its global-domain
//  keys. On iOS before 27 the SB-prefixed keys are mirrored into
//  the springboard domain as well; from iOS 27 that file is not
//  writable from a sandboxed app, so only the global domain is
//  written (these glass keys are bound against the global domain,
//  unlike the springboard-domain keys hidden on that page).
//
//  Key names were cross-checked 2026-12-21 against the public
//  Facet Liquid Glass tool (huami1314, GPL-3.0) and Nugget's
//  liquid-glass tweak list; only the key facts were borrowed, the
//  catalog / planner / model / preview below are LilaShift's own.
//  Writing a key is not proof the system honors it on a given
//  build: the page says so, verifies every write by reading the
//  file back, and keeps the pre-write original of every key so
//  turning a switch off (or resetting all) restores exactly what
//  was there before LilaShift first wrote it.
//

import Combine
import Foundation
import SwiftUI

// MARK: - Catalog

enum GlassCustomGroup: String, CaseIterable, Sendable {
    case rim
    case surface
    case apps

    var title: String {
        switch self {
        case .rim:
            return LilaCopy.localized("分区去亮边与黑影", "Rim Highlights & Shadows")
        case .surface:
            return LilaCopy.localized("系统玻璃表面", "System Glass Surfaces")
        case .apps:
            return LilaCopy.localized("应用强开液态玻璃", "Force Liquid Glass in Apps")
        }
    }
}

struct GlassCustomSwitch: Identifiable, Equatable, Sendable {
    let id: String
    /// Preference key in the global domain; "on" writes `true`.
    let key: String
    /// Extra keys written with the same value as `key`.
    let companionKeys: [String]
    let group: GlassCustomGroup
    let titleZH: String
    let titleEN: String
    let detailZH: String
    let detailEN: String
    var warningZH: String? = nil
    var warningEN: String? = nil
    /// Turning this on needs an explicit confirmation on apply.
    var dangerous: Bool = false

    var title: String { LilaCopy.localized(titleZH, titleEN) }
    var detail: String { LilaCopy.localized(detailZH, detailEN) }
    var warning: String? {
        guard let warningZH, let warningEN else { return nil }
        return LilaCopy.localized(warningZH, warningEN)
    }
    var allKeys: [String] { [key] + companionKeys }
}

enum GlassCustomCatalog {
    /// Floating-content specular highlight opacity (0...1).
    static let highlightOpacityKey =
        "UISolariumFloatingContentViewSpecularHighlightOpacity"
    /// Floating-content unfocused border opacity (0...1).
    static let borderOpacityKey =
        "UISolariumFloatingContentViewUnfocusedBorderOpacity"

    static let switches: [GlassCustomSwitch] = [
        // 分区去亮边与黑影
        GlassCustomSwitch(
            id: "dockSpecular", key: "SBDisableDockSpecular",
            companionKeys: [], group: .rim,
            titleZH: "Dock 去亮边", titleEN: "Remove Dock Rim Highlight",
            detailZH: "只去掉桌面 Dock 的高光亮边，保留玻璃折射与半透明底。",
            detailEN: "Strips the bright specular rim on the Dock, keeping its glass refraction."),
        GlassCustomSwitch(
            id: "folderSpecular", key: "SBDisableFolderSpecular",
            companionKeys: [], group: .rim,
            titleZH: "文件夹去亮边", titleEN: "Remove Folder Rim Highlight",
            detailZH: "只去掉桌面文件夹的高光亮边，保留玻璃模糊底。",
            detailEN: "Strips the specular rim on Home Screen folders, keeping the glass blur."),
        GlassCustomSwitch(
            id: "widgetSpecular", key: "SBDisableWidgetSpecular",
            companionKeys: [], group: .rim,
            titleZH: "小组件去亮边", titleEN: "Remove Widget Rim Highlight",
            detailZH: "只去掉桌面小组件外圈的高光亮边。",
            detailEN: "Strips the specular rim around Home Screen widgets."),
        GlassCustomSwitch(
            id: "specularEverywhere", key: "SBDisableSpecularEverywhere",
            companionKeys: ["SBDisableSpecularEverywhereUsingLSSAssertion"],
            group: .rim,
            titleZH: "全局去亮边", titleEN: "Remove Rim Highlights Everywhere",
            detailZH: "去掉 SpringBoard 各玻璃表面的高光亮边（含 Dock、文件夹、小组件）。",
            detailEN: "Suppresses specular rim highlights across SpringBoard glass surfaces."),
        GlassCustomSwitch(
            id: "clearGlassShadows", key: "SBExcludeAllClearGlassShadows",
            companionKeys: [], group: .rim,
            titleZH: "去玻璃底层黑影", titleEN: "Remove Clear Glass Drop Shadows",
            detailZH: "去掉透明玻璃元素底下的深色投影。",
            detailEN: "Removes the dark drop shadows behind clear glass elements."),
        GlassCustomSwitch(
            id: "searchShadowOff", key: "SBExcludeSearchShadow",
            companionKeys: [], group: .rim,
            titleZH: "去搜索栏阴影", titleEN: "Remove Search Field Shadow",
            detailZH: "去掉主屏幕搜索入口底下的投影。",
            detailEN: "Removes the shadow under the Home Screen search entry."),
        // 系统玻璃表面
        GlassCustomSwitch(
            id: "dockGlassOff", key: "SBDisableGlassDock",
            companionKeys: [], group: .surface,
            titleZH: "关 Dock 液态玻璃", titleEN: "Disable Liquid Glass Dock",
            detailZH: "Dock 回到经典毛玻璃底，不再用液态玻璃材质。",
            detailEN: "Reverts the Dock to the classic frosted bar instead of Liquid Glass."),
        GlassCustomSwitch(
            id: "flatIcons", key: "SBUseFlatIconsEverywhere",
            companionKeys: [], group: .surface,
            titleZH: "桌面全局关玻璃（平面图标）",
            titleEN: "Flat Home Screen Icons Everywhere",
            detailZH: "去掉桌面应用图标的分层玻璃光泽，图标变平面。",
            detailEN: "Disables the layered glass sheen on Home Screen app icons."),
        GlassCustomSwitch(
            id: "lockScreenGlassOff", key: "SBDisallowGlassLockScreen",
            companionKeys: [], group: .surface,
            titleZH: "锁屏关玻璃", titleEN: "Disable Glass on Lock Screen",
            detailZH: "锁屏控件不再用液态玻璃样式。",
            detailEN: "Turns off Liquid Glass styling across Lock Screen controls."),
        GlassCustomSwitch(
            id: "fallbackGray", key: "UISolariumForceFallback",
            companionKeys: ["SolariumForceFallback"], group: .surface,
            titleZH: "半透明灰底回退材质",
            titleEN: "Frosted Gray Fallback Material",
            detailZH: "液态玻璃表面换成半透明灰底回退材质，不再折射。iOS 27 上可能已被系统忽略，以真机为准。",
            detailEN: "Replaces refractive glass with a translucent gray fallback. May be ignored on iOS 27; judge on device."),
        GlassCustomSwitch(
            id: "glassTimeOff", key: "SBDisallowGlassTime",
            companionKeys: [], group: .surface,
            titleZH: "锁屏时钟关玻璃", titleEN: "Disable Glass on Lock Screen Clock",
            detailZH: "锁屏大时钟不再用液态玻璃材质（并集补项）。",
            detailEN: "The Lock Screen clock stops using Liquid Glass material (union addition)."),
        GlassCustomSwitch(
            id: "glassButtonsOff", key: "SBDisallowGlassButtons",
            companionKeys: [], group: .surface,
            titleZH: "系统按钮关玻璃", titleEN: "Disable Glass on System Buttons",
            detailZH: "系统按钮回到非玻璃外观（并集补项）。",
            detailEN: "System buttons revert to the non-glass look (union addition)."),
        GlassCustomSwitch(
            id: "solariumHDR", key: "SolariumAllowHDR",
            companionKeys: [], group: .surface,
            titleZH: "玻璃表面允许 HDR", titleEN: "Allow HDR on Glass Surfaces",
            detailZH: "允许液态玻璃表面走 HDR 呈现（并集补项；老系统可能忽略）。",
            detailEN: "Allows HDR presentation on Liquid Glass surfaces (union addition; may be ignored on older builds)."),
        GlassCustomSwitch(
            id: "aquaDuck", key: "SupportsAquaDuck",
            companionKeys: [], group: .surface,
            titleZH: "宣告支持 AquaDuck", titleEN: "Declare AquaDuck Support",
            detailZH: "写入 SupportsAquaDuck 能力键（并集补项；能力键不等于硬件真实支持，以真机为准）。",
            detailEN: "Writes the SupportsAquaDuck capability key (union addition; a capability key is not proof of hardware support — judge on device)."),
        GlassCustomSwitch(
            id: "disableSolarium", key: "DisableSolarium",
            companionKeys: [], group: .surface,
            titleZH: "全局关闭 Solarium 玻璃",
            titleEN: "Disable Solarium Glass Globally",
            detailZH: "写 DisableSolarium 总开关，范围比 SwiftUI 单项更广（并集补项）。",
            detailEN: "Writes the master DisableSolarium switch, broader than the SwiftUI-only item (union addition).",
            warningZH: "警告：全局关玻璃后部分界面可能排版异常；出问题回本页关掉并重启恢复，原值已备份。",
            warningEN: "Warning: disabling glass globally can cause layout glitches; turn it off here and reboot to recover — originals are backed up.",
            dangerous: true),
        GlassCustomSwitch(
            id: "disableSwiftUI", key: "com.apple.SwiftUI.DisableSolarium",
            companionKeys: [], group: .surface,
            titleZH: "全局关闭 SwiftUI 液态玻璃",
            titleEN: "Disable SwiftUI Liquid Glass Globally",
            detailZH: "SwiftUI 控件回到非玻璃外观。只影响 SwiftUI 表面，不等于系统全部去玻璃。",
            detailEN: "Reverts SwiftUI controls to the non-glass look. SwiftUI surfaces only.",
            warningZH: "警告：iOS 27 起全局关闭后，控制中心可能出现排版异常（图标与背景糊在一起）。出问题在本页关掉并重启恢复。",
            warningEN: "Warning: on iOS 27+, disabling this globally can cause Control Center layout glitches. Turn it off here and reboot to recover.",
            dangerous: true),
        // 应用强开
        GlassCustomSwitch(
            id: "ignoreLinkedOn",
            key: "com.apple.SwiftUI.IgnoreSolariumLinkedOnCheck",
            companionKeys: [], group: .apps,
            titleZH: "强制老 App 启用液态玻璃",
            titleEN: "Force Liquid Glass on Older Apps",
            detailZH: "跳过 SDK 版本检查，老 SDK 构建的应用也给液态玻璃栏与控件。个别应用可能排版异常。",
            detailEN: "Skips the SDK linked-on check so older-SDK apps still get glass bars and controls. Some apps may mislayout."),
        GlassCustomSwitch(
            id: "ignoreOptOut", key: "com.apple.SwiftUI.IgnoreSolariumOptOut",
            companionKeys: [], group: .apps,
            titleZH: "无视开发者禁用强开",
            titleEN: "Override Developer Liquid Glass Opt-Out",
            detailZH: "开发者在 Info.plist 里禁用液态玻璃的应用也强开。个别应用可能排版异常。",
            detailEN: "Forces Liquid Glass even in apps whose developers opted out in Info.plist. Some apps may mislayout."),
        GlassCustomSwitch(
            id: "ignoreHardware",
            key: "com.apple.SwiftUI.IgnoreSolariumHardwareCheck",
            companionKeys: [], group: .apps,
            titleZH: "忽略硬件限制检查",
            titleEN: "Ignore Liquid Glass Hardware Check",
            detailZH: "绕过设备能力门控，低性能机型也走完整玻璃渲染，可能更耗电或掉帧。",
            detailEN: "Bypasses device capability gating; full glass rendering on weaker hardware may cost battery or frames."),
    ]

    static func switches(in group: GlassCustomGroup) -> [GlassCustomSwitch] {
        switches.filter { $0.group == group }
    }

    /// Every preference key this page can write, companions and
    /// the two opacity sliders included.
    static var allKeys: [String] {
        switches.flatMap(\.allKeys) + [highlightOpacityKey, borderOpacityKey]
    }
}

// MARK: - Pure state + write planning (unit-tested, no device)

/// A value this page writes. `nil` in a change set means remove
/// the key (or restore an originally-absent key).
enum GlassCustomValue: Equatable, Sendable {
    case bool(Bool)
    case number(Double)

    var plistValue: Any {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value
        }
    }

    /// Matches a value read back from a plist dictionary. Booleans
    /// bridge through NSNumber, so a stored `true` also reads as
    /// the number 1; numbers compare with slider precision.
    func matches(_ stored: Any?) -> Bool {
        guard let stored else { return false }
        switch self {
        case .bool(let expected):
            return (stored as? NSNumber)?.boolValue == expected
        case .number(let expected):
            guard let actual = (stored as? NSNumber)?.doubleValue else {
                return false
            }
            return abs(actual - expected) < 0.001
        }
    }
}

struct GlassCustomState: Equatable, Sendable {
    var toggles: [String: Bool] = [:]
    var customHighlight = false
    var highlightOpacity = 0.10
    var customBorder = false
    var borderOpacity = 0.05

    static func reading(from dict: [String: Any]) -> GlassCustomState {
        var state = GlassCustomState()
        for item in GlassCustomCatalog.switches {
            state.toggles[item.id] =
                (dict[item.key] as? NSNumber)?.boolValue == true
        }
        if let value = (dict[GlassCustomCatalog.highlightOpacityKey]
            as? NSNumber)?.doubleValue {
            state.customHighlight = true
            state.highlightOpacity = clamped(value)
        }
        if let value = (dict[GlassCustomCatalog.borderOpacityKey]
            as? NSNumber)?.doubleValue {
            state.customBorder = true
            state.borderOpacity = clamped(value)
        }
        return state
    }

    static func clamped(_ value: Double) -> Double {
        min(1, max(0, (value * 100).rounded() / 100))
    }
}

/// Original values captured before the first write, per domain.
/// A present entry with `nil` value means originally absent; a
/// missing entry means never backed up (reset must leave it alone).
typealias GlassCustomOriginals = [String: GlassCustomValue?]

enum GlassCustomPlanner {
    /// Change set for one domain. Keys are preference keys; a
    /// `nil` value removes the key.
    typealias ChangeSet = [String: GlassCustomValue?]

    /// Plans the writes that move `baseline` to `desired`.
    /// Turning a switch off restores its backed-up original when
    /// one is known, otherwise removes the key. Only changed
    /// switches produce writes. SB-prefixed keys are mirrored to
    /// the springboard domain only when `mirrorSpringBoard` (the
    /// pre-iOS-27 case); slider keys never mirror.
    static func plan(
        from baseline: GlassCustomState,
        to desired: GlassCustomState,
        globalOriginals: GlassCustomOriginals,
        springBoardOriginals: GlassCustomOriginals,
        mirrorSpringBoard: Bool
    ) -> (global: ChangeSet, springBoard: ChangeSet) {
        var global: ChangeSet = [:]
        var springBoard: ChangeSet = [:]

        func restored(_ key: String,
                      in originals: GlassCustomOriginals) -> GlassCustomValue? {
            // Outer nil = no backup known; inner nil = absent.
            guard let entry = originals[key] else { return nil }
            return entry
        }

        for item in GlassCustomCatalog.switches
        where (desired.toggles[item.id] ?? false)
            != (baseline.toggles[item.id] ?? false) {
            let isOn = desired.toggles[item.id] == true
            for key in item.allKeys {
                global.updateValue(
                    isOn ? .bool(true) : restored(key, in: globalOriginals),
                    forKey: key)
                if mirrorSpringBoard, key.hasPrefix("SB") {
                    springBoard.updateValue(
                        isOn ? .bool(true)
                            : restored(key, in: springBoardOriginals),
                        forKey: key)
                }
            }
        }

        func slider(key: String, wasCustom: Bool, wasValue: Double,
                    isCustom: Bool, value: Double) {
            let changed = wasCustom != isCustom
                || (isCustom
                    && abs(GlassCustomState.clamped(value)
                           - GlassCustomState.clamped(wasValue)) > 0.001)
            guard changed else { return }
            global.updateValue(
                isCustom
                    ? .number(GlassCustomState.clamped(value))
                    : restored(key, in: globalOriginals),
                forKey: key)
        }
        slider(key: GlassCustomCatalog.highlightOpacityKey,
               wasCustom: baseline.customHighlight,
               wasValue: baseline.highlightOpacity,
               isCustom: desired.customHighlight,
               value: desired.highlightOpacity)
        slider(key: GlassCustomCatalog.borderOpacityKey,
               wasCustom: baseline.customBorder,
               wasValue: baseline.borderOpacity,
               isCustom: desired.customBorder,
               value: desired.borderOpacity)

        return (global, springBoard)
    }

    /// Reset only keys with a first-write record in this exact domain.
    /// Filtering preserves a stored nil but never manufactures a removal.
    static func resetPlan(
        globalOriginals: GlassCustomOriginals,
        springBoardOriginals: GlassCustomOriginals,
        mirrorSpringBoard: Bool
    ) -> (global: ChangeSet, springBoard: ChangeSet) {
        let owned = Set(GlassCustomCatalog.allKeys)
        let global = globalOriginals.filter { owned.contains($0.key) }
        let springBoard = springBoardOriginals.filter {
            mirrorSpringBoard && $0.key.hasPrefix("SB") && owned.contains($0.key)
        }
        return (global, springBoard)
    }

    /// Keys whose read-back value does not match the plan.
    static func mismatches(_ changes: ChangeSet,
                           in dict: [String: Any]) -> [String] {
        changes.compactMap { key, expected in
            if let expected {
                return expected.matches(dict[key]) ? nil : key
            }
            return dict[key] == nil ? nil : key
        }.sorted()
    }

    static func plistChanges(_ changes: ChangeSet) -> [String: Any?] {
        changes.mapValues { $0?.plistValue }
    }
}

// MARK: - Model

@MainActor
final class GlassCustomModel: ObservableObject {
    @Published var state = GlassCustomState()
    @Published var loaded = false
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var loadError: String?
    @Published var backupDate: Date?

    private var baseline = GlassCustomState()
    private var globalOriginals: GlassCustomOriginals = [:]
    private var springBoardOriginals: GlassCustomOriginals = [:]

    var accessMethod: String { PlistStore.shared.accessMethod }
    var isDirty: Bool { state != baseline }

    /// True when applying would newly enable a dangerous switch.
    var enablesDangerousSwitch: Bool {
        GlassCustomCatalog.switches.contains {
            $0.dangerous
                && state.toggles[$0.id] == true
                && baseline.toggles[$0.id] != true
        }
    }

    var hasBackup: Bool {
        loaded && (!globalOriginals.isEmpty || !springBoardOriginals.isEmpty)
    }

    nonisolated private static func originals(
        _ store: PlistStore, _ domain: PlistDomain
    ) throws -> GlassCustomOriginals {
        var result: GlassCustomOriginals = [:]
        let keys = Set(GlassCustomCatalog.allKeys.filter {
            domain != .springboard || $0.hasPrefix("SB")
        })
        let saved = try store.originalValues(for: domain, keys: keys, owner: .glass)
        for (key, values) in saved {
            if let first = values.first {
                if let number = first as? NSNumber {
                    // Slider keys hold numbers; switches hold bools.
                    let isSlider = key == GlassCustomCatalog.highlightOpacityKey
                        || key == GlassCustomCatalog.borderOpacityKey
                    result.updateValue(
                        isSlider ? .number(number.doubleValue)
                                 : .bool(number.boolValue),
                        forKey: key)
                } else {
                    // An unrecognized original value is not an absent key.
                    throw CocoaError(.fileReadCorruptFile)
                }
            } else {
                result.updateValue(nil, forKey: key)
            }
        }
        return result
    }

    func load() async {
        let store = PlistStore.shared
        let mirror = SBCatalog.springboardDomainWritable
        loaded = false
        loadError = nil
        do {
            // Deadline (60000017): the load reads two preference
            // domains through the channel; a stall becomes a
            // load error on the page instead of an endless wait.
            let snapshot = try await WorkDeadline.run(
                stage: LilaCopy.localized("读取液态玻璃设置", "Loading Liquid Glass settings"),
                seconds: 30) {
                () throws -> (GlassCustomState, GlassCustomOriginals, GlassCustomOriginals, Date?) in
                let global = try Self.originals(store, .globalPreferences)
                let spring: GlassCustomOriginals
                if mirror {
                    spring = try Self.originals(store, .springboard)
                } else {
                    spring = [:]
                }
                let dates: [Date?] = [
                    global.isEmpty ? nil : store.backupDate(.globalPreferences),
                    spring.isEmpty ? nil : store.backupDate(.springboard),
                ]
                let dict = store.dictionary(for: .globalPreferences)
                return (GlassCustomState.reading(from: dict), global, spring, dates.compactMap { $0 }.max())
            }.get()
            state = snapshot.0
            baseline = snapshot.0
            globalOriginals = snapshot.1
            springBoardOriginals = snapshot.2
            backupDate = snapshot.3
            loaded = true
        } catch {
            globalOriginals = [:]
            springBoardOriginals = [:]
            backupDate = nil
            loadError = error.localizedDescription
        }
    }

    func apply() async {
        guard loaded else { return }
        let plan = GlassCustomPlanner.plan(
            from: baseline, to: state,
            globalOriginals: globalOriginals,
            springBoardOriginals: springBoardOriginals,
            mirrorSpringBoard: SBCatalog.springboardDomainWritable)
        await write(plan, resetting: false)
    }

    func resetAll() async {
        guard hasBackup else { return }
        let plan = GlassCustomPlanner.resetPlan(
            globalOriginals: globalOriginals,
            springBoardOriginals: springBoardOriginals,
            mirrorSpringBoard: SBCatalog.springboardDomainWritable)
        await write(plan, resetting: true)
    }

    private func write(
        _ plan: (global: GlassCustomPlanner.ChangeSet,
                 springBoard: GlassCustomPlanner.ChangeSet),
        resetting: Bool
    ) async {
        guard !busy, !plan.global.isEmpty || !plan.springBoard.isEmpty else { return }
        busy = true
        busyTitle = resetting
            ? LilaCopy.localized("正在重置…", "Resetting…")
            : LilaCopy.localized("正在应用…", "Applying…")
        log = []
        let collector = LineCollector(tag: "glasscustom")
        let store = PlistStore.shared

        let result: Result<Void, Error> = await WorkDeadline.runResult(
            stage: busyTitle, seconds: 60
        ) {
            do {
                func commit(_ changes: GlassCustomPlanner.ChangeSet, in domain: PlistDomain) throws {
                    guard !changes.isEmpty else { return }
                    func verify(_ dict: [String: Any]) throws {
                        let bad = GlassCustomPlanner.mismatches(changes, in: dict)
                        guard bad.isEmpty else {
                            throw PlistStoreError.io("read-back mismatch: " + bad.joined(separator: ", "))
                        }
                    }
                    if resetting {
                        // Restore the stored values, never take a new snapshot on reset.
                        guard try store.restore(domain, keys: Set(changes.keys), owner: .glass,
                                                requireAll: true, verify: verify, log: { collector.add($0) }) else {
                            throw PlistStoreError.io(LilaCopy.localized(
                                "备份已变化，请重新读取。", "Backup changed; reload the page."))
                        }
                    } else {
                        try store.write(domain, changes: GlassCustomPlanner.plistChanges(changes),
                                        owner: .glass, log: { collector.add($0) })
                        try verify(store.verifiedDictionary(for: domain))
                    }
                }
                try commit(plan.global, in: .globalPreferences)
                try commit(plan.springBoard, in: .springboard)
                collector.add("[glasscustom] read-back verified")
                return .success(())
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }

        busy = false
        log = collector.snapshot
        // Only reload from disk on success. On failure the
        // staged switches stay as the user set them (baseline
        // untouched, page still dirty) so they can retry;
        // reloading would read an empty dictionary whenever
        // the grant itself failed and wipe the page to all-off.
        if case .success = result { await load() }
        switch result {
        case .success:
            alertMessage = resetting
                ? LilaCopy.localized(
                    "已重置全部液态玻璃定制并回读确认。直写磁盘后请立即整机重启（不要只刷新 SpringBoard，cfprefsd 可能忽略或覆盖直写），重启后看桌面、Dock 与各应用是否恢复默认。",
                    "All Liquid Glass customization reset and read-back verified. Reboot immediately (not just a respring — cfprefsd may ignore or overwrite disk writes), then check the Home Screen, Dock and apps.")
                : LilaCopy.localized(
                    "已写入并回读确认。直写磁盘后请立即整机重启（不要只刷新 SpringBoard，cfprefsd 可能忽略或覆盖直写）；重启后逐项看桌面、Dock、文件夹、小组件与应用内是否生效，写入不等于系统一定采纳。",
                    "Written and read-back verified. Reboot immediately (not just a respring — cfprefsd may ignore or overwrite disk writes); after reboot check the Home Screen, Dock, folders, widgets and apps item by item. Written does not guarantee the system honors every key.")
        case .failure(let error):
            alertMessage = LilaCopy.localized("失败：", "Failed: ")
                + error.localizedDescription
        }
    }
}

// MARK: - View

private func glassText(_ chinese: String, _ english: String) -> String {
    LilaCopy.localized(chinese, english)
}

struct LiquidGlassCustomView: View {
    @StateObject private var model = GlassCustomModel()
    @State private var confirmsReset = false
    @State private var confirmsDangerousApply = false

    var body: some View {
        List {
            Section {
                Text(glassText(
                    "系统级液态玻璃定制（需要 令牌通道）：开关写全局偏好域，改动先攒在本页，点「应用改动」才写入；每项写入前自动备份原值，写后回读确认，关掉或「重置全部」恢复原值。应用后须立即整机重启生效。个别键在部分机型/系统版本上可能被系统忽略，页面不假装已生效，以重启后真机为准。这与「应用液态玻璃」不同：那页改的是微信等应用自己的实验开关。",
                    "System-level Liquid Glass customization (needs the token channel): switches write the global preference domain. Changes stage here until Apply; originals are backed up before writing, verified by read-back, and restored when you turn a switch off or reset all. Reboot immediately after applying. Some keys may be ignored on some models/OS versions — this page never claims an effect the device has not shown. Different from App Liquid Glass, which flips each app's own experiment switch."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Section(glassText("实时效果预览（示意）", "Live Preview (illustration)")) {
                GlassCustomPreview(state: model.state)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("glassCustom.preview")
                Text(glassText(
                    "预览只示意本页开关的方向（亮边、黑影、灰底、Dock），不是系统实际渲染结果。",
                    "The preview only illustrates the direction of these switches; it is not the system's actual rendering."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(glassText("状态", "Status")) {
                LabeledContent(glassText("通道", "Channel"),
                               value: model.accessMethod)
                LabeledContent(
                    glassText("未应用改动", "Unapplied changes"),
                    value: model.isDirty
                        ? glassText("有，待应用", "Yes, pending apply")
                        : glassText("无", "None"))
                if let error = model.loadError {
                    Text(error).foregroundStyle(.red)
                    Button(glassText("重新读取", "Reload")) { Task { await model.load() } }
                } else if model.hasBackup {
                    LabeledContent(
                        glassText("原值备份", "Original-value backup"),
                        value: model.backupDate.map {
                            $0.formatted(date: .abbreviated, time: .shortened)
                        } ?? glassText("已备份", "Backed up"))
                } else {
                    LabeledContent(
                        glassText("原值备份", "Original-value backup"),
                        value: glassText("暂无（首次应用前自动备份）",
                                         "None yet (created before first apply)"))
                }
                if model.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(model.busyTitle)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if !model.loaded && model.loadError == nil {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(glassText("正在读取当前偏好…",
                                       "Reading current preferences…"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(GlassCustomGroup.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(GlassCustomCatalog.switches(in: group)) { item in
                        switchRow(item)
                    }
                }
            }

            Section(glassText("精细调节", "Fine-Tuning")) {
                Toggle(glassText("自定义浮层高光强度",
                                 "Custom Highlight Intensity"),
                       isOn: $model.state.customHighlight)
                    .disabled(model.busy || !model.loaded)
                    .accessibilityIdentifier("glassCustom.toggle.highlight")
                if model.state.customHighlight {
                    GlassSliderRow(
                        title: glassText("浮层高光不透明度",
                                         "Specular highlight opacity"),
                        value: $model.state.highlightOpacity, step: 0.02,
                        disabled: model.busy || !model.loaded)
                }
                Toggle(glassText("自定义未聚焦边框透明度",
                                 "Custom Unfocused Border Opacity"),
                       isOn: $model.state.customBorder)
                    .disabled(model.busy || !model.loaded)
                    .accessibilityIdentifier("glassCustom.toggle.border")
                if model.state.customBorder {
                    GlassSliderRow(
                        title: glassText("未聚焦边框不透明度",
                                         "Unfocused border opacity"),
                        value: $model.state.borderOpacity, step: 0.01,
                        disabled: model.busy || !model.loaded)
                }
                Text(glassText(
                    "关掉自定义即恢复写入前的原值（原本没写过则删键回系统默认）。",
                    "Turning a custom value off restores the pre-write original, or removes the key back to the system default."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    if model.enablesDangerousSwitch {
                        confirmsDangerousApply = true
                    } else {
                        Task { await model.apply() }
                    }
                } label: {
                    Label(glassText("应用改动", "Apply Changes"),
                          systemImage: "checkmark.circle")
                }
                .disabled(model.busy || !model.loaded || !model.isDirty)
                .accessibilityIdentifier("glassCustom.apply")
                Button(role: .destructive) {
                    confirmsReset = true
                } label: {
                    Label(glassText("重置全部", "Reset All"),
                          systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || !model.hasBackup)
                .accessibilityIdentifier("glassCustom.reset")
                Text(glassText(
                    "重置全部只恢复本页的键到写入前原值，不动其他工具的偏好。重置后同样立即整机重启。",
                    "Reset all restores only this page's keys to their pre-write originals; other tools' preferences are untouched. Reboot immediately afterwards."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !model.log.isEmpty {
                Section(glassText("日志", "Log")) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) {
                        _, line in
                        Text(line)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(glassText("液态玻璃定制", "Liquid Glass Customization"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .confirmationDialog(
            glassText("重置全部液态玻璃定制？", "Reset all Liquid Glass customization?"),
            isPresented: $confirmsReset, titleVisibility: .visible
        ) {
            Button(glassText("确认重置", "Reset"), role: .destructive) {
                Task { await model.resetAll() }
            }
            Button(glassText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(glassText(
                "只还原本页有备份的开关与滑杆，未备份的值保持不变。未应用的改动一并丢弃。之后立即整机重启。",
                "Only backed-up switches and sliders are restored; untracked values stay unchanged; unapplied changes are discarded. Reboot immediately afterwards."))
        }
        .confirmationDialog(
            glassText("全局关闭 SwiftUI 液态玻璃？",
                      "Disable SwiftUI Liquid Glass globally?"),
            isPresented: $confirmsDangerousApply, titleVisibility: .visible
        ) {
            Button(glassText("仍然应用", "Apply Anyway"), role: .destructive) {
                Task { await model.apply() }
            }
            Button(glassText("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(glassText(
                "iOS 27 起全局关闭后控制中心可能排版异常。出问题回本页关掉、应用并重启即可恢复，原值已备份。",
                "On iOS 27+ this can cause Control Center layout glitches. If that happens, turn it off here, apply and reboot; originals are backed up."))
        }
        .alert(glassText("紫序", "LilaShift"), isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(glassText("好", "OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    @ViewBuilder
    private func switchRow(_ item: GlassCustomSwitch) -> some View {
        Toggle(isOn: Binding(
            get: { model.state.toggles[item.id] ?? false },
            set: { model.state.toggles[item.id] = $0 }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let warning = item.warning {
                    Text(warning)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Text(item.allKeys.joined(separator: " + "))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
            }
        }
        .disabled(model.busy || !model.loaded)
        .accessibilityIdentifier("glassCustom.toggle.\(item.id)")
    }

}

/// One fine-tuning slider that commits on release
/// (PERF-AUDIT P2-4): while dragging, only this row's local
/// draft moves — the model (and with it the heavy preview card)
/// is republished once, when the drag ends, instead of on
/// every tick of the drag.
private struct GlassSliderRow: View {
    let title: String
    @Binding var value: Double
    let step: Double
    let disabled: Bool
    @State private var draft: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.2f", draft ?? value))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { draft ?? value },
                set: { draft = $0 }),
                   in: 0...1, step: step,
                   onEditingChanged: { editing in
                       if !editing, let draft {
                           value = draft
                           self.draft = nil
                       }
                   })
                .disabled(disabled)
        }
    }
}

/// Lightweight in-page illustration of the staged switches: a
/// notification-style banner and a Dock bar over a gradient.
/// Pure SwiftUI shapes, no timers, redraws only on state change.
private struct GlassCustomPreview: View {
    let state: GlassCustomState

    private var disabled: Bool { state.toggles["disableSwiftUI"] == true }
    private var fallback: Bool { state.toggles["fallbackGray"] == true }
    private var dockOff: Bool { state.toggles["dockGlassOff"] == true }
    private var rimOff: Bool {
        state.toggles["specularEverywhere"] == true
    }
    private var dockRimOff: Bool {
        rimOff || state.toggles["dockSpecular"] == true
    }
    private var shadowsOff: Bool {
        state.toggles["clearGlassShadows"] == true
    }
    private var rimOpacity: Double {
        state.customHighlight ? state.highlightOpacity : 0.38
    }
    private var borderOpacity: Double {
        state.customBorder ? state.borderOpacity : 0.12
    }

    var body: some View {
        // Visual polish pass (58000062): softer aurora backdrop
        // with a vignette, real glass layering (specular pool,
        // refraction rim, 1px inner top highlight, soft shadow),
        // token radii shared with the app's other glass cards.
        // State-driven behavior is unchanged — the switches still
        // kill the rim, the shadows, the dock glass or the whole
        // material exactly as before.
        VStack(spacing: LilaSpacing.medium) {
            HStack(spacing: LilaSpacing.medium) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background {
                        let tile = RoundedRectangle(cornerRadius: 12,
                                                    style: .continuous)
                        tile.fill(LinearGradient(
                                colors: [Color(red: 0.36, green: 0.46, blue: 0.86),
                                         Color(red: 0.55, green: 0.38, blue: 0.80)],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(tile.fill(LinearGradient(
                                colors: [.white.opacity(0.28), .white.opacity(0)],
                                startPoint: .top, endPoint: .center)))
                            .overlay(tile.strokeBorder(.white.opacity(0.35),
                                                       lineWidth: 1))
                    }
                    .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(glassText("液态玻璃预览", "Liquid Glass Preview"))
                        .font(.subheadline.weight(.semibold))
                        .tracking(0.3)
                    Text(glassText("横幅与 Dock 示意", "Banner and Dock illustration"))
                        .font(.caption)
                        .opacity(0.72)
                }
                Spacer(minLength: 0)
            }
            .padding(LilaSpacing.medium)
            .background { surface(cornerRadius: 20, rim: rimOff) }
            .shadow(color: .black.opacity(shadowsOff ? 0 : 0.16),
                    radius: 12, y: 5)

            HStack(spacing: 16) {
                ForEach(["phone.fill", "safari.fill",
                         "message.fill", "music.note"], id: \.self) { icon in
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.20), radius: 3, y: 1.5)
                        .frame(width: 38, height: 38)
                        .background {
                            let tile = RoundedRectangle(cornerRadius: 12,
                                                        style: .continuous)
                            tile.fill(.white.opacity(0.16))
                                .overlay(tile.fill(LinearGradient(
                                    colors: [.white.opacity(0.20), .white.opacity(0)],
                                    startPoint: .top, endPoint: .center)))
                                .overlay(tile.strokeBorder(.white.opacity(0.22),
                                                           lineWidth: 1))
                        }
                }
            }
            .padding(.horizontal, LilaSpacing.large)
            .padding(.vertical, LilaSpacing.small)
            .frame(maxWidth: .infinity)
            .background { surface(cornerRadius: LilaSpacing.tileRadius,
                                  rim: dockRimOff, dock: true) }
            .shadow(color: .black.opacity(shadowsOff ? 0 : 0.16),
                    radius: 12, y: 5)
        }
        .foregroundStyle(.white)
        .padding(LilaSpacing.large)
        .background {
            ZStack {
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.32, green: 0.40, blue: 0.78),
                              location: 0),
                        .init(color: Color(red: 0.47, green: 0.36, blue: 0.74),
                              location: 0.38),
                        .init(color: Color(red: 0.70, green: 0.40, blue: 0.64),
                              location: 0.72),
                        .init(color: Color(red: 0.88, green: 0.58, blue: 0.45),
                              location: 1),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                // Vignette: edges fall off a touch so the glass
                // surfaces stay the brightest thing on the card.
                RadialGradient(
                    colors: [.clear, .black.opacity(0.16)],
                    center: .center, startRadius: 90, endRadius: 320)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: LilaSpacing.cardRadius,
                                    style: .continuous))
        .animation(.easeInOut(duration: 0.2), value: state)
    }

    @ViewBuilder
    private func surface(cornerRadius: CGFloat, rim: Bool,
                         dock: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius,
                                     style: .continuous)
        if fallback {
            shape.fill(Color(uiColor: .systemGray).opacity(0.88))
        } else if disabled || (dock && dockOff) {
            shape.fill(Color.white.opacity(0.18))
                .overlay(shape.strokeBorder(
                    .white.opacity(borderOpacity), lineWidth: 1))
        } else {
            shape
                // Pre-composited frost: a translucent white
                // gradient over the card's own gradient backdrop
                // reads as frosted glass without a live backdrop
                // blur. This surface used to stack
                // ultraThinMaterial under its overlays — the
                // heaviest single card in the app while dragging
                // its sliders (PERF-AUDIT P2-4). The dock capsule
                // sits thinner and clearer than the banner card.
                .fill(LinearGradient(
                    colors: [.white.opacity(dock ? 0.20 : 0.28),
                             .white.opacity(dock ? 0.08 : 0.12)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                // Base sheen: light falling off top-leading to
                // bottom-trailing.
                .overlay(shape.fill(LinearGradient(
                    colors: [.white.opacity(0.22), .white.opacity(0.05)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)))
                // Specular pool gathered at the top-left corner.
                .overlay(shape.fill(RadialGradient(
                    colors: [.white.opacity(0.30), .white.opacity(0)],
                    center: .topLeading, startRadius: 0, endRadius: 130)))
                // Refraction rim: bright where the light enters,
                // quiet along the inner edge, a softer bounce at
                // the bottom-right.
                .overlay(shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(rim ? 0 : rimOpacity * 1.5),
                            .white.opacity(borderOpacity),
                            .white.opacity(rim ? 0 : rimOpacity),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
                // 1px inner top highlight, inset one point so it
                // reads as the glass edge catching light.
                .overlay(shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(rim ? 0 : 0.38),
                                 .white.opacity(0)],
                        startPoint: .top, endPoint: .center),
                    lineWidth: 1)
                    .padding(1))
        }
    }
}
