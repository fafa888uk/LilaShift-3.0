# SPDX-License-Identifier: GPL-3.0-only
"""Xiaohongshu glass key-set pins.

The expected tables below are the recorded, verified key sets for
the Xiaohongshu config center (slab profile: 57 booleans; global
profile: 34 booleans, a strict key subset). They are pinned here
key-by-key so a silent edit to either Swift table fails loudly.
Only key names and target values are recorded facts; the writer
implementation is LilaShift's own.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXTRAS = (ROOT / "LilaShift" / "XHSGlassExtras.swift").read_text(encoding="utf-8")
WRITERS = (ROOT / "LilaShift" / "Facet" / "AppGlass" / "AppGlassWriters.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "LilaShift" / "Facet" / "AppGlass" / "AppGlassView.swift").read_text(encoding="utf-8")

SLAB_EXPECTED = {
    "ios_applet_liquid_glass_adapter": True,
    "ios_base_vc_liquid_glass_adapter_enable": False,
    "ios_bcim_duo_glass_enable": True,
    "ios_board_profile_liquid_glass_adapter_0730": True,
    "ios_cmt_feedback_panel_duo_liquid_glass_enable": False,
    "ios_comment_at_vc_adapt_liquid_glass": False,
    "ios_con_profile_private_notes_liquid_glass_adapter": True,
    "ios_dots_liquid_glass_enabled": True,
    "ios_follow_requests_adapt_liquid_glass": True,
    "ios_hybrid_liquid_glass_adapt_enable": True,
    "ios_im_duo_glass_viewport_reentrancy_fix": True,
    "ios_im_duo_input_glass_enable": True,
    "ios_interact_follow_adapt_liquid_glass": False,
    "ios_like_and_collect_adapt_liquid_glass": False,
    "ios_liquid_glass_enable": True,
    "ios_live_duo_bottom_bar_comment_width_adapt_enable": False,
    "ios_live_duo_bottom_bar_item_filter_enable": False,
    "ios_live_duo_bottom_bar_spacing_adapt_enable": False,
    "ios_live_duo_landscape_gift_adapt": False,
    "ios_live_duo_loop_banner_status_bar_adapt_enable": False,
    "ios_live_duo_play_control_adapt_enable": False,
    "ios_live_duo_status_bar_safe_area_inset_enable": False,
    "ios_live_enable_fix_top_safe_area": False,
    "ios_live_enable_fix_top_safe_area_v2": False,
    "ios_live_enable_fullscreen_status_bar": False,
    "ios_live_enable_iphone_duo_gift_opti": False,
    "ios_live_enable_liquid_glass_opt": True,
    "ios_live_liquid_glass_adapt_enable": True,
    "ios_live_prep_close_btn_duo_size": False,
    "ios_live_prep_duo_trait_change_relayout": False,
    "ios_live_push_bottom_glass_duo": True,
    "ios_live_push_close_btn_left_duo": False,
    "ios_live_push_share_btn_duo_relayout": False,
    "ios_live_rn_container_duo_adapt_enable": False,
    "ios_live_safe_current_window_scene": False,
    "ios_live_shopping_iphone_duo_switch": False,
    "ios_live_vod_slide_liquid_glass_opt": True,
    "ios_message_box_comment_adapt_liquid_glass": True,
    "ios_message_center_disable_liquid_glass": False,
    "ios_note_duo_layout_v2_enable": False,
    "ios_note_duo_toolbar_background_layout_fix_enable": False,
    "ios_note_duo_toolbar_share_capsule_enable": False,
    "ios_note_liquid_glass_adapter_enable": False,
    "ios_relation_following_batch_manage_adapt_liquid_glass": True,
    "ios_relation_vc_adapt_liquid_glass": True,
    "ios_search_duo_adapt_enabled": False,
    "ios_search_pre_resizable_ui_enabled": False,
    "ios_social_liquid_glass_disable_glass_navbar_button": False,
    "ios_social_liquid_glass_fix_create_group_uiswitch_size": True,
    "ios_social_liquid_glass_fix_transparent_keyboard": True,
    "ios_tabbar_adapt_liquid_glass": True,
    "ios_vf_duo_glass_background_style_enable": False,
    "ios_vf_duo_glass_cancel_exit_fix_enable": False,
    "ios_vf_foldable_enable": False,
    "ios_video_detail_foldable_enable": False,
    "ios_video_feed_foldable_enable": False,
    "ios_xyqrcode_adapt_liquid_glass": True,
}

GLOBAL_EXPECTED = {
    "ios_applet_liquid_glass_adapter": True,
    "ios_base_vc_liquid_glass_adapter_enable": True,
    "ios_bcim_duo_glass_enable": True,
    "ios_board_profile_liquid_glass_adapter_0730": True,
    "ios_cmt_feedback_panel_duo_liquid_glass_enable": True,
    "ios_comment_at_vc_adapt_liquid_glass": True,
    "ios_con_profile_private_notes_liquid_glass_adapter": True,
    "ios_dots_liquid_glass_enabled": True,
    "ios_follow_requests_adapt_liquid_glass": True,
    "ios_hybrid_liquid_glass_adapt_enable": True,
    "ios_im_duo_glass_viewport_reentrancy_fix": True,
    "ios_im_duo_input_glass_enable": True,
    "ios_interact_follow_adapt_liquid_glass": True,
    "ios_like_and_collect_adapt_liquid_glass": True,
    "ios_liquid_glass_enable": True,
    "ios_live_enable_liquid_glass_opt": True,
    "ios_live_liquid_glass_adapt_enable": True,
    "ios_live_push_bottom_glass_duo": True,
    "ios_live_vod_slide_liquid_glass_opt": True,
    "ios_message_box_comment_adapt_liquid_glass": True,
    "ios_message_center_disable_liquid_glass": False,
    "ios_note_duo_layout_v2_enable": True,
    "ios_note_duo_toolbar_background_layout_fix_enable": True,
    "ios_note_duo_toolbar_share_capsule_enable": True,
    "ios_note_liquid_glass_adapter_enable": True,
    "ios_relation_following_batch_manage_adapt_liquid_glass": True,
    "ios_relation_vc_adapt_liquid_glass": True,
    "ios_social_liquid_glass_disable_glass_navbar_button": False,
    "ios_social_liquid_glass_fix_create_group_uiswitch_size": True,
    "ios_social_liquid_glass_fix_transparent_keyboard": True,
    "ios_tabbar_adapt_liquid_glass": True,
    "ios_vf_duo_glass_background_style_enable": True,
    "ios_vf_duo_glass_cancel_exit_fix_enable": True,
    "ios_xyqrcode_adapt_liquid_glass": True,
}


def extract_table(source, anchor):
    i = source.index(anchor)
    j = source.index("= [", i) + 3
    k = source.index("\n    ]", j)
    body = source[j:k]
    return {m.group(1): m.group(2) == "true"
            for m in re.finditer(r'"([^"]+)":\s*(true|false)', body)}


def function_body(source, signature):
    i = source.index(signature)
    j = source.index("\n    }", i)
    return source[i:j]


class XHSGlassKeySetTests(unittest.TestCase):
    def test_slab_table_matches_recorded_57_keys(self):
        slab = extract_table(EXTRAS, "slabBooleans")
        self.assertEqual(len(slab), 57)
        self.assertEqual(slab, SLAB_EXPECTED)

    def test_global_table_matches_recorded_34_keys(self):
        glob = extract_table(EXTRAS, "globalBooleans")
        self.assertEqual(len(glob), 34)
        self.assertEqual(glob, GLOBAL_EXPECTED)

    def test_global_keys_are_subset_and_core_switch_on(self):
        slab = extract_table(EXTRAS, "slabBooleans")
        glob = extract_table(EXTRAS, "globalBooleans")
        self.assertTrue(set(glob) <= set(slab))
        self.assertTrue(slab["ios_liquid_glass_enable"])
        self.assertTrue(glob["ios_liquid_glass_enable"])
        self.assertIn('"ios_device_foldable_arr"', EXTRAS)
        self.assertIn('"ios_device_foldable_use_once"', EXTRAS)

    def test_writer_uses_single_shared_table(self):
        # The legacy writer must not carry a second literal copy of
        # the 57-key table; it goes through the shared transforms.
        self.assertNotIn("static let xhsProfile", WRITERS)
        self.assertIn("XHSGlassProfiles.jsonByApplying", WRITERS)
        self.assertIn("XHSGlassProfiles.kvByApplying", WRITERS)
        self.assertIn("jsonByApplying", EXTRAS)
        self.assertIn("kvByApplying", EXTRAS)

    def test_close_restores_snapshot_before_off_value_write(self):
        body = function_body(WRITERS, "static func setXHSEnabled")
        self.assertIn("if !enabled", body)
        self.assertIn("return try restoreXHS()", body)
        # The restore-first branch must precede the writer routing.
        self.assertLess(body.index("restoreXHS()"),
                        body.index("xhsUpstreamInspect()"))

    def test_encrypted_mmkv_is_refused_with_clear_message(self):
        self.assertIn("static func isEncrypted(crc: Data) -> Bool", WRITERS)
        self.assertIn("MMKV 已加密，拒绝修改", WRITERS)
        # decode() itself refuses, and both enable entry points run
        # the routing-level probe before any writer.
        decode = function_body(WRITERS, "static func decode")
        self.assertIn("isEncrypted(crc: crc)", decode)
        self.assertGreaterEqual(WRITERS.count("xhsRefuseIfEncrypted()"), 3)

    def test_ios_27_1_gate_and_family_prefix_strategy(self):
        body = function_body(WRITERS, "static func setXHSEnabled")
        self.assertIn("27.1", body)
        self.assertIn("familyPrefix(forMachineModel:", WRITERS)
        self.assertIn("familyPrefix(forMachineModel: machine)", WRITERS)

    def test_view_copy_is_honest_about_limits(self):
        section = VIEW.split("xhsProfileSection", 1)[1]
        for needle in ("仅支持 iOS 27.1 及以上", "效果可能比较容易掉",
                       "飞行模式或断开网络", "彻底退出小红书",
                       "重新开启即可"):
            self.assertIn(needle, section)


if __name__ == "__main__":
    unittest.main()
