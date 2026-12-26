// SPDX-License-Identifier: GPL-3.0-only
//
//  R2RegionAutomation.swift
//  Checklist 233 (internal, no user page): the
//  `--set-us-region <regulatory model>` automation entry.
//
//  Semantics: validate the model against ^A[0-9]{4}$, stage the
//  three keys (region code LL, sales region LL/A, regulatory
//  model = the argument) through the normal GestaltManager
//  path — which takes its usual pre-write backup — apply, then
//  re-read the device and succeed only when all three keys read
//  back exactly. The result is a single machine-readable line:
//  GESTALT_REGION_SUCCESS:<model> or
//  GESTALT_REGION_FAILURE:<reason>.

import Foundation

enum R2RegionAutomation {
    static let regionCodeKey = GestaltKeys.regionCode
    static let salesRegionKey = GestaltKeys.regionInfo
    static let modelNumberKey = GestaltKeys.modelNumber

    static func isValidRegulatoryModel(_ model: String) -> Bool {
        model.range(of: #"^A[0-9]{4}$"#, options: .regularExpression) != nil
    }

    @MainActor
    static func setUSRegion(_ model: String) async -> String {
        guard isValidRegulatoryModel(model) else {
            return "GESTALT_REGION_FAILURE:invalid-regulatory-model"
        }
        let manager = GestaltManager()
        await manager.connect(showErrorAlert: false)
        guard manager.hasDocument, let before = manager.preview?.extra else {
            return "GESTALT_REGION_FAILURE:device-data-unavailable"
        }
        let targets: [(key: String, text: String)] = [
            (regionCodeKey, "LL"),
            (salesRegionKey, "LL/A"),
            (modelNumberKey, model),
        ]
        do {
            for target in targets {
                try stage(manager, key: target.key, text: target.text, kind: .string)
            }
        } catch {
            rollback(manager, keys: targets.map { $0.key }, before: before)
            return "GESTALT_REGION_FAILURE:stage-failed"
        }
        // Read the staged preview back before applying: a stage that
        // silently kept the current value must fail here instead of
        // reporting success (or a misleading verify failure) after a
        // pointless apply.
        guard let staged = manager.preview?.extra,
              targets.allSatisfy({ (staged[$0.key] as? String) == $0.text }) else {
            rollback(manager, keys: targets.map { $0.key }, before: before)
            return "GESTALT_REGION_FAILURE:stage-verify-mismatch"
        }
        await manager.apply()
        // Re-read from the device: staged state proves nothing.
        await manager.connect(showErrorAlert: false)
        guard let after = manager.preview?.extra else {
            return "GESTALT_REGION_FAILURE:verify-unavailable"
        }
        let matches = (after[regionCodeKey] as? String) == "LL"
            && (after[salesRegionKey] as? String) == "LL/A"
            && (after[modelNumberKey] as? String) == model
        return matches
            ? "GESTALT_REGION_SUCCESS:\(model)"
            : "GESTALT_REGION_FAILURE:verify-mismatch"
    }

    @MainActor
    private static func stage(_ manager: GestaltManager, key: String, text: String,
                              kind: PlistValueKind) throws {
        // No originalValue on purpose: FieldDraft's contract is
        // "text starts as the original value's text, and an unchanged
        // text returns the original object". Building the draft with
        // the current value AND the new text made parsedValue() hand
        // back the CURRENT value for every key that already existed
        // as a String — the region keys staged as silent no-ops.
        // These drafts always carry a new value, so they are built
        // without an original value and the new text is parsed.
        try manager.stage(FieldDraft(
            originalKey: key, key: key, kind: kind, text: text))
    }

    /// Puts every touched key back to its pre-staging preview value
    /// (or removes it if it was absent), so a failed staging never
    /// leaves a half-staged region behind.
    @MainActor
    private static func rollback(_ manager: GestaltManager, keys: [String],
                                 before: [String: Any]) {
        for key in keys.reversed() {
            if let old = before[key] {
                let kind = PlistValueKind.detect(old)
                try? stage(manager, key: key, text: kind.text(for: old), kind: kind)
            } else {
                manager.removeField(key)
            }
        }
    }
}
