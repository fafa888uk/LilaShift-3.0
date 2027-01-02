# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the splork D-layer read-path fallback.

Pins the integration of GXMGTokenAccess (GestaltX 1.2.0's unified
MobileGestalt cache route) into the formal read path:

- route order (60000005, superseding the original
  worse_query-first pin): inside the race window — iOS 27.3.0,
  patch-aware since the 2027-01-01 version-matrix revision —
  the acquisition dispatches straight to the D layer and never
  enters the worse_query loop — the legacy lease can
  fake-succeed on that OS, holding a scope over the group
  container's own Library/Caches while returning a handle.
  Outside the window (below 27.3, and on 27.3.1, whose stable
  channel field reports show restored) the legacy loop keeps
  its order and call shape, but a granted lease is accepted
  only after the coverage verification (trial-read + plist
  parse of the target file under the held handle) proves it
  reaches the cache; a lease that fails is released and the
  D layer is consulted behind the loop, where Auto on 27.3.1
  tries the legacy query first and keeps the race behind it;
- the D-layer handle is released by the existing release path
  (worse_query_release == sandbox_extension_release, the release
  the GX header specifies);
- a failed acquisition records the specific blocker (no App
  Group / hotd0g parent grant / 27.3 race / consume), and the
  manager surfaces that reason ahead of the direct-container
  inspection's generic note;
- a failed D-layer attempt is negatively cached for a few
  seconds so the access probe cannot re-run a full race on every
  view refresh.
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
BRIDGING = ROOT / "GestaltX" / "GestaltX-Bridging-Header.h"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "GestaltX" / "Localizable.xcstrings"

NO_GROUP_KEY = ("The signed app has no usable App Group. Enable its "
                "App Group capability and sign it again.")
PARENT_RACE_KEY = (
    "Device reading did not get through this time. On iOS 27.3 it "
    "relies on a system parent-authorization race that succeeds "
    "only intermittently, so this failure is not a signing "
    "problem: keep the iPhone unlocked with the screen on and read "
    "again. Re-signing, switching certificates or reinstalling will "
    "not help.")
STABLE_PARENT_KEY = (
    "Device reading did not get through this time. This system "
    "(iOS 27.3.1 or a later 27.3 patch) reads through the stable "
    "route that 27.3.1 restored — not the iOS 27.3 race — so this "
    "failure is not a signing problem: keep the iPhone unlocked "
    "with the screen on and read again. Re-signing, switching "
    "certificates or reinstalling will not help.")
STABLE_RACE_KEY = (
    "Device reading did not get through this time. The stable "
    "route restored in iOS 27.3.1 did not get through, and the "
    "fallback race did not obtain access either: keep the iPhone "
    "unlocked with the screen on and try reading again.")
MISMATCH_KEY = (
    "The signing's application identifier belongs to a different "
    "bundle id, so the system service refused the connection "
    "(error 4097) and device reading cannot start. Reinstall from "
    "the official direct-install page so the installed bundle id "
    "matches the signing; signing again under another mismatched "
    "bundle id fails the same way.")
OLD_PARENT_GRANT_KEY = (
    "Parent authorization is not in effect: the signing profile "
    "lacks the Siri entitlement or the VoiceShortcuts exception. "
    "Register the App ID with Siri and App Groups enabled, then "
    "sign again.")
RACE_KEY = ("The iOS 27.3 MobileGestalt cache race did not obtain "
            "access this time. Under the system limit it succeeds "
            "only intermittently: keep the iPhone unlocked with the "
            "screen on and try reading again.")
CONSUME_KEY = "The kernel refused the sandbox extension token for this path."


def read(path):
    return path.read_text(encoding="utf-8")


