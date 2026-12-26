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
        do {
            try stage(manager, key: regionCodeKey, text: "LL", kind: .string, in: before)
            try stage(manager, key: salesRegionKey, text: "LL/A", kind: .string, in: before)
            try stage(manager, key: modelNumberKey, text: model, kind: .string, in: before)
        } catch {
            return "GESTALT_REGION_FAILURE:stage-failed"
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
                              kind: PlistValueKind, in extra: [String: Any]) throws {
        try manager.stage(FieldDraft(
            originalKey: key, key: key, kind: kind, text: text,
            originalValue: extra[key]))
    }
}
