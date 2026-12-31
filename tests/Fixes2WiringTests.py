# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000008 fixes2 batch.

Device reports behind this batch (60000007):
- "True Cache Cleaner" measured only LilaShift itself and the
  container manager showed 0 containers behind one generic
  "needs a token" sentence, while another tool on the same
  device enumerated containers fine.
- App Liquid Glass told a bound-bundle user (home card: "no
  token needed") to re-paste a blobswap token — the Facet
  write-path gate never consulted the signing tier.
- Edge-swipe back transitions hitched.

These checks pin the tier-aware gate, the diagnostic
enumeration and the deferred recent-use write so a merge
cannot silently collapse them again. The Swift tests need
Xcode; these run anywhere.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class Fixes2WiringTests(unittest.TestCase):
    def test_access_tier_gate_exists_and_classifies(self):
        tier = read("LilaShift/Facet/Core/FacetAccessTier.swift")
        self.assertIn("HomeTokenCertSnapshot.classify", tier)
        self.assertIn("case tokenRequired", tier)
        self.assertIn("static func failureText", tier)
        # The token remedy is keyed on observed token state.
        # 60000010 (fix 5): the state is the union of BOTH
        # in-process ledgers (Hotd0g + GXSandboxToken), judged by
        # the pure tokenLiveness function.
        self.assertIn("Hotd0g.savedTokenStrings.count", tier)
        self.assertIn("GXSandboxToken.activeTokenPaths", tier)
        self.assertIn("hotd0gPaths.isEmpty && gxPaths.isEmpty", tier)
        self.assertIn("switch currentTokenLiveness", tier)

    def test_appglass_store_is_tier_aware(self):
        store = read("LilaShift/Facet/AppGlass/AppGlassStore.swift")
        self.assertIn("case accessFailed(String)", store)
        self.assertIn("FacetAccessTier.failureText", store)
        # 60000009 (F-10): the one-size tokenInvalid throw is gone
        # entirely — every tier, the token tier included, is
        # routed through FacetAccessTier's three-way failure text.
        self.assertNotIn("throw AppGlassError.tokenInvalid", store)
        # The container listing keeps the real opendir failure.
        self.assertIn("listDirectoryDetailed", store)

    def test_plist_store_grant_failure_is_tier_aware(self):
        plist = read("LilaShift/Facet/Core/PlistStore.swift")
        self.assertIn("授权阶段", plist)
        self.assertIn("FacetAccessTier.failureText", plist)
        self.assertNotIn("否则重新生成令牌再贴一次", plist)

    def test_facet_host_hides_token_button_for_direct_tiers(self):
        module = read("LilaShift/Facet/App/FacetModule.swift")
        self.assertIn("FacetAccessTier.current.neverNeedsToken", module)
        self.assertIn("FacetAccessTier.failureText", module)

    def test_container_scan_keeps_failure_modes_separate(self):
        core = read("LilaShift/FunTools/FunToolsCore.swift")
        self.assertIn("static func scan() -> FunContainerScan", core)
        self.assertIn("listDirectoryDetailed", core)
        self.assertIn("metadataProblemText", core)
        # The old blanket sentence is gone.
        self.assertNotIn("没有读到任何应用容器。需要", core)
        hotd0g = read("LilaShift/Facet/Core/Hotd0g.swift")
        self.assertIn("static func listDirectoryDetailed", hotd0g)

    def test_container_pages_show_the_named_problem(self):
        views = read("LilaShift/FunTools/FunToolsViews.swift")
        self.assertGreaterEqual(views.count("FunContainers.scan()"), 2)
        self.assertGreaterEqual(views.count("scanProblem"), 4)

    def test_installed_apps_come_from_inventory_not_launch_images(self):
        w6 = read("LilaShift/W6FileBrowser.swift")
        body = w6.split("static func installedApps()")[1].split("}")[0]
        self.assertIn("launchApplicationInventory", body)
        self.assertNotIn("launchApplications()", body)

    def test_cache_clean_counts_skipped_apps(self):
        view = read("LilaShift/CacheCleanView.swift")
        self.assertIn("skippedNoContainer", view)

    def test_ad_lock_empty_state_is_three_way(self):
        for path in ("LilaShift/AdLockView.swift",
                     "LilaShift/W6FileBrowserViews.swift"):
            view = read(path)
            self.assertIn("inventoryCount", view, path)
            self.assertIn("unresolvableTableApps", view, path)
            self.assertNotIn(
                "None of the table apps are installed, or their "
                "containers could not be listed", view, path)

    def test_sentinel_blocks_release_build_of_blocked_train(self):
        monitor = read("LilaShift/MGMonitor.swift")
        self.assertIn("private static func isBlocked", monitor)
        self.assertIn("parsed.suffix.isEmpty", monitor)
        tests = read("tests/MGMonitorTests.swift")
        self.assertIn('"24C52"', tests)

    def test_recent_use_write_is_deferred_past_transition(self):
        for path in ("LilaShift/LilaShiftClassicPageHost.swift",
                     "LilaShift/LilaShiftRootView.swift"):
            source = read(path)
            self.assertIn("await Task.yield()", source, path)


if __name__ == "__main__":
    unittest.main()
