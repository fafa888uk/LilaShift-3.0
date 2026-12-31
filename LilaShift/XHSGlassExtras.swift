// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// Xiaohongshu glass increments (checklist items 4 and 165).
///
/// Profile key tables, cross-checked three ways: the slab profile has
/// 57 boolean keys, the global profile 34, and the 34 are a strict
/// subset of the 57. A third source's 59 extracted keys resolve to the
/// same 57 booleans plus the two non-boolean storage keys
/// (ios_device_foldable_arr, ios_device_foldable_use_once), so no key
/// is added or dropped by the merge.
///
/// Device strategy (item 4e, decided): the write path matches the
/// device family prefix (iPhone / iPad / iPod) instead of an exact
/// marketing-name map. The exact-name sources disagree on the newest
/// identifiers — one maps both iPhone19,3 and iPhone19,7 to the same
/// marketing name — so exact names are never written; the bundled
/// profile resources follow the same rule (the disputed iPhone19,3
/// entry is omitted). Only one strategy is used, never both.
enum XHSGlassProfiles {
    static let bundleID = "com.xingin.discover"
    static let modelKey = "ios_device_foldable_arr"
    static let cacheKey = "ios_device_foldable_use_once"

    /// Global profile: 34 keys.
    static let globalBooleans: [String: Bool] = [
        "ios_applet_liquid_glass_adapter": true, "ios_base_vc_liquid_glass_adapter_enable": true,
        "ios_bcim_duo_glass_enable": true, "ios_board_profile_liquid_glass_adapter_0730": true,
        "ios_cmt_feedback_panel_duo_liquid_glass_enable": true, "ios_comment_at_vc_adapt_liquid_glass": true,
        "ios_con_profile_private_notes_liquid_glass_adapter": true, "ios_dots_liquid_glass_enabled": true,
        "ios_follow_requests_adapt_liquid_glass": true, "ios_hybrid_liquid_glass_adapt_enable": true,
        "ios_im_duo_glass_viewport_reentrancy_fix": true, "ios_im_duo_input_glass_enable": true,
        "ios_interact_follow_adapt_liquid_glass": true, "ios_like_and_collect_adapt_liquid_glass": true,
        "ios_liquid_glass_enable": true, "ios_live_enable_liquid_glass_opt": true,
        "ios_live_liquid_glass_adapt_enable": true, "ios_live_push_bottom_glass_duo": true,
        "ios_live_vod_slide_liquid_glass_opt": true, "ios_message_box_comment_adapt_liquid_glass": true,
        "ios_message_center_disable_liquid_glass": false, "ios_note_duo_layout_v2_enable": true,
        "ios_note_duo_toolbar_background_layout_fix_enable": true, "ios_note_duo_toolbar_share_capsule_enable": true,
        "ios_note_liquid_glass_adapter_enable": true, "ios_relation_following_batch_manage_adapt_liquid_glass": true,
        "ios_relation_vc_adapt_liquid_glass": true, "ios_social_liquid_glass_disable_glass_navbar_button": false,
        "ios_social_liquid_glass_fix_create_group_uiswitch_size": true, "ios_social_liquid_glass_fix_transparent_keyboard": true,
        "ios_tabbar_adapt_liquid_glass": true, "ios_vf_duo_glass_background_style_enable": true,
        "ios_vf_duo_glass_cancel_exit_fix_enable": true, "ios_xyqrcode_adapt_liquid_glass": true,
    ]

