# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the clean-room Custom Resolution
feature (experimental).

Pins the safety invariants from the ResSet 27 evaluation report
so a merge cannot silently weaken them:
- the write path is exactly two keys in the IOMobileGraphicsFamily
  preferences plist, through LilaShift's own channel (GX lease +
  Hotd0g token file I/O), verified by read-back;
- the three mandatory guards exist in code: pre-write backup
  with restore-from-backup (never a blind delete when a backup
  exists), the 50%-150% native band on top of the absolute
  bounds, and the 90-second post-apply confirmation watchdog
  armed on apply and checked at app launch;
- the page is sentinel-gated, shows Native vs read-back Current,
  and is reachable as page.customResolution next to
  page.globalRefresh;
- no ResSet27 code is copied: the notices record it as a
  mechanism reference only.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "GestaltX" / "ResolutionEngine.swift"
VIEW = ROOT / "GestaltX" / "ResolutionView.swift"
CATALOG = ROOT / "GestaltX" / "FeatureCatalog.swift"
DESTINATION = ROOT / "GestaltX" / "AuroraDestination.swift"
HOST = ROOT / "GestaltX" / "AuroraClassicPageHost.swift"
DIRECTORY = ROOT / "GestaltX" / "AuroraToolDirectory.swift"
ROOTVIEW = ROOT / "GestaltX" / "AuroraRootView.swift"
APPDIRS = ROOT / "GestaltX" / "AppDirectories.swift"
TUTORIALS = ROOT / "GestaltX" / "FeatureTutorials.json"
NOTICES = ROOT / "GestaltX" / "Licenses" / "ThirdPartyNotices.txt"


def read(path):
    return path.read_text(encoding="utf-8")


class ResolutionWiringTests(unittest.TestCase):
    def test_engine_writes_only_the_two_canvas_keys_via_own_channel(self):
        engine = read(ENGINE)
        self.assertIn("/private/var/mobile/Library/Preferences/"
                      "com.apple.iokit.IOMobileGraphicsFamily.plist", engine)
        self.assertIn('canvasWidthKey = "canvas_width"', engine)
        self.assertIn('canvasHeightKey = "canvas_height"', engine)
        # LilaShift's own access: GX lease + Hotd0g token I/O.
        self.assertIn("GXCustomizationAccess.withLease", engine)
        for token in ("Hotd0g.readOptional", "Hotd0g.write",
                      "Hotd0g.writeCreating", "Hotd0g.remove"):
            self.assertIn(token, engine)
        # No upstream file-I/O bridge or bookmark route.
        self.assertNotIn("Hotd0gBridge", engine)
        self.assertNotIn("CloudDocs", engine)
        self.assertNotIn("bookmark", engine.lower())

    def test_apply_verifies_by_readback_and_restores_on_mismatch(self):
        engine = read(ENGINE)
        self.assertIn("guard currentOverride() == size", engine)
        self.assertIn("_ = restoreFromBackup()", engine)
        self.assertIn("ResolutionWatchdogStore.arm(size: size)", engine)

    def test_guard_bands_are_pinned(self):
        engine = read(ENGINE)
        # Absolute bounds from the public mechanism.
        self.assertIn("absoluteWidth = 320...4096", engine)
        self.assertIn("absoluteHeight = 480...4096", engine)
        # The relative native band: 50%-150%, no bypass verdict.
        self.assertIn("minimumNativeFraction = 0.5", engine)
        self.assertIn("maximumNativeFraction = 1.5", engine)
        self.assertIn("guard verdict == .acceptable", engine)
        # Aspect warning threshold (report: >2% needs a warning
        # and second confirmation).
        self.assertIn("aspectDeviationWarning = 0.02", engine)
        self.assertIn("needsAspectWarning", read(VIEW))

    def test_backup_before_write_and_restore_from_backup(self):
        engine = read(ENGINE)
        self.assertIn("try backupBeforeWrite()", engine)
        self.assertIn("targetExisted", engine)
        self.assertIn("existingBackup()", engine)
        # First backup wins: later applies must not overwrite the
        # true original.
        self.assertIn("if existingBackup() != nil { return }", engine)
        # Restore puts the backup bytes back and verifies them.
        self.assertIn("let data = try Data(contentsOf: backupFile)", engine)
        self.assertIn("guard restored == data", engine)
        # Backup lives in the app's own storage.
        self.assertIn("AppDirectories.resolutionStorage", engine)
        self.assertIn("GestaltX/Resolution", read(APPDIRS))

    def test_watchdog_policy_and_launch_hook(self):
        engine = read(ENGINE)
        # 90-second confirmation window, persisted across the
        # respring (UserDefaults), evaluated as a pure function.
        self.assertIn("confirmWindow: TimeInterval = 90", engine)
        self.assertIn("ResolutionWatchdogStore", engine)
        self.assertIn("case expired", engine)
        view = read(VIEW)
        self.assertIn("ResolutionWatchdogCenter", view)
        self.assertIn("ResolutionEngine.restoreNative()", view)
        # The root view starts the window on the first launch
        # after applying and hosts the prompt.
        root = read(ROOTVIEW)
        self.assertIn("ResolutionWatchdogCenter.shared.noteAppLaunched()", root)
        self.assertIn("ResolutionWatchdogPrompt()", root)

    def test_view_honesty_native_readback_and_gating(self):
        view = read(VIEW)
        # Native comes from the panel itself.
        self.assertIn("UIScreen.main.nativeBounds", view)
        # Current state is a read-back, refreshed on appear.
        self.assertIn("ResolutionEngine.currentOverride()", view)
        # Blocked builds get no actions.
        self.assertIn("VersionSentinel.gatesFunction(sentinel)", view)
        self.assertIn("Custom resolution is unavailable on this iOS version.", view)
        # Experimental + 27.3-unverified labelling is on the page.
        self.assertIn("Experimental feature.", view)
        self.assertIn("iOS 27.3 writability of this channel is not verified yet.", view)
        # Aspect lock uses the guard's companion-value math.
        self.assertIn("ResolutionGuard.lockedHeight", view)
        self.assertIn("ResolutionGuard.lockedWidth", view)

    def test_entry_wiring_next_to_global_refresh(self):
        self.assertIn('page(id: "page.customResolution"', read(CATALOG))
        self.assertIn("case customResolution", read(DESTINATION))
        self.assertIn("case .customResolution: ResolutionView", read(HOST))
        directory = read(DIRECTORY)
        # Same tool group as Global High Refresh, immediately
        # after it (refresh-rate / resolution pair).
        self.assertIn('"page.globalRefresh", "page.customResolution"', directory)

    def test_tutorial_covers_use_side_effects_and_rescue(self):
        data = json.loads(read(TUTORIALS))
        entry = data["tutorials"]["page.customResolution"]
        blob = entry["purpose"] + "\n" + "\n".join(entry["steps"]) \
            + "\n" + entry["expected"] + "\n" + entry["troubleshooting"]
        for token in ("canvas_width", "备份", "50%–150%", "90 秒",
                      "灵动岛", "状态栏", "恢复原生", "未实测",
                      "com.apple.iokit.IOMobileGraphicsFamily.plist"):
            self.assertIn(token, blob)

    def test_notices_record_mechanism_reference_only(self):
        notices = read(NOTICES)
        self.assertIn("ResSet27", notices)
        self.assertIn("copies NO ResSet27 code", notices)
        self.assertIn("ResolutionEngine.swift", notices)


if __name__ == "__main__":
    unittest.main()
