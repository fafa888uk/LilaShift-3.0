// SPDX-License-Identifier: GPL-3.0-only
//
//  R2UIKitKeys.swift
//  Checklist 182: private UIKit preference keys, written per scope.
//
//  Key catalog: 42 keys in four value shapes (Boolean, integer,
//  double slider, free-entry double), each with its range and
//  default. Three scopes:
//    - global:        .GlobalPreferences (every app)
//    - system apps:   /private/var/mobile/Library/Preferences/<domain>.plist
//    - third-party:   the app's data container Library/Preferences/<bundle>.plist
//                     (container located through ContainerInventory)
//  Write discipline: an existing file that cannot be parsed is
//  never overwritten; the merged result is re-asserted over
//  several rounds because cfprefsd caches shared domains and can
//  flush its old copy back over a single direct edit; the final
//  state is verified by read-back.

import Combine
import SwiftUI
import Foundation

enum R2UIKitValueKind {
    case bool
    case integer(range: ClosedRange<Int>, defaultValue: Int)
    case double(range: ClosedRange<Double>, defaultValue: Double)
    case doubleField(defaultValue: Double)
}

struct R2UIKitKey: Identifiable {
    let key: String
    let kind: R2UIKitValueKind
    var id: String { key }
}

enum R2UIKitCatalog {
    static let keys: [R2UIKitKey] = [
        .init(key: "_UIConstraintBasedLayoutPlaySoundWhenEngaged", kind: .bool),
        .init(key: "_UIConstraintBasedLayoutPlaySoundOnUnsatisfiable", kind: .bool),
        .init(key: "BarUseDynamicType", kind: .bool),
        .init(key: "UIMotionEffectsEnabled", kind: .bool),
        .init(key: "BarAppearanceVersion", kind: .integer(range: 0...8, defaultValue: 1)),
        .init(key: "UseDesktopNavigationBar", kind: .bool),
        .init(key: "UseFloatingTabBar", kind: .bool),
        .init(key: "IgnoreFloatingTabBarLinkCheck", kind: .bool),
        .init(key: "UIBackdropViewNoBlur", kind: .bool),
        .init(key: "UIBackdropViewUsesLowQualityBlur", kind: .bool),
        .init(key: "ForceLargeTitlesOn", kind: .bool),
        .init(key: "RTL", kind: .bool),
        .init(key: "UISuspendedStatusBarHiddenKey", kind: .integer(range: 0...1, defaultValue: 1)),
        .init(key: "UISuspendedStatusBarStyleKey", kind: .integer(range: 0...3, defaultValue: 0)),
        .init(key: "UISolariumFloatingContentViewUnfocusedBorderOpacity", kind: .double(range: 0...1, defaultValue: 0.05)),
        .init(key: "UISolariumFloatingContentViewSpecularHighlightOpacity", kind: .double(range: 0...1, defaultValue: 0.1)),
        .init(key: "UISolariumFloatingContentViewEnableBackgroundFills", kind: .bool),
        .init(key: "UISolariumFloatingContentViewDebugBackgroundFills", kind: .bool),
        .init(key: "UISolariumFloatingContentViewUnfocusedBorderWidth", kind: .double(range: 0...10, defaultValue: 1.0)),
        .init(key: "UISolariumFloatingContentViewModifyRotationStrength", kind: .double(range: 0...1, defaultValue: 0.1)),
        .init(key: "UISolariumFloatingContentViewModifyTranslationStrength", kind: .double(range: 0...5, defaultValue: 2.0)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMode", kind: .integer(range: 1...3, defaultValue: 3)),
        .init(key: "UISolariumFloatingContentViewOverrideRotationX", kind: .double(range: -1...1, defaultValue: -1)),
        .init(key: "UISolariumFloatingContentViewOverrideRotationY", kind: .double(range: -1...1, defaultValue: -1)),
        .init(key: "UISolariumFloatingContentViewOverrideTranslationX", kind: .double(range: -1...1, defaultValue: -1)),
        .init(key: "UISolariumFloatingContentViewOverrideTranslationY", kind: .double(range: -1...1, defaultValue: -1)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMinWidth", kind: .doubleField(defaultValue: 320)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMaxWidth", kind: .doubleField(defaultValue: 1760)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMinHeight", kind: .doubleField(defaultValue: 190)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMaxHeight", kind: .doubleField(defaultValue: 680)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMinSize", kind: .doubleField(defaultValue: 320)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMaxSize", kind: .doubleField(defaultValue: 1760)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMinArea", kind: .doubleField(defaultValue: 60800)),
        .init(key: "UISolariumFloatingContentViewModifyTransformMaxArea", kind: .doubleField(defaultValue: 985600)),
        // Line F1 (S-20): the eight boolean UIKit keys the catalog
        // was missing; same scopes and originals-recording write path
        // as the rest of this catalog.
        .init(key: "DisableControlSymbolAnimations", kind: .bool),
        .init(key: "FloatingTabBarExtendBarHeight", kind: .bool),
        .init(key: "NavigationBarBackButtonShowsContextMenu", kind: .bool),
        .init(key: "UIBarsApplyChromelessEverywhere", kind: .bool),
        .init(key: "UIEnableParallaxEffects", kind: .bool),
        .init(key: "UIForceFluidParallaxEnabled", kind: .bool),
        .init(key: "UIForceSearchHostedInNavigationBar", kind: .bool),
        .init(key: "UIUseAugmentedPopGesture", kind: .bool),
    ]
}

enum R2UIKitScope: Equatable {
    case global
    case domain(String) // bundle ID of a system app or a third-party app

    var label: String {
        switch self {
        case .global:
            return LilaCopy.localized("全局（所有 App）", "Global (all apps)")
        case .domain(let id):
            return id.hasPrefix("com.apple.")
                ? LilaCopy.localized("系统 App 域", "System app domain")
                : LilaCopy.localized("第三方 App 容器", "Third-party app container")
        }
    }
}

enum R2UIKitStore {
    /// Resolves the plist path and the subtree to grant for a scope.
    static func resolve(_ scope: R2UIKitScope) -> (path: String, grant: String) {
        func mobile(_ domain: String) -> (String, String) {
            ("/private/var/mobile/Library/Preferences/\(domain).plist", "/private/var/mobile/Library")
        }
        switch scope {
        case .global:
            return mobile(".GlobalPreferences")
        case .domain(let bundleID):
            let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.hasPrefix("com.apple.") { return mobile(id) }
            if let container = ContainerInventory.containers(for: id).first {
                return (container + "/Library/Preferences/\(id).plist", container)
            }
            return mobile(id)
        }
    }

    static func read(_ scope: R2UIKitScope) -> [String: Any] {
        let (path, grant) = resolve(scope)
        try? Hotd0g.grant(grant)
        let url = URL(fileURLWithPath: path)
        guard let data = (try? StoredFile.readIfPresent(url)) ?? nil, !data.isEmpty,
              let dict = try? StoredFile.dictionary(data, at: url) else { return [:] }
        return dict
    }

    /// Applies set/remove changes. An existing unparseable file is
    /// a hard refusal, never an overwrite. The merged bytes are
    /// re-asserted over several rounds against cfprefsd flushing
    /// its cached copy back; returns whether the final read-back
    /// matches the intended bytes.
    @discardableResult
    static func apply(scope: R2UIKitScope, set: [String: Any], remove: Set<String>,
                      recordingOriginals: Bool = true) throws -> Bool {
        let (path, grant) = resolve(scope)
        try Hotd0g.grant(grant)
        let url = URL(fileURLWithPath: path)
        // Parse the existing file BEFORE anything is recorded,
        // with exactly the write path's validation: an existing
        // unparseable file is a hard refusal here too. Recording
        // first used to poison the originals — an unparseable
        // file read as "every key absent", the write then threw,
        // and a later restore would have DELETED keys that
        // actually hold values (audit P2-13).
        var current: [String: Any] = [:]
        if let data = try StoredFile.readIfPresent(url), !data.isEmpty {
            guard let parsed = try? StoredFile.dictionary(data, at: url) else {
                throw Hotd0gError.io(LilaCopy.localized(
                    "现有偏好文件无法解析，已拒绝覆盖。",
                    "The existing preference file is unreadable; refusing to overwrite it."))
            }
            current = parsed
        }
        if recordingOriginals {
            // Record the pre-write values first (record-once):
            // without them this write could never be undone.
            R2UIKitOriginals.record(scope: scope, current: current,
                                    keys: Set(set.keys).union(remove))
        }

        func mergedData() throws -> Data {
            var dict: [String: Any] = [:]
            if let data = try StoredFile.readIfPresent(url), !data.isEmpty {
                guard let parsed = try? StoredFile.dictionary(data, at: url) else {
                    throw Hotd0gError.io(LilaCopy.localized(
                        "现有偏好文件无法解析，已拒绝覆盖。",
                        "The existing preference file is unreadable; refusing to overwrite it."))
                }
                dict = parsed
            }
            for (k, v) in set { dict[k] = v }
            for k in remove { dict.removeValue(forKey: k) }
            return try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        }

        var landed = false
        for round in 0..<6 {
            let out = try mergedData()
            if Hotd0g.fileExists(path) {
                try Hotd0g.write(path, out)
            } else {
                try Hotd0g.writeCreating(path, out)
            }
            if let back = try Hotd0g.readOptional(path), back == out { landed = true }
            if round < 5 { Thread.sleep(forTimeInterval: 0.35) }
        }
        return landed
    }
}

/// Original values for UIKit preference keys, recorded the first
/// time `R2UIKitStore.apply` touches a key. This writer
/// historically recorded nothing, which made its changes the
/// only ones in the app no restore flow could undo. Recording is
/// record-once: a later write never replaces the first recorded
/// original. Restore writes the originals back through the same
/// apply funnel (which verifies by read-back) and drops each
/// record only after its write lands.
enum R2UIKitOriginals {
    struct Entry: Codable, Equatable {
        var scopeID: String
        var key: String
        /// Base64 of the key's original plist value; nil when the
        /// key was absent before the first write.
        var valueBase64: String?
    }

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LilaShift", isDirectory: true)
            .appendingPathComponent("R2UIKitOriginals.json")
    }

    static func scopeID(_ scope: R2UIKitScope) -> String {
        switch scope {
        case .global: return "global"
        case .domain(let id): return "domain:" + id.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func scope(fromID id: String) -> R2UIKitScope? {
        if id == "global" { return .global }
        if id.hasPrefix("domain:") { return .domain(String(id.dropFirst("domain:".count))) }
        return nil
    }

    private static func load() -> [Entry] {
        guard let data = try? Data(contentsOf: fileURL),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return entries
    }

    private static func save(_ entries: [Entry]) {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    static var recordedCount: Int { load().count }

    /// Record the pre-write values of `keys` in `current` for any
    /// key not already recorded for this scope. A key whose value
    /// cannot be encoded is skipped entirely — recording it as
    /// absent would make restore delete a key that had a value.
    static func record(scope: R2UIKitScope, current: [String: Any], keys: Set<String>) {
        guard !keys.isEmpty else { return }
        var entries = load()
        let sid = scopeID(scope)
        var changed = false
        for key in keys where !entries.contains(where: { $0.scopeID == sid && $0.key == key }) {
            if let value = current[key] {
                guard let data = try? PropertyListSerialization.data(
                    fromPropertyList: value, format: .binary, options: 0) else { continue }
                entries.append(Entry(scopeID: sid, key: key, valueBase64: data.base64EncodedString()))
            } else {
                entries.append(Entry(scopeID: sid, key: key, valueBase64: nil))
            }
            changed = true
        }
        if changed { save(entries) }
    }

    /// Writes every recorded original back, grouped by scope.
    /// Returns how many keys were restored and which scopes or
    /// keys failed. Records are dropped only for keys whose
    /// write-back verified.
    static func restoreAll() -> (restored: Int, failures: [String]) {
        var entries = load()
        guard !entries.isEmpty else { return (0, []) }
        var restored = 0
        var failures: [String] = []
        var done = Set<String>()
        for (sid, group) in Dictionary(grouping: entries, by: \.scopeID) {
            guard let scope = scope(fromID: sid) else {
                failures.append(sid)
                continue
            }
            var set: [String: Any] = [:]
            var remove = Set<String>()
            for entry in group {
                if let base64 = entry.valueBase64 {
                    if let data = Data(base64Encoded: base64),
                       let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                        set[entry.key] = value
                    } else {
                        failures.append("\(sid) \(entry.key)")
                    }
                } else {
                    remove.insert(entry.key)
                }
            }
            guard !set.isEmpty || !remove.isEmpty else { continue }
            do {
                if try R2UIKitStore.apply(scope: scope, set: set, remove: remove, recordingOriginals: false) {
                    restored += set.count + remove.count
                    for entry in group where set[entry.key] != nil || remove.contains(entry.key) {
                        done.insert(sid + "|" + entry.key)
                    }
                } else {
                    failures.append(sid)
                }
            } catch {
                failures.append("\(sid): \(error.localizedDescription)")
            }
        }
        entries.removeAll { done.contains($0.scopeID + "|" + $0.key) }
        save(entries)
        return (restored, failures)
    }
}

@MainActor
final class R2UIKitModel: ObservableObject {
    @Published var scope: R2UIKitScope = .global
    @Published var bundleIDText = ""
    @Published var enabled: [String: Bool] = [:]
    @Published var ints: [String: Int] = [:]
    @Published var doubles: [String: Double] = [:]
    @Published var busy = false
    @Published var status: String?
    private var loadedEnabled: [String: Bool] = [:]
    private var loadedInts: [String: Int] = [:]
    private var loadedDoubles: [String: Double] = [:]

    func reload() async {
        let currentScope = scope
        let dict = await Task.detached(priority: .userInitiated) {
            R2UIKitStore.read(currentScope)
        }.value
        var en: [String: Bool] = [:]
        var iv: [String: Int] = [:]
        var dv: [String: Double] = [:]
        for item in R2UIKitCatalog.keys {
            en[item.key] = dict[item.key] != nil
            switch item.kind {
            case .bool: break
            case .integer(_, let def):
                iv[item.key] = (dict[item.key] as? NSNumber)?.intValue ?? def
            case .double(_, let def), .doubleField(let def):
                dv[item.key] = (dict[item.key] as? NSNumber)?.doubleValue ?? def
            }
        }
        enabled = en; loadedEnabled = en
        ints = iv; loadedInts = iv
        doubles = dv; loadedDoubles = dv
    }

    func applyScopeFromText() {
        let id = bundleIDText.trimmingCharacters(in: .whitespacesAndNewlines)
        scope = id.isEmpty ? .global : .domain(id)
        Task { await reload() }
    }

    func apply() {
        guard !busy else { return }
        busy = true
        let currentScope = scope
        let en = enabled, base = loadedEnabled
        let iv = ints, baseIv = loadedInts
        let dv = doubles, baseDv = loadedDoubles
        Task {
            let result = await WorkDeadline.run(
                stage: LilaCopy.localized("UIKit 私有键", "UIKit Private Keys"), seconds: 45) {
                var set: [String: Any] = [:]
                var remove: Set<String> = []
                for item in R2UIKitCatalog.keys {
                    let want = en[item.key] == true
                    let was = base[item.key] == true
                    switch item.kind {
                    case .bool:
                        if want && !was { set[item.key] = NSNumber(value: true) }
                        else if !want && was { remove.insert(item.key) }
                    case .integer(let range, let def):
                        if want {
                            let v = min(max(iv[item.key] ?? def, range.lowerBound), range.upperBound)
                            if !was || baseIv[item.key] != v { set[item.key] = NSNumber(value: v) }
                        } else if was { remove.insert(item.key) }
                    case .double(let range, let def):
                        if want {
                            let v = min(max(dv[item.key] ?? def, range.lowerBound), range.upperBound)
                            if !was || baseDv[item.key] != v { set[item.key] = NSNumber(value: v) }
                        } else if was { remove.insert(item.key) }
                    case .doubleField(let def):
                        if want {
                            let v = dv[item.key] ?? def
                            if !was || baseDv[item.key] != v { set[item.key] = NSNumber(value: v) }
                        } else if was { remove.insert(item.key) }
                    }
                }
                if set.isEmpty && remove.isEmpty { return true }
                return try R2UIKitStore.apply(scope: currentScope, set: set, remove: remove)
            }
            busy = false
            switch result {
            case .success(true):
                status = LilaCopy.localized("已写入并回读确认；重启目标 App 后生效。",
                                             "Written and verified by read-back. Restart the target app to apply.")
            case .success(false):
                status = LilaCopy.localized("已写入，但回读未能确认。",
                                             "Written, but the read-back could not confirm it.")
            case .failure(let error):
                status = error.localizedDescription
            }
            await reload()
        }
    }
}

struct R2UIKitKeysView: View {
    @StateObject private var model = R2UIKitModel()
    @State private var query = ""

    private var visibleKeys: [R2UIKitKey] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return R2UIKitCatalog.keys }
        return R2UIKitCatalog.keys.filter { $0.key.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        List {
            if let status = model.status {
                Section { Text(status).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                TextField(LilaCopy.localized("目标 Bundle ID，留空为全局", "Target bundle ID, empty for global"),
                          text: $model.bundleIDText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(LilaCopy.localized("载入该作用域", "Load This Scope")) { model.applyScopeFromText() }
                    .disabled(model.busy)
                LabeledContent(LilaCopy.localized("当前作用域", "Current scope"), value: model.scope.label)
            }
            Section {
                if visibleKeys.isEmpty {
                    Text(LilaCopy.localized("没有匹配「\(query)」的键名，换个关键词试试。", "No key names match “\(query)”; try another search term."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(visibleKeys) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: Binding(
                            get: { model.enabled[item.key] ?? false },
                            set: { model.enabled[item.key] = $0 }
                        )) {
                            Text(item.key).font(.system(.footnote, design: .monospaced)).lineLimit(2)
                        }
                        if model.enabled[item.key] == true {
                            valueEditor(item)
                        }
                    }
                    .padding(.vertical, 4)
                    .disabled(model.busy)
                }
            } header: {
                Text(LilaCopy.localized("界面私有键", "Interface Private Keys"))
            }
        }
        .navigationTitle(LilaCopy.localized("UIKit 私有键", "UIKit Private Keys"))
        .searchable(text: $query, prompt: LilaCopy.localized("搜索键名", "Search key names"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(LilaCopy.localized("应用", "Apply")) { model.apply() }
                    .fontWeight(.semibold)
                    .disabled(model.busy)
            }
        }
        .task { await model.reload() }
        .overlay { if model.busy { ProgressView() } }
    }

    @ViewBuilder
    private func valueEditor(_ item: R2UIKitKey) -> some View {
        switch item.kind {
        case .bool:
            EmptyView()
        case .integer(let range, let def):
            Stepper(value: Binding(
                get: { model.ints[item.key] ?? def },
                set: { model.ints[item.key] = $0 }
            ), in: range) {
                Text(LilaCopy.localized("数值", "Value") + ": \(model.ints[item.key] ?? def)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .double(let range, let def):
            VStack(alignment: .leading, spacing: 2) {
                Text(LilaCopy.localized("数值", "Value") + ": \(String(format: "%.2f", model.doubles[item.key] ?? def))")
                    .font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(
                    get: { model.doubles[item.key] ?? def },
                    set: { model.doubles[item.key] = $0 }
                ), in: range)
            }
        case .doubleField(let def):
            HStack {
                Text(LilaCopy.localized("数值", "Value")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                TextField(LilaCopy.localized("数字", "Number"), value: Binding(
                    get: { model.doubles[item.key] ?? def },
                    set: { model.doubles[item.key] = $0 }
                ), format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 160)
            }
        }
    }
}