    /// Slab-optimised profile: 57 keys (superset of the global profile).
    static let slabBooleans: [String: Bool] = [
        "ios_applet_liquid_glass_adapter": true, "ios_base_vc_liquid_glass_adapter_enable": false,
        "ios_bcim_duo_glass_enable": true, "ios_board_profile_liquid_glass_adapter_0730": true,
        "ios_cmt_feedback_panel_duo_liquid_glass_enable": false, "ios_comment_at_vc_adapt_liquid_glass": false,
        "ios_con_profile_private_notes_liquid_glass_adapter": true, "ios_dots_liquid_glass_enabled": true,
        "ios_follow_requests_adapt_liquid_glass": true, "ios_hybrid_liquid_glass_adapt_enable": true,
        "ios_im_duo_glass_viewport_reentrancy_fix": true, "ios_im_duo_input_glass_enable": true,
        "ios_interact_follow_adapt_liquid_glass": false, "ios_like_and_collect_adapt_liquid_glass": false,
        "ios_liquid_glass_enable": true, "ios_live_duo_bottom_bar_comment_width_adapt_enable": false,
        "ios_live_duo_bottom_bar_item_filter_enable": false, "ios_live_duo_bottom_bar_spacing_adapt_enable": false,
        "ios_live_duo_landscape_gift_adapt": false, "ios_live_duo_loop_banner_status_bar_adapt_enable": false,
        "ios_live_duo_play_control_adapt_enable": false, "ios_live_duo_status_bar_safe_area_inset_enable": false,
        "ios_live_enable_fix_top_safe_area": false, "ios_live_enable_fix_top_safe_area_v2": false,
        "ios_live_enable_fullscreen_status_bar": false, "ios_live_enable_iphone_duo_gift_opti": false,
        "ios_live_enable_liquid_glass_opt": true, "ios_live_liquid_glass_adapt_enable": true,
        "ios_live_prep_close_btn_duo_size": false, "ios_live_prep_duo_trait_change_relayout": false,
        "ios_live_push_bottom_glass_duo": true, "ios_live_push_close_btn_left_duo": false,
        "ios_live_push_share_btn_duo_relayout": false, "ios_live_rn_container_duo_adapt_enable": false,
        "ios_live_safe_current_window_scene": false, "ios_live_shopping_iphone_duo_switch": false,
        "ios_live_vod_slide_liquid_glass_opt": true, "ios_message_box_comment_adapt_liquid_glass": true,
        "ios_message_center_disable_liquid_glass": false, "ios_note_duo_layout_v2_enable": false,
        "ios_note_duo_toolbar_background_layout_fix_enable": false, "ios_note_duo_toolbar_share_capsule_enable": false,
        "ios_note_liquid_glass_adapter_enable": false, "ios_relation_following_batch_manage_adapt_liquid_glass": true,
        "ios_relation_vc_adapt_liquid_glass": true, "ios_search_duo_adapt_enabled": false,
        "ios_search_pre_resizable_ui_enabled": false, "ios_social_liquid_glass_disable_glass_navbar_button": false,
        "ios_social_liquid_glass_fix_create_group_uiswitch_size": true, "ios_social_liquid_glass_fix_transparent_keyboard": true,
        "ios_tabbar_adapt_liquid_glass": true, "ios_vf_duo_glass_background_style_enable": false,
        "ios_vf_duo_glass_cancel_exit_fix_enable": false, "ios_vf_foldable_enable": false,
        "ios_video_detail_foldable_enable": false, "ios_video_feed_foldable_enable": false,
        "ios_xyqrcode_adapt_liquid_glass": true,
    ]

    static func verifyTables() -> Bool {
        Set(globalBooleans.keys).isSubset(of: Set(slabBooleans.keys))
            && globalBooleans.count == 34 && slabBooleans.count == 57
    }

    /// Device family prefix for a hardware identifier
    /// ("iPhone18,1" -> "iPhone"). The foldable check prefix-matches
    /// the device model name, so the family prefix is the entry that
    /// matches every model in the family; exact marketing names are
    /// never written (decided strategy, see header). Returns nil for
    /// identifiers outside the three known families.
    static func familyPrefix(forMachineModel machine: String) -> String? {
        let family = String(machine.prefix { $0.isLetter })
        return ["iPhone", "iPad", "iPod"].contains(family) ? family : nil
    }

    /// Pure config-center JSON transform for the slab profile:
    /// every profile key is set to its profile value when enabling
    /// and to false when disabling; the foldable model list and the
    /// foldable cache flag follow the target state. Unrelated keys
    /// are preserved untouched.
    static func jsonByApplying(_ json: [String: Any], enabled: Bool,
                               models: [String]) -> [String: Any] {
        var out = json
        for (key, profileValue) in slabBooleans {
            out[key] = enabled ? profileValue : false
        }
        out[modelKey] = models
        out[cacheKey] = enabled
        return out
    }

    /// Pure MMKV value-map transform mirroring `jsonByApplying`:
    /// booleans are stored as a single 0/1 byte and the model list
    /// as a keyed archive, matching the on-disk representation the
    /// config center reads.
    static func kvByApplying(_ map: [String: Data], enabled: Bool,
                             models: [String]) throws -> [String: Data] {
        var out = map
        for (key, profileValue) in slabBooleans {
            let on = enabled ? profileValue : false
            out[key] = Data([on ? 1 : 0])
        }
        out[modelKey] = try NSKeyedArchiver.archivedData(
            withRootObject: models, requiringSecureCoding: false)
        out[cacheKey] = Data([enabled ? 1 : 0])
        return out
    }
}

