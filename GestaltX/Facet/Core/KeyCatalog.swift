// SPDX-License-Identifier: GPL-3.0-only
//
//  KeyCatalog.swift
//  Data-driven preference-key batch catalog (line F2).
//
//  One generic catalog mechanism renders every key batch: a batch
//  is pure data (group, domain, key, value kind, default, title and
//  detail localization keys), and this file's model stages edits,
//  writes them through PlistStore (per-key original-value backup,
//  semantic read-back, per-domain restore) and surfaces the actual
//  read-back value on every row after an apply. No batch gets its
//  own hand-written page; the Settings & Phone preset is the same
//  page with a group filter.
//
//  Key tables were extracted key-by-key from the GPL-3.0 source
//  catalog this project already notices (see THIRD_PARTY_NOTICES,
//  the key-batch catalog entry): batch files KeyCatalogSU.swift
//  (software-update domain, full directory) and
//  KeyCatalogSystem.swift (Photos / Settings / Phone / Developer
//  and the remaining system groups). Keys already owned by the
//  SpringBoard catalog or by the status-bar / camera / UIKit lines
//  are deliberately not duplicated here.
//
//  Channel verdicts recorded during the F2 survey (static evidence
//  only; no key batch was forced through an unreachable channel):
//  * Disable-daemons style entries write daemon labels into
//    /private/var/db/com.apple.xpc.launchd/disabled.plist. That
//    exact file is already written by SystemTweaksStore through
//    the hotd0g grant chain (file + ancestors, backup, read-back,
//    rollback), so the channel reaches it; but the daemon-label
//    table itself has no in-tree source of truth to extract from,
//    so no label list is invented here. The one label already
//    covered (thermalmonitord) stays on the thermal page.
//  * Skip-setup style entries would add a SkipSetup array to
//    CloudConfigurationDetails.plist, a file R2ProfilesTool
//    already read-modify-writes through the same channel. The
//    panel-name list likewise has no in-tree source of truth, and
//    that file also carries supervision state, so a guessed list
//    risks a Setup Assistant loop; it is not landed as data.
//  Both stay out of the catalog until a verifiable key table
//  exists; this comment is the recorded verdict.

import Combine
import Foundation
import SwiftUI

/// How one catalog entry is edited and written.
enum KeyCatalogKind {
    /// On writes `onValue ?? true`; off removes the key.
    case bool
    /// Numeric slider; the written value is the slider value
    /// multiplied by the spec's `secondsMultiplier`.
    case slider
    /// Free-text field written as an Int; empty removes the key.
    case integer
    /// Free-text field written as a String; empty removes the key.
    case text
}

/// Slider parameters for a `.slider` entry (same shape as the
/// source catalog's slider spec).
struct KeyCatalogSliderSpec {
    let minValue: Double
    let maxValue: Double
    let defaultValue: Double
    let step: Double
    let unitKey: String
    let secondsMultiplier: Double
    var isFloat: Bool = false
}

/// One preference key in the batch catalog. `titleKey` and
/// `detailKey` are localization keys resolved through `L(...)`,
/// exactly like the SpringBoard catalog's tweaks.
struct KeyCatalogEntry: Identifiable {
    let key: String
    /// Actual on-disk key when it must differ from `key`.
    var prefKey: String? = nil
    let domain: PlistDomain
    let group: String
    let titleKey: String
    let detailKey: String
    var kind: KeyCatalogKind = .bool
    /// Non-boolean value written when a bool entry is on.
    var onValue: Any? = nil
    var slider: KeyCatalogSliderSpec? = nil
    var companionKeys: [String] = []
    var internalOnly: Bool = false
    var minOSMajor: Int? = nil
    var maxOSMajor: Int? = nil

    var effectiveKey: String { prefKey ?? key }
    var id: String { domain.rawValue + "/" + effectiveKey }

