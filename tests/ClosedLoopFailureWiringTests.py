# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the 60000003 closed-loop repairs.

The line-by-line diff against upstream GestaltX 1.2.4 showed the
ported GXMGTokenAccess/GXHotd0gAccess/worse_query code is
algorithm-identical to the standalone app that reads and writes
fine on the same device and iOS build, so the failure lives in
the trigger conditions around the port, not in the algorithm.
Three repairs, all in LilaShift's own Swift layer (the upstream
GX*.m / worse_query.m files are deliberately untouched):

- A parent grant that never took effect (result -43, or the race
  route with canRace == false, which means the race never even
  starts) gets a dedicated failure key on the home device card
  (via the recorded failure text) and on the signing health page
  (via the last attempt diagnostics), instead of the old generic
  sandbox-escape sentence. The 60000003 version of that key
  called it a signing-profile problem — missing Siri entitlement
  or VoiceShortcuts exception, re-register the App ID with Siri
  and App Groups. Field evidence overturned that reading
  (60000049): canRace == false also fires intermittently on
  fully-enabled partner signatures, because on iOS 27.3 the read
  is a probabilistic parent-authorization race, and the attempt
  diagnostics carry no missing-entitlement evidence. The key now
  splits on the one provable signature defect — a bundle-id
  mismatch, refused by siriactionsd with 4097 — and otherwise
  splits on the OS band: the intermittent race on 27.3, a
  stable-route failure on 27.3.1 (whose release restored the
  stable route; the version-matrix revision). Either way it
  says re-signing will not help. These tests pin the split.
- The protected-group refusal (-47) must name the protected
  groups from the attempt diagnostics, not just describe them.
