# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Duo full-screen adaptation.

Pins the verified record layouts, the safety rules (unknown
layouts refused, native apps never written back to a guessed
legacy SDK, backup + read-back verify), home/registry wiring
and ForceDuoApp GPL-3.0 attribution.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DUO = ROOT / "GestaltX" / "Facet" / "Duo"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class DuoAdaptationWiringTests(unittest.TestCase):
    def test_engine_verified_layouts_and_target(self):
        engine = (DUO / "DuoAdaptationEngine.swift").read_text(encoding="utf-8")
        for size in ("592", "604", "608"):
            self.assertIn(size + ":", engine)
        compat = (DUO / "DuoCompatibility.swift").read_text(encoding="utf-8")
        self.assertIn("DuoSDKVersion(major: 27, minor: 1, patch: 0)", compat)
        self.assertIn("com.ss.iphone.ugc.Aweme", engine)
        self.assertIn("GPL-3.0", engine)
        self.assertIn("ForceDuoApp", engine)

    def test_engine_safety_rules(self):
        engine = (DUO / "DuoAdaptationEngine.swift").read_text(encoding="utf-8")
        # Only allowed bytes may differ; checksum via the system
        # framework; backup before write; rollback on mismatch.
        self.assertIn("allowed.contains(index)", engine)
        self.assertIn("GXDuoStoreOpens", engine)
        self.assertIn("Backups", engine)
        self.assertIn("original bytes were restored", engine)
        # No guessed legacy fallback anywhere in the feature.
        view = (DUO / "DuoAdaptationView.swift").read_text(encoding="utf-8")
        self.assertNotIn("legacyFallback", engine + view)
        self.assertNotIn("major: 26, minor: 0", engine + view)
        self.assertIn("canToggle", view)
        self.assertIn("targetOption.currentVersion(for: app.bundleID)", view)

    def test_home_and_route_wiring(self):
        self.assertIn('"page.duoAdaptation"', read("GestaltX/AuroraToolDirectory.swift"))
        self.assertIn("case duoAdaptation", read("GestaltX/AuroraDestination.swift"))
        self.assertIn("DuoAdaptationView()", read("GestaltX/AuroraClassicPageHost.swift"))
        self.assertIn('page(id: "page.duoAdaptation"', read("GestaltX/FeatureCatalog.swift"))
        self.assertIn('"page.duoAdaptation"', read("GestaltX/AuroraFeatureRegistry.swift"))
        self.assertIn('"page.duoAdaptation"', read("GestaltX/FeatureCardDetail.swift"))
        self.assertIn('#import "GXDuoStoreChecksum.h"',
                      read("GestaltX/GestaltX-Bridging-Header.h"))

    def test_apply_really_writes_and_never_claims_rendered_results(self):
        # Regression: the page used to only re-read configuration and
        # never invoked the writer, so Duo fullscreen did nothing on
        # device. Apply must stamp the chosen target through the
        # verified engine, record originals for restore, confirm by
        # re-read, and tell the user a restart is required.
        view = (DUO / "DuoAdaptationView.swift").read_text(encoding="utf-8")
        checks = (DUO / "DuoCompatibility.swift").read_text(encoding="utf-8")
        self.assertIn("DuoAdaptationEngine.apply(changes:", view)
        self.assertIn("verifyConfigurations(", view)
        self.assertIn("expected: changes", view)
        self.assertIn("DuoTargetOption", checks)
        self.assertIn("重启设备", view)
        self.assertIn("配置已确认，内屏待实测", view)
        for unsafe in ("summary.split(", "已原生适配", "已强制全屏",
                       "UIScreen.main", "Nothing in the UI invokes"):
            self.assertNotIn(unsafe, view + checks)

    def test_store_discovery_uses_shared_scan_and_lease(self):
        # Regression: guessing candidate directories and listing
        # them can never enter the InternalDaemon UUID container,
        # so the page reported "cache not found" on device. The
        # engine must use the shared fsgetpath discovery and hold
        # the worse_query lease for reads and the in-place write.
        engine = (DUO / "DuoAdaptationEngine.swift").read_text(encoding="utf-8")
        self.assertIn("storePathDiscoveringIfNeeded(true)", engine)
        self.assertIn("GXCustomizationAccess.withLease", engine)
        self.assertIn("withStoreLease(path: path)", engine)
        header = read("GestaltX/GXLaunchServicesDatabase.h")
        self.assertIn("storePathDiscoveringIfNeeded", header)
        self.assertIn("storeContainerForPath", header)
        self.assertIn('#import "GXLaunchServicesDatabase.h"',
                      read("GestaltX/GestaltX-Bridging-Header.h"))

    def test_rule_file_picker_not_swiftui_file_importer(self):
        # Regression: .conf was greyed out in the SwiftUI
        # fileImporter even with public.item; rule import must
        # use UIDocumentPicker copy mode like SigningView.
        view = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("HubRuleFilePicker", view)
        self.assertIn("forOpeningContentTypes: [.item], asCopy: true", view)
        self.assertNotIn("fileImporter(isPresented: $importingRuleFile", view)

    def test_list_rendering_stays_lazy_and_cached(self):
        # Regression: non-lazy stack of glass cards + per-render
        # filtering/recounting froze the page and ate taps.
        view = (DUO / "DuoAdaptationView.swift").read_text(encoding="utf-8")
        self.assertIn("LazyVStack", view)
        self.assertIn(".equatable()", view)
        self.assertIn("visibleRows", view)
        self.assertIn("pendingCount", view)
        self.assertNotIn("model.visibleApps", view)
        self.assertNotIn("model.pendingChanges", view)
        self.assertNotIn("LilaGlassCard", view)

    def test_attribution(self):
        notices = read("THIRD_PARTY_NOTICES.md")
        self.assertIn("ForceDuoApp", notices)
        self.assertIn("34306", notices)
        self.assertIn("GPL-3.0", notices)


if __name__ == "__main__":
    unittest.main()