    /// Human-readable default, shown in the row detail: the value
    /// a stock system effectively uses while the key is absent (or
    /// the slider's stock value).
    var defaultDescription: String {
        if let slider { return Self.formatNumber(slider.defaultValue) }
        if kind == .bool { return L("Off (key absent)") }
        return L("Unset")
    }

    static func formatNumber(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    /// Display text for a raw plist value (read-back rendering).
    static func describe(_ value: Any?) -> String {
        guard let value else { return L("Unset") }
        if let bool = value as? Bool { return bool ? L("On") : L("Off") }
        if let number = value as? NSNumber { return number.stringValue }
        if let string = value as? String { return string }
        return String(describing: value)
    }
}

/// One catalog group. Diagnostic groups render collapsed by
/// default under an explicit internal-diagnostics label; user
/// visible groups come first in `KeyCatalog.groups` order.
struct KeyCatalogGroup: Identifiable {
    let name: String
    var diagnostic: Bool = false
    var id: String { name }
}

enum KeyCatalog {
    /// Group render order. User-visible software-update groups
    /// lead; diagnostic groups (source catalog testing groups and
    /// the developer / diagnostics system groups) are marked and
    /// start collapsed in the page.
    static let groups: [KeyCatalogGroup] = [
        KeyCatalogGroup(name: "Coming Soon Tip"),
        KeyCatalogGroup(name: "Update UI State"),
        KeyCatalogGroup(name: "Auto Update"),
        KeyCatalogGroup(name: "Install & Delay"),
        KeyCatalogGroup(name: "Version & MDM"),
        KeyCatalogGroup(name: "Battery & Power"),
        KeyCatalogGroup(name: "SSO & Personalization"),
        KeyCatalogGroup(name: "Space & Reserve", diagnostic: true),
        KeyCatalogGroup(name: "Splat & Rollback", diagnostic: true),
        KeyCatalogGroup(name: "Advanced & Testing", diagnostic: true),
        KeyCatalogGroup(name: "Photos"),
        KeyCatalogGroup(name: "Settings"),
        KeyCatalogGroup(name: "Phone"),
        KeyCatalogGroup(name: "Demo Mode"),
        KeyCatalogGroup(name: "Gestures"),
        KeyCatalogGroup(name: "Dynamic Island"),
        KeyCatalogGroup(name: "Hardware Buttons"),
        KeyCatalogGroup(name: "Lock Screen"),
        KeyCatalogGroup(name: "Notifications"),
        KeyCatalogGroup(name: "Spotlight"),
        KeyCatalogGroup(name: "Animations"),
        KeyCatalogGroup(name: "Alerts"),
        KeyCatalogGroup(name: "Writing Direction"),
        KeyCatalogGroup(name: "Wi-Fi"),
        KeyCatalogGroup(name: "Call History"),
        KeyCatalogGroup(name: "Developer", diagnostic: true),
        KeyCatalogGroup(name: "Diagnostics", diagnostic: true),
        KeyCatalogGroup(name: "Experimental", diagnostic: true),
    ]

    /// Every batch entry, in batch order (software update first,
    /// then the system groups). Batch data lives in
    /// KeyCatalogSU.swift and KeyCatalogSystem.swift.
    static let entries: [KeyCatalogEntry] = softwareUpdateEntries + systemEntries

    static func entries(inGroup group: String) -> [KeyCatalogEntry] {
        entries.filter { $0.group == group }
    }

    static func groups(among entries: [KeyCatalogEntry]) -> [KeyCatalogGroup] {
        let present = Set(entries.map(\.group))
        return groups.filter { present.contains($0.name) }
    }
}

@MainActor
final class KeyCatalogModel: ObservableObject {
    @Published var boolState: [String: Bool] = [:]
    @Published var sliderState: [String: Double] = [:]
    @Published var textState: [String: String] = [:]
    /// Actual values read back from disk, per entry id: shown on
    /// every row after load and after each apply, so a write is
    /// only ever reported as what the file really contains.
    @Published var readback: [String: String] = [:]
    @Published var busy = false
    @Published var loaded = false
    @Published var alertMessage: String?
    /// Set when every domain failed to read: the page shows
    /// this with a retry button instead of spinning forever
    /// on "reading current preferences".
    @Published var loadError: String?
    /// Domains that could not be read on an otherwise
    /// successful load; their rows keep default state and the
    /// page names them, instead of one bad domain aborting
    /// the whole catalog.
    @Published var skippedDomains: [String] = []

