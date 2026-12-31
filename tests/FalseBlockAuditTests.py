# SPDX-License-Identifier: GPL-3.0-only
"""60000011 false-block audit: features stamped blocked /
unavailable by a measurement that is not the feature's own
route, while the feature itself works (device report,
iPhone 17 Pro Max / iOS 27.3.1 / build 24C101: the beautify
catalog stamped WeChat Liquid Glass system-blocked while
the AppGlass page opened and wrote successfully).

Three defects, one family — a verdict borrowed from another
mechanism's measurement:

1. BeautifyCenter's shared "facet access" probe listed the
   bare /private/var/mobile/Containers node, a directory no
   feature opens; its failure on 27.3.1 stamped every
   hotd0g / container-lease catalog entry system-blocked.
   The probes now measure each route itself: the Facet
   grant of FacetToolHost's default probe path, and the
   Data/Application listing AppGlass performs first.
2. The App Audio Library tile disabled itself wherever the
   version sentinel gated the build, on the stale premise
   that sound replacement rides the legacy worse_query
   lease. AppSoundStore rides GXCustomizationAccess's
   four-way route dispatch and the page measures per app;
   the sentinel-only tile gate is gone.
3. SystemSettingsModel shipped with a placeholder acquire
   that always threw (the page was dead on every build) and
   a sentinel pre-block in load() that disguised the stub
   on gated builds. The model now takes the real GX lease
   and load() never pre-blocks.

Checked and deliberately left alone (they already follow
the measured discipline): ESIMWizard, RestoreEngine and
DiagnosticsEngine combine the sentinel with a live-access
override; FacetToolHost gates on a real grant of the tool's
own target; MGMonitorView's sentinel banner is a note, not
a block.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class FalseBlockAuditTests(unittest.TestCase):
    def test_beautify_probes_measure_each_route_itself(self):
        src = read("LilaShift/BeautifyCenter.swift")
        # Facet verdict = FacetToolHost's own grant probe.
        # The same target is captured before leaving the UI actor.
        captured = src.index("let probePath = FacetModuleModel.defaultProbePath")
        worker = src.index("let facetAccess = await Task.detached(priority: .utility)", captured)
        end = src.index("result.facetAccessAvailable = facetAccess", worker)
        self.assertIn("try Hotd0g.grant(probePath)", src[worker:end])
        self.assertIn("result.containerAccessAvailable = containerAccess", src[end:])
        # Container verdict = the root AppGlass opens first.
        self.assertIn('"/private/var/mobile/Containers/Data/Application"', src)
        self.assertIn("containerAccessAvailable: containerAccess", src)
        # The bare-Containers listing must not return as a verdict.
        self.assertNotIn('"/private/var/mobile/Containers")', src)
        self.assertNotIn(
            'listDirectoryDetailed("/private/var/mobile/Containers")', src)

    def test_evaluator_routes_verdicts_per_channel(self):
        src = read("LilaShift/BeautifyCenter.swift")
        self.assertIn(
            "case .hotd0g: routeMeasured = environment.facetAccessAvailable", src)
        self.assertIn(
            "case .containerLease: routeMeasured = environment.containerAccessAvailable",
            src)
        self.assertIn("var containerAccessAvailable: Bool? = nil", src)

    def test_container_card_mark_uses_container_verdict(self):
        src = read("LilaShift/BeautifyCenter.swift")
        self.assertIn("mark(probe.containerAccessAvailable)", src)

    def test_app_sound_tile_has_no_sentinel_gate(self):
        views = read("LilaShift/AppSoundViews.swift")
        content = read("LilaShift/ContentView.swift")
        security = read("tests/AppSoundSecurityTests.swift")
        self.assertNotIn("AppSoundAvailability", views)
        self.assertNotIn("AppSoundAvailability", content)
        self.assertNotIn("enum AppSoundAvailability", views)
        # The Swift test target must not reference the removed
        # gate either — that miss failed CI step 7 in #47.
        self.assertNotIn("AppSoundAvailability", security)

    def test_system_settings_model_uses_real_lease(self):
        src = read("LilaShift/SystemSettingsView.swift")
        # The always-throwing placeholder acquire is gone.
        self.assertNotIn(
            "These system settings are not accessible on this device.", src)
        # The production acquire is the GX route dispatch,
        # with the token sentinel passed through and real
        # handles released through the shared release.
        self.assertIn("GXCustomizationAccess.acquirePath(path)", src)
        self.assertIn("DeviceAccessProvider.releaseLiveAccess(handle)", src)
        # load() must not pre-block on the version sentinel.
        load = src.split("func load() async")[1].split("func discard()")[0]
        self.assertNotIn("gatesFunction", load)
        self.assertNotIn("VersionSentinel", load)

    def test_system_settings_swift_test_matches_new_contract(self):
        src = read("tests/SystemSettingsTests.swift")
        self.assertIn("testVersionSentinelDoesNotPreBlock", src)
        self.assertNotIn("Blocked build must not load a snapshot", src)


if __name__ == "__main__":
    unittest.main()
