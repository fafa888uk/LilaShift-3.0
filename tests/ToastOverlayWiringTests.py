# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the message toast (2026-12-27 device
report: the "Write verified" banner parked over the Modified Values
rows on the One-Tap Unlock page, both layers unreadable).

Pins the fix so a merge cannot silently regress it:
- the shared LilaMessageToastModifier presents as a bottom overlay,
  not a safe-area inset that shifts layout and can land mid-page;
- the bar's surface is the opaque token, never the translucent
  glass panel, so content beneath cannot bleed through;
- it auto-dismisses on LilaToastTiming, offers a >=44pt close
  target and a downward-swipe dismissal;
- the write outcome also survives as a static line: GestaltManager
  records lastVerifiedWriteMessage at both write sites and the
  Modified Values card renders it.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DESIGN = ROOT / "GestaltX" / "AuroraDesignSystem.swift"
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
CONTENT = ROOT / "GestaltX" / "ContentView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def modifier_block(source):
    start = source.index("struct LilaMessageToastModifier")
    end = source.index("extension View {", start)
    return source[start:end]


class ToastOverlayWiringTests(unittest.TestCase):
    def test_toast_is_bottom_overlay_not_safe_area_inset(self):
        block = modifier_block(read(DESIGN))
        self.assertIn(".overlay(alignment: .bottom)", block)
        self.assertNotIn("safeAreaInset(edge: .bottom", block)
        self.assertIn("safeAreaPadding(.bottom", block)

    def test_toast_surface_is_opaque_with_shadow(self):
        block = modifier_block(read(DESIGN))
        self.assertIn("NativeDesign.glassOpaque", block)
        self.assertIn(".shadow(", block)
        self.assertNotIn("nativeGlassPanel", block)

    def test_toast_auto_dismisses_and_has_close_and_swipe(self):
        block = modifier_block(read(DESIGN))
        self.assertIn("LilaToastTiming.dismissDelay", block)
        self.assertIn("DragGesture", block)
        self.assertIn("LilaToastTiming.swipeDismissThreshold", block)
        self.assertIn("LilaSpacing.minTapTarget", block)

    def test_toast_timing_bounds(self):
        source = read(DESIGN)
        self.assertIn("minimumDismissDelay: TimeInterval = 3.5", source)
        self.assertIn("maximumDismissDelay: TimeInterval = 10", source)

    def test_write_outcome_recorded_at_both_write_sites(self):
        manager = read(MANAGER)
        self.assertIn("@Published private(set) var lastVerifiedWriteMessage: String?", manager)
        self.assertEqual(manager.count("lastVerifiedWriteMessage = message"), 2)

    def test_modified_values_card_shows_static_outcome(self):
        content = read(CONTENT)
        start = content.index("struct ModifiedValuesCard")
        end = content.index("enum ToolGroup", start)
        card = content[start:end]
        self.assertIn("model.lastVerifiedWriteMessage", card)


if __name__ == "__main__":
    unittest.main()