/// Recognition only for a plugin marker left by a third-party injected
/// variant: two preference files are probed for existence. No plugin
/// code is loaded, linked or executed.
enum XHSPluginMarker {
    static let markerRelatives = [
        "Library/Preferences/com.zhosix.xhsliquid.plist",
        "Library/Preferences/com.zhosix.xhsbypass.plist",
    ]
    static func recognize(container: String) -> [String] {
        markerRelatives.filter { Hotd0g.fileExists(container + "/" + $0) }
    }
}

/// Validation for .redglassbackup packages (item 165d): a JSON
/// envelope with a version field, the target bundle, the app version
/// and build, three base64 payloads and their SHA-256 hashes.
/// Version, target, per-file SHA-256 and the MMKV CRC sidecar header
/// (length and format version at offset 4) are all checked before any
/// import is accepted. Validation never writes to the target container.
enum XHSBackupPackage {
    struct Validated { let files: [Data]; let appVersion: String; let appBuild: String }

    static func validate(_ package: Data, expectedVersion: String, expectedBuild: String) -> Validated? {
        guard package.count <= 48 * 1024 * 1024,
              let object = try? JSONSerialization.jsonObject(with: package) as? [String: Any],
              (object["redGlassBackup"] as? NSNumber)?.intValue == 1,
              object["targetBundle"] as? String == XHSGlassProfiles.bundleID,
              object["appVersion"] as? String == expectedVersion,
              object["appBuild"] as? String == expectedBuild,
              let encoded = object["files"] as? [String], encoded.count == 3,
              let hashes = object["hashes"] as? [String], hashes.count == 3 else { return nil }
        var files: [Data] = []
        for (index, text) in encoded.enumerated() {
            guard let data = Data(base64Encoded: text), !data.isEmpty,
                  data.count <= 32 * 1024 * 1024,
                  BackupEngine.sha256Hex(of: data) == hashes[index]
            else { return nil }
            files.append(data)
        }
        // Payload 0 must be JSON; payload 2 is the MMKV CRC sidecar:
        // at least 112 bytes with format version 3 at offset 4.
        guard (try? JSONSerialization.jsonObject(with: files[0])) != nil else { return nil }
        let crc = files[2]
        guard crc.count >= 112, crc.count <= 65536 else { return nil }
        let version = crc.withUnsafeBytes { raw -> UInt32 in
            raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
        }
        guard version == 3 else { return nil }
        return Validated(files: files, appVersion: expectedVersion, appBuild: expectedBuild)
    }
}

/// Transaction journal for the Xiaohongshu write path, stored in this
/// app's own Documents. The first baseline snapshot is never
/// overwritten; restores merge the baseline back; a transaction left
/// marked in-flight by a crash is repaired from the baseline on the
/// next launch before any new write is allowed.
enum XHSTransactionStore {
    private static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Backups/XHSGlass", isDirectory: true)
    }
    private static var baselineDirectory: URL { root.appendingPathComponent("baseline", isDirectory: true) }
    private static var journalURL: URL { root.appendingPathComponent("transaction.json") }

    /// Records the baseline exactly once. Returns false when a baseline
    /// already exists (it is kept untouched).
    @discardableResult
    static func recordBaselineIfNeeded(files: [String: Data]) -> Bool {
        guard !FileManager.default.fileExists(atPath: baselineDirectory.path) else { return false }
        do {
            try FileManager.default.createDirectory(at: baselineDirectory, withIntermediateDirectories: true)
            for (name, data) in files {
                let target = baselineDirectory.appendingPathComponent(name)
                try data.write(to: target)
                guard try Data(contentsOf: target) == data else { return false }
            }
            return true
        } catch { return false }
    }

    static func baselineFiles() -> [String: Data] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: baselineDirectory.path) else { return [:] }
        var result: [String: Data] = [:]
        for name in names {
            if let data = try? Data(contentsOf: baselineDirectory.appendingPathComponent(name)) { result[name] = data }
        }
        return result
    }

    static func beginTransaction(summary: String) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let journal: [String: Any] = ["state": "inFlight", "summary": summary,
                                      "startedAt": ISO8601DateFormatter().string(from: Date())]
        if let data = try? JSONSerialization.data(withJSONObject: journal) { try? data.write(to: journalURL) }
    }

    static func finishTransaction() { try? FileManager.default.removeItem(at: journalURL) }

    /// Repairs an unfinished transaction by returning the baseline that
    /// a merge-restore should write back. Returns nil when no repair is
    /// pending.
    static func repairUnfinishedTransaction() -> [String: Data]? {
        guard let data = try? Data(contentsOf: journalURL),
              let journal = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              journal["state"] as? String == "inFlight" else { return nil }
        let baseline = baselineFiles()
        finishTransaction()
        return baseline.isEmpty ? nil : baseline
    }
}
