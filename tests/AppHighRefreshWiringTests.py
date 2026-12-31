# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for in-app high refresh (ProMotion).

The app opts out of the iOS 60 Hz cap two ways, and both must
stay wired:

1. Configuration/App-Info.plist carries
   CADisableMinimumFrameDurationOnPhone = true, and the GestaltX
   app target (Debug + Release) builds its Info.plist from that
   file. Without the key, iOS caps the app's own animations and
   display links at 60 Hz on iPhone.
2. RefreshRateHint (a CADisplayLink asking for 80-120 Hz,
   preferred 120) is attached to every primary scroll surface:
   The shared .lilaRefreshRateHint() holds a lease per visible
   scroll surface. A tab switch should retire only the departing
   surface; an overlapping new scroll keeps its own lease.

Nothing here claims a measured frame rate: 120 Hz delivery is
decided by the system and can only be proven on a device.
"""
import plistlib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP_PLIST = ROOT / "Configuration" / "App-Info.plist"
PROJECT = ROOT / "GestaltX.xcodeproj" / "project.pbxproj"
GLOBAL_REFRESH = ROOT / "GestaltX" / "GlobalRefreshView.swift"
HOME_VIEW = ROOT / "GestaltX" / "AuroraHomeView.swift"
BEAUTIFY_CENTER = ROOT / "GestaltX" / "BeautifyCenter.swift"
TOOLS_VIEW = ROOT / "GestaltX" / "AuroraToolDirectory.swift"
ROOT_VIEW = ROOT / "GestaltX" / "AuroraRootView.swift"
STUDIO_VIEW = ROOT / "GestaltX" / "WallpaperLibraryViews.swift"
NETWORK_VIEW = ROOT / "GestaltX" / "NetworkHub" / "NetworkHubView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class PromotionOptInWiringTests(unittest.TestCase):
    def test_app_plist_opts_out_of_the_60hz_cap(self):
        with APP_PLIST.open("rb") as handle:
            info = plistlib.load(handle)
        self.assertIs(info.get("CADisableMinimumFrameDurationOnPhone"), True)

    def test_app_target_builds_from_the_shared_plist(self):
        # Debug and Release of the GestaltX app target both name
        # the shared plist; the generated file alone would drop
        # the key (and every other hand-maintained entry).
        project = read(PROJECT)
        self.assertEqual(
            project.count('INFOPLIST_FILE = "Configuration/App-Info.plist"'), 2)


class RefreshRateHintWiringTests(unittest.TestCase):
    def test_hint_requests_80_to_120_preferred_120(self):
        source = read(GLOBAL_REFRESH)
        # The FPS meter link and the hint link both ask for the
        # full range; neither may hard-lock a single rate.
        self.assertEqual(
            source.count("minimum: 80, maximum: 120, preferred: 120"), 2)
        self.assertIn("final class RefreshRateHint", source)
        self.assertIn("link.preferredFrameRateRange = CAFrameRateRange(", source)

    def test_shared_modifier_releases_on_idle_and_disappear(self):
        source = read(GLOBAL_REFRESH)
        self.assertIn("func lilaRefreshRateHint()", source)
        modifier = source[source.index("LilaRefreshRateHintModifier"):]
        self.assertIn("RefreshRateHint.shared.activate(owner)", modifier)
        self.assertIn("phase == .idle || phase == .tracking", modifier)
        self.assertIn("RefreshRateHint.shared.release(owner)", modifier)
        self.assertIn(".onDisappear { RefreshRateHint.shared.release(owner) }", modifier)
        self.assertIn("if owners.isEmpty { stopLink() }", source)
        self.assertIn("self?.suspend(.inactive)", source)
        self.assertIn("self.suspend(.limited)", source)
        self.assertIn("guard highRefresh || recording else { return }", source)
        self.assertIn("sample?.split()", source)

    def test_tab_roots_attach_the_hint(self):
        for path in (TOOLS_VIEW, ROOT_VIEW, STUDIO_VIEW, NETWORK_VIEW):
            self.assertIn(".lilaRefreshRateHint()", read(path),
                          msg=f"{path.name} lost the refresh-rate hint")

    def test_heavy_lists_share_a_single_owner_aware_modifier(self):
        for path in (HOME_VIEW, BEAUTIFY_CENTER, ROOT / "GestaltX/W8ResourceMonitorView.swift",
                     ROOT / "GestaltX/FunTools/FontInstallerView.swift",
                     ROOT / "GestaltX/SideloadUpdateView.swift"):
            source = read(path)
            self.assertEqual(1, source.count(".lilaRefreshRateHint()"), path.name)
            self.assertNotIn("RefreshRateHint.shared.release()", source)
        self.assertIn("W8ScrollCadenceSection()", read(ROOT / "GestaltX/W8ResourceMonitorView.swift"))

    def test_no_legacy_frame_rate_cap_api_remains(self):
        # preferredFramesPerSecond is the pre-iOS 15 way to cap a
        # display link; nothing in the app target may reintroduce
        # it (or any other sub-120 ceiling) behind the hint.
        for path in (ROOT / "GestaltX").rglob("*.swift"):
            self.assertNotIn("preferredFramesPerSecond", read(path),
                             msg=f"{path.name} caps a display link")


if __name__ == "__main__":
    unittest.main()