    private var baselineBool: [String: Bool] = [:]
    private var baselineSlider: [String: Double] = [:]
    private var baselineText: [String: String] = [:]

    var accessMethod: String { PlistStore.shared.accessMethod }

    func isDirty(_ entries: [KeyCatalogEntry]) -> Bool {
        entries.contains { entry in
            switch entry.kind {
            case .bool: return boolState[entry.id] != baselineBool[entry.id]
            case .slider: return sliderState[entry.id] != baselineSlider[entry.id]
            case .integer, .text: return textState[entry.id] != baselineText[entry.id]
            }
        }
    }

    func retry(_ entries: [KeyCatalogEntry]) async {
        loaded = false
        loadError = nil
        await load(entries)
    }

    func load(_ entries: [KeyCatalogEntry]) async {
        guard !loaded else { return }
        let store = PlistStore.shared
        let domains = Array(Set(entries.map(\.domain)))
        let snapshot = await Task.detached {
            () -> ([String: Bool], [String: Double], [String: String], [String: String], [String]) in
            var bools: [String: Bool] = [:]
            var sliders: [String: Double] = [:]
            var texts: [String: String] = [:]
            var backs: [String: String] = [:]
            var failed: [String] = []
            for domain in domains {
                guard let dict = try? store.verifiedDictionary(for: domain) else {
                    failed.append(domain.rawValue)
                    continue
                }
                for entry in entries where entry.domain == domain {
                    let raw = dict[entry.effectiveKey]
                    backs[entry.id] = KeyCatalogEntry.describe(raw)
                    switch entry.kind {
                    case .bool:
                        if let expected = entry.onValue as? Bool {
                            bools[entry.id] = (raw as? Bool) == expected
                        } else if entry.onValue is NSNumber {
                            bools[entry.id] = ((raw as? NSNumber)?.intValue ?? 0) != 0
                        } else if entry.onValue != nil {
                            bools[entry.id] = raw != nil
                        } else {
                            bools[entry.id] = (raw as? Bool) ?? false
                        }
                    case .slider:
                        let spec = entry.slider
                        let stored = (raw as? NSNumber)?.doubleValue
                        sliders[entry.id] = stored.map { $0 / (spec?.secondsMultiplier ?? 1) }
                            ?? spec?.defaultValue ?? 0
                    case .integer:
                        texts[entry.id] = (raw as? NSNumber).map { String($0.intValue) } ?? ""
                    case .text:
                        texts[entry.id] = (raw as? String) ?? ""
                    }
                }
            }
            return (bools, sliders, texts, backs, failed)
        }.value
        if !domains.isEmpty, snapshot.4.count == domains.count {
            FacetLog.shared.append("[keycatalog] load failed: every preference domain unreadable")
            loadError = LilaCopy.localized("偏好域全部读取失败，目录暂时打不开。请确认令牌通道可用后重试。",
                                           "Every preference domain failed to read, so the catalog cannot open. Check the token channel and retry.")
            return
        }
        boolState = snapshot.0; sliderState = snapshot.1
        textState = snapshot.2; readback = snapshot.3
        baselineBool = snapshot.0; baselineSlider = snapshot.1; baselineText = snapshot.2
        skippedDomains = snapshot.4
        loaded = true
    }

