# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the eSIM setup wizard (58000061).

Pins the honesty invariants of the guided A3718 card-writing
flow so a merge cannot silently weaken them:
- the first page is a real self-check: model verdict read from
  the device (A3718 / iPhone19,7), and iOS builds whose core
  writes are blocked (27.3) are labelled and cannot start;
- step 2 (enable Additional Options) and step 5 (restore
  originals) go through the real GestaltManager write paths
  and only unlock the next step after a read-back match;
- the wizard never touches the region code or sales region;
- the wizard is reachable from the home catalog
  (page.esimWizard) and from the tools page entry card;
- the in-app tutorials for the eSIM entries describe the same
  settled wizard flow (empty tray, additional options only,
  cold reboots, one-by-one add, restore, SIMs back; LL is for
  China-model AI only, sales region never changes).
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WIZARD = ROOT / "GestaltX" / "ESIMWizard.swift"
CATALOG = ROOT / "GestaltX" / "FeatureCatalog.swift"
DESTINATION = ROOT / "GestaltX" / "AuroraDestination.swift"
HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
CONTENT = ROOT / "GestaltX" / "ContentView.swift"
TUTORIALS = ROOT / "GestaltX" / "FeatureTutorials.json"


def read(path):
    return path.read_text(encoding="utf-8")


class ESIMWizardWiringTests(unittest.TestCase):
    def test_self_check_reads_model_and_blocks_273(self):
        wizard = read(WIZARD)
        self.assertIn("struct ESIMWizardEligibility", wizard)
        # Model verdict comes from read-back values, not a guess.
        self.assertIn('"A3718"', wizard)
        self.assertIn('"iPhone19,7"', wizard)
        # Blocked builds are detected through the sentinel and
        # gate the whole wizard: canStart requires !writeBlocked.
        self.assertIn("VersionSentinel.gatesFunction(sentinel)", wizard)
        self.assertIn("!writeBlocked && (modelVerdict == .confirmed"
                      " || modelVerdict == .likely)", wizard)
        # The blocked state is labelled on the first page.
        self.assertIn("这台手机现在写不了新的 eSIM", wizard)
        self.assertIn("iOS 27.3", wizard)

    def test_step2_real_write_with_readback_gate(self):
        wizard = read(WIZARD)
        # Real write path: stage the cache option, then apply.
        self.assertIn("model.stageCacheOption(.enable)", wizard)
        self.assertIn("await model.apply()", wizard)
        # Read-back: committed flags must read back as enabled,
        # and the next button is gated on exactly that.
        self.assertIn("flags == .enabled", wizard)
        self.assertIn("nextButton(enabled: currentFlags == .enabled"
                      " && !isActing)", wizard)
        # A mismatch stops on the step with the real reason.
        self.assertIn("回读不一致：「附加选项」没有真正开启", wizard)

    def test_step5_restore_with_readback_gate(self):
        wizard = read(WIZARD)
        # Real restore write path.
        self.assertIn("await model.restoreCacheOption()", wizard)
        # Read-back: committed flags must equal the recorded
        # originals and nothing may remain staged.
        self.assertIn("originalCachedOptionFlags()", wizard)
        self.assertIn("restored == original", wizard)
        self.assertIn("model.cacheOptionChoice == .keep", wizard)
        # Next step unlocks only when no longer enabled and no
        # restore remains outstanding.
        self.assertIn("currentFlags != .enabled", wizard)
        self.assertIn("!model.canRestoreCacheOption", wizard)
        self.assertIn("回读不一致：原值没有真正恢复", wizard)

    def test_wizard_never_touches_region_or_sales_region(self):
        wizard = read(WIZARD)
        self.assertIn("本向导不会动它", wizard)  # region code LL
        self.assertIn("销售地区本向导不会改", wizard)
        # The only GestaltManager mutations the wizard may call.
        self.assertNotIn("setValue", wizard)
        self.assertNotIn("stageRegion", wizard)

    def test_entry_wiring(self):
        self.assertIn('page(id: "page.esimWizard"', read(CATALOG))
        self.assertIn("case esimWizard", read(DESTINATION))
        self.assertIn("case .esimWizard: ESIMWizardView()", read(HOST))
        content = read(CONTENT)
        self.assertIn("if group == .networkEsim", content)
        self.assertIn("ESIMWizardView()", content)

    def test_tutorials_synced_to_wizard_flow(self):
        data = json.loads(read(TUTORIALS))
        for key in ("dash.esimRegion", "esim", "preset.esimRegion"):
            entry = data["tutorials"][key]
            blob = entry["purpose"] + "\n" + "\n".join(entry["steps"]) \
                + "\n" + entry["expected"] + "\n" + entry["troubleshooting"]
            # The tutorial now routes through the wizard.
            self.assertIn("eSIM 写卡向导", blob, key)
            # Settled flow, in order of the wizard's six steps.
            for token in ("拔出卡托", "空卡", "附加选项", "滑动关机冷重启",
                          "逐张添加", "恢复原值", "插回"):
                self.assertIn(token, blob, key)
            # Settled scope statements.
            self.assertIn("地区代码 LL", blob, key)
            self.assertIn("销售地区不要改", blob, key)
            self.assertIn("27.3", blob, key)


if __name__ == "__main__":
    unittest.main()