- The live-access probe is throttled: views re-evaluate it on
  every refresh, and each full acquisition disturbs the race's
  container state (an interrupted swap leaves a backup the next
  entry recovery check refuses), so the verdict is replayed for
  a few seconds and any success clears the cache at once. (The
  GX layer exposes no swap-cleanup entry point, so no cleanup
  call is wired here — the throttle is the mitigation that lives
  in LilaShift's own layer.)
"""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANAGER = ROOT / "GestaltX" / "GestaltManager.swift"
SIGNING_HEALTH = ROOT / "GestaltX" / "SystemTweaksView.swift"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "GestaltX" / "Localizable.xcstrings"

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
LIBRARY_KEY = (
    "The system container manager component is unavailable on "
    "this build (its symbols are missing), so device reading "
    "cannot start. This is a system limitation, not a signing "
    "problem; re-signing, switching certificates or reinstalling "
    "will not help.")
LEGACY_KEY = (
    "The stable (legacy) query route did not produce an access "
    "token on this system, so device reading cannot start. Keep "
    "the iPhone unlocked with the screen on and read again; "
    "re-signing, switching certificates or reinstalling will not "
    "help.")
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
PROTECTED_GROUPS_KEY = "Protected App Groups in the final signature: %@"
REGISTRATION_KEY = (
    "Registration note: device reading can only start when the "
    "signing's application identifier matches the installed bundle "
    "id — a mismatch is refused by the system service (error 4097). "
    "On iOS 27.3 the read is a race that succeeds only "
    "intermittently, even with every App ID capability enabled; "
    "iOS 27.3.1 restored the stable reading route.")
OLD_GENERIC_KEY = "Could not obtain access through the hotd0g sandbox escape."
ALL_LOCALES = {"en", "es", "fa", "ja", "ko", "ru", "vi",
               "zh-Hans", "zh-Hant-HK", "zh-Hant-TW"}


def read(path):
    return path.read_text(encoding="utf-8")


def body(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class ClosedLoopFailureWiringTests(unittest.TestCase):
    def test_parent_grant_branch_splits_on_signature_evidence(self):
        mapping = body(read(MANAGER),
                       "private static func mgCacheFailureKey",
                       "static func releaseLiveAccess")
        # The branch is still gated on the -43 code or the race
        # route reporting canRace == false.
        self.assertIn("GXMGTokenError.parentGrant", mapping)
        self.assertIn('diagnostics["canRace"]', mapping)
        # The copy splits on the one provable signature defect —
        # a bundle-id mismatch (4097) — and otherwise reports the
        # intermittent parent-authorization race. The retired
        # 60000003 copy, which blamed a missing Siri entitlement /
        # VoiceShortcuts exception and sent the user back to
        # re-register and re-sign, must not return.
        self.assertIn("Hotd0g.bundleMismatch()", mapping)
        self.assertIn(MISMATCH_KEY, mapping)
        self.assertIn(PARENT_RACE_KEY, mapping)
        # On iOS 27.3.1 the stable route is restored, so the
        # non-mismatch copy splits on the OS band there too.
        self.assertIn("mgStableRouteRestored", mapping)
        self.assertIn(STABLE_PARENT_KEY, mapping)
        self.assertNotIn(OLD_PARENT_GRANT_KEY, mapping)
        # The generic escape sentence no longer stands in for the
        # parent-grant blocker in the manager's mapping (the Facet
        # pages keep their own use of it).
        self.assertNotIn(OLD_GENERIC_KEY, mapping)

    def test_protected_group_evidence_names_the_groups(self):
        evidence = body(read(MANAGER),
                        "private static func mgCacheGroupEvidence",
                        "private static func mgCacheFailureKey")
        self.assertIn("GXMGTokenError.protectedGroup", evidence)
        self.assertIn('diagnostics["protectedGroups"]', evidence)
        self.assertIn('L("Protected App Groups in the final signature: %@")',
                      evidence)
        # The -47 evidence is produced before the no-group /
        # parent-grant guard can return nil for other blockers.
        self.assertLess(evidence.index("GXMGTokenError.protectedGroup"),
                        evidence.index("GXMGTokenError.noGroup"))

    def test_probe_verdict_is_throttled_and_cleared_on_success(self):
        manager = read(MANAGER)
        probe = body(manager,
                     "static var liveAccessAvailable: Bool",
                     "static func publicProfile")
        self.assertIn("liveProbeVerdict", probe)
        self.assertIn("Date().timeIntervalSince(probe.at) < 2", probe)
        # A fresh probe still runs the real acquisition, and its
        # verdict is stored only after the run.
        self.assertIn("try? acquireLiveAccess()", probe)
        self.assertLess(probe.index("try? acquireLiveAccess()"),
                        probe.index("liveProbeVerdict = (available: verdict"))
        clear = body(manager,
                     "private static func clearLiveReadFailure",
                     "private static func signedGroupEvidence")
        self.assertIn("liveProbeVerdict = nil", clear)

    def test_signing_health_page_surfaces_parent_grant_state(self):
        view = read(SIGNING_HEALTH)
        note = body(view,
                    "private static func parentGrantFailureNote",
                    "private static func currentVerdict")
        # The note is read from the D layer's own last-attempt
        # diagnostics (public accessor, no upstream change) and
        # uses the same evidence-split copy as the home device
        # card: bundle-id mismatch (4097) when the signature
        # proves it, the intermittent race otherwise — never the
        # retired missing-entitlement copy.
        self.assertIn("GXMGTokenAccess.diagnostics()", note)
        self.assertIn('diagnostics["canRace"] as? Bool', note)
        self.assertIn("Hotd0g.bundleMismatch()", note)
        self.assertIn('L("' + MISMATCH_KEY + '")', note)
        self.assertIn('L("' + PARENT_RACE_KEY + '")', note)
        self.assertIn('L("' + STABLE_PARENT_KEY + '")', note)
        self.assertIn("stableRouteRestored", note)
        self.assertNotIn(OLD_PARENT_GRANT_KEY, note)
        self.assertIn("if let parentGrantNote", view)
        self.assertIn("parentGrantNote = Self.parentGrantFailureNote()", view)

    def test_signing_health_page_states_registration_note(self):
        view = read(SIGNING_HEALTH)
        self.assertIn('L("' + REGISTRATION_KEY + '")', view)

    def test_new_copy_is_fully_localized(self):
        generator = read(GENERATOR)
        catalog = json.loads(read(CATALOG))["strings"]
        for key in (PARENT_RACE_KEY, STABLE_PARENT_KEY, MISMATCH_KEY,
                    PROTECTED_GROUPS_KEY, REGISTRATION_KEY, LIBRARY_KEY,
                    LEGACY_KEY):
            with self.subTest(key=key[:40]):
                self.assertIn(key, generator)
                self.assertIn(key, catalog)
                locales = catalog[key]["localizations"]
                self.assertEqual(set(locales), ALL_LOCALES)
                for locale, entry in locales.items():
                    with self.subTest(locale=locale):
                        self.assertTrue(
                            entry["stringUnit"]["value"].strip())


if __name__ == "__main__":
    unittest.main()