class MGCacheReadPathWiringTests(unittest.TestCase):
    def test_bridging_header_exposes_gxmg_token_access(self):
        bridging = read(BRIDGING)
        # Steer 2026-12-23 00:41: the PoC's CacheTokenAccess actions
        # header is deliberately NOT exposed to Swift any more —
        # the formal paths go through the GX access layer only.
        self.assertNotIn('#import "Splork/CacheTokenAccess.h"', bridging)
        self.assertIn('#import "Splork/GXMGTokenAccess.h"', bridging)

    def test_acquire_route_order_matches_60000005_doctrine(self):
        manager = read(MANAGER)
        acquire = manager.split("static func acquireLiveAccess() throws -> Int64 {", 1)[1]
        acquire = acquire.split("static func releaseLiveAccess", 1)[0]
        # The legacy per-group lease loop is intact in shape.
        self.assertIn("var handle = worse_query(target, signedGroup, false, false)", acquire)
        self.assertIn("if handle == -4", acquire)
        # On iOS 27.3+ the D layer is dispatched directly, before
        # the loop is ever entered.
        dispatch_at = acquire.index("if mgCacheRouteRequired")
        loop_at = acquire.index("for signedGroup in signedGroups")
        self.assertLess(dispatch_at, loop_at)
        # Below 27.3 the D layer still sits behind the loop as
        # the fallback (the last dispatch in the function).
        self.assertLess(loop_at,
                        acquire.rindex("acquireMGCacheAccess(target: target)"))
        # A granted legacy lease is no longer accepted on the
        # handle alone: acceptance is gated on the coverage
        # verification, and the unverified one-liner is gone.
        self.assertIn("if leaseCoversCacheTarget() {", acquire)
        self.assertNotIn("if handle >= 0 { clearLiveReadFailure(); return handle }",
                         acquire)

    def test_d_layer_handle_uses_existing_release(self):
        manager = read(MANAGER)
        release = manager.split("static func releaseLiveAccess(_ handle: Int64) {", 1)[1]
        release = release.split("}", 1)[0]
        self.assertIn("worse_query_release(handle)", release)

    def test_d_layer_acquisition_and_negative_cache(self):
        manager = read(MANAGER)
        self.assertIn("GXMGTokenAccess.acquire(forPath: target)", manager)
        self.assertIn("GXMGTokenAccess.diagnostics()", manager)
        # Failed attempts are remembered briefly (5 s window) so the
        # probe cannot re-run a full race on every view refresh.
        self.assertIn("Date().timeIntervalSince(failure.at) < 2", manager)
        # The negative-cache tuple also carries the signed-group
        # evidence (write line, 2026-12-23): the cached failure must
        # replay the detail, not just the key.
        self.assertIn("dLayerFailure = (code: handle, key: key, detail: detail, at: Date())",
                      manager)

    def test_failure_reasons_distinguish_blockers(self):
        manager = read(MANAGER)
        mapping = manager.split("private static func mgCacheFailureKey", 1)[1]
        mapping = mapping.split("\n    }", 1)[0]
        self.assertIn("GXMGTokenError.noGroup", mapping)
        self.assertIn(NO_GROUP_KEY, mapping)
        self.assertIn("GXMGTokenError.consume", mapping)
        self.assertIn(CONSUME_KEY, mapping)
        # Parent grant is read from the attempt diagnostics: on the
        # race route it surfaces as canRace == false, not as its own
        # result code. The copy splits on the provable signature
        # defect (bundle-id mismatch, via Hotd0g.bundleMismatch) and
        # otherwise reports the intermittent race — it must never
        # again blame a missing Siri entitlement / VoiceShortcuts
        # exception (the retired 60000003 copy).
        self.assertIn('diagnostics["mode"]', mapping)
        self.assertIn('diagnostics["canRace"]', mapping)
        self.assertIn("GXMGTokenError.parentGrant", mapping)
        self.assertIn("Hotd0g.bundleMismatch()", mapping)
        self.assertIn(MISMATCH_KEY, mapping)
        self.assertIn(PARENT_RACE_KEY, mapping)
        self.assertNotIn(OLD_PARENT_GRANT_KEY, mapping)
        self.assertIn("GXMGTokenError.raceFailed", mapping)
        self.assertIn(RACE_KEY, mapping)
        # The non-mismatch copy splits on the OS band: on iOS
        # 27.3.1 the stable route is restored, so a failure there
        # is reported as a stable-route failure (parent-grant and
        # race-failed branches alike), never as the 27.3.0 race.
        self.assertIn("mgStableRouteRestored", mapping)
        self.assertIn(STABLE_PARENT_KEY, mapping)
        self.assertIn(STABLE_RACE_KEY, mapping)

    def test_manager_surfaces_specific_reason_first(self):
        manager = read(MANAGER)
        # Home-page note: lease-route reason beats the inspection's.
        note = manager.split("private func updateMobileGestaltAccess", 1)[1]
        note = note.split("func connect(", 1)[0]
        # Write line (2026-12-23): the surfaced note is the combined
        # failure text — localized reason plus the signed-App-Group
        # evidence — not the bare key.
        self.assertIn("DeviceAccessProvider.lastLiveReadFailureText", note)
        self.assertIn("access.unavailableKey.map(AL)", note)
        # Read failure detail: same precedence in connect()'s catch.
        # Write line (2026-12-23): the catch reads the combined
        # failure text (reason + signed-group evidence).
        catch = manager.split("let latestAccess = inspectMobileGestaltAccess()", 1)[1]
        self.assertIn("DeviceAccessProvider.lastLiveReadFailureText", catch)
        self.assertLess(catch.index("lastLiveReadFailureText"),
                        catch.index("latestAccess.unavailableKey"))

    def test_race_failure_key_is_fully_localized(self):
        self.assertIn(RACE_KEY, read(GENERATOR))
        catalog = json.loads(read(CATALOG))["strings"]
        self.assertIn(RACE_KEY, catalog)
        locales = catalog[RACE_KEY]["localizations"]
        self.assertEqual(
            set(locales),
            {"en", "es", "fa", "ja", "ko", "ru", "vi",
             "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"})
        for locale, entry in locales.items():
            with self.subTest(locale=locale):
                self.assertTrue(entry["stringUnit"]["value"].strip())

    def test_stable_band_failure_keys_are_fully_localized(self):
        generator = read(GENERATOR)
        catalog = json.loads(read(CATALOG))["strings"]
        for key in (STABLE_PARENT_KEY, STABLE_RACE_KEY):
            with self.subTest(key=key[:40]):
                self.assertIn(key, generator)
                self.assertIn(key, catalog)
                locales = catalog[key]["localizations"]
                self.assertEqual(
                    set(locales),
                    {"en", "es", "fa", "ja", "ko", "ru", "vi",
                     "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"})
                for locale, entry in locales.items():
                    with self.subTest(locale=locale):
                        self.assertTrue(
                            entry["stringUnit"]["value"].strip())


if __name__ == "__main__":
    unittest.main()