    /// Writes every staged change for `entries` through PlistStore
    /// (originals are captured per key before the write), then
    /// re-reads each touched domain and replaces the read-back
    /// column with what is actually on disk now.
    func apply(_ entries: [KeyCatalogEntry]) async {
        guard !busy, loaded else { return }
        busy = true
        defer { busy = false }
        let store = PlistStore.shared
        let desiredBool = boolState, desiredSlider = sliderState, desiredText = textState
        let baseBool = baselineBool, baseSlider = baselineSlider, baseText = baselineText
        let result: Result<[String: String], Error> = await Task.detached(priority: .userInitiated) {
            do {
                var touched: Set<PlistDomain> = []
                for domain in Set(entries.map(\.domain)) {
                    var changes: [String: Any?] = [:]
                    for entry in entries where entry.domain == domain {
                        switch entry.kind {
                        case .bool:
                            guard desiredBool[entry.id] != baseBool[entry.id] else { continue }
                            if desiredBool[entry.id] == true {
                                changes.updateValue(entry.onValue ?? true, forKey: entry.effectiveKey)
                                for extra in entry.companionKeys { changes.updateValue(true, forKey: extra) }
                            } else {
                                changes.updateValue(Optional<Any>.none, forKey: entry.effectiveKey)
                                for extra in entry.companionKeys { changes.updateValue(Optional<Any>.none, forKey: extra) }
                            }
                        case .slider:
                            guard let spec = entry.slider,
                                  desiredSlider[entry.id] != baseSlider[entry.id],
                                  let value = desiredSlider[entry.id] else { continue }
                            let stored = value * spec.secondsMultiplier
                            changes.updateValue(spec.isFloat ? stored : Int(stored.rounded()),
                                                forKey: entry.effectiveKey)
                        case .integer:
                            guard desiredText[entry.id] != baseText[entry.id] else { continue }
                            let text = (desiredText[entry.id] ?? "").trimmingCharacters(in: .whitespaces)
                            if text.isEmpty {
                                changes.updateValue(Optional<Any>.none, forKey: entry.effectiveKey)
                            } else if let number = Int(text) {
                                changes.updateValue(number, forKey: entry.effectiveKey)
                            }
                        case .text:
                            guard desiredText[entry.id] != baseText[entry.id] else { continue }
                            let text = (desiredText[entry.id] ?? "").trimmingCharacters(in: .whitespaces)
                            changes.updateValue(text.isEmpty ? Optional<Any>.none : text,
                                                forKey: entry.effectiveKey)
                        }
                    }
                    if !changes.isEmpty {
                        _ = try store.write(domain, changes: changes, owner: .keyCatalog, log: { _ in })
                        touched.insert(domain)
                    }
                }
                var backs: [String: String] = [:]
                for domain in touched {
                    let dict = try store.verifiedDictionary(for: domain)
                    for entry in entries where entry.domain == domain {
                        backs[entry.id] = KeyCatalogEntry.describe(dict[entry.effectiveKey])
                    }
                }
                return .success(backs)
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let backs):
            for (id, text) in backs { readback[id] = text }
            baselineBool = boolState; baselineSlider = sliderState; baselineText = textState
            alertMessage = L("Applied. Read-back values are shown on each row; restart the device (or the owning app) for the system to pick the new values up.")
        case .failure(let error):
            alertMessage = error.localizedDescription
        }
    }

    /// Restores the recorded originals for one group's keys,
    /// per domain, through PlistStore's owner-scoped restore,
    /// then refreshes state and read-back from disk.
    func restoreGroup(_ entries: [KeyCatalogEntry]) async {
        guard !busy, loaded else { return }
        busy = true
        defer { busy = false }
        let store = PlistStore.shared
        do {
            for domain in Set(entries.map(\.domain)) {
                let keys = Set(entries.filter { $0.domain == domain }.map(\.effectiveKey))
                _ = try store.restore(domain, keys: keys, owner: .keyCatalog, log: { _ in })
            }
            loaded = false
            await load(KeyCatalog.entries)
        } catch {
            alertMessage = error.localizedDescription
        }
    }
}

// Batch data lives in KeyCatalogSU.swift and
// KeyCatalogSystem.swift as separate static arrays, so each
// batch lands and is pinned independently.
