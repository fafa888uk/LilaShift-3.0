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
  starts) is a signing-profile problem. The failure key must say
  exactly that — missing Siri entitlement or VoiceShortcuts
  exception, register the App ID with Siri and App Groups — on
  the home device card (via the recorded failure text) and on the
  signing health page (via the last attempt diagnostics), instead
  of the old generic sandbox-escape sentence.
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
MANAGER = ROOT / "LilaShift" / "GestaltManager.swift"
SIGNING_HEALTH = ROOT / "LilaShift" / "SystemTweaksView.swift"
GENERATOR = ROOT / "scripts" / "generate_localization.py"
CATALOG = ROOT / "LilaShift" / "Localizable.xcstrings"

PARENT_GRANT_KEY = (
    "Parent authorization is not in effect: the signing profile "
    "lacks the Siri entitlement or the VoiceShortcuts exception. "
    "Register the App ID with Siri and App Groups enabled, then "
    "sign again.")
PROTECTED_GROUPS_KEY = "Protected App Groups in the final signature: %@"
REGISTRATION_KEY = (
    "Registration requirement: the App ID used for signing must "
    "have Siri and App Groups enabled, or parent authorization "
    "cannot take effect.")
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
    def test_parent_grant_branch_names_the_signing_fix(self):
        mapping = body(read(MANAGER),
                       "private static func mgCacheFailureKey",
                       "static func releaseLiveAccess")
        # The branch is still gated on the -43 code or the race
        # route reporting canRace == false.
        self.assertIn("GXMGTokenError.parentGrant", mapping)
        self.assertIn('diagnostics["canRace"]', mapping)
        self.assertIn(PARENT_GRANT_KEY, mapping)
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
        # uses the same copy as the home device card.
        self.assertIn("GXMGTokenAccess.diagnostics()", note)
        self.assertIn('diagnostics["canRace"] as? Bool', note)
        self.assertIn('L("' + PARENT_GRANT_KEY + '")', note)
        self.assertIn("if let parentGrantNote", view)
        self.assertIn("parentGrantNote = Self.parentGrantFailureNote()", view)

    def test_signing_health_page_states_registration_requirement(self):
        view = read(SIGNING_HEALTH)
        self.assertIn('L("' + REGISTRATION_KEY + '")', view)

    def test_new_copy_is_fully_localized(self):
        generator = read(GENERATOR)
        catalog = json.loads(read(CATALOG))["strings"]
        for key in (PARENT_GRANT_KEY, PROTECTED_GROUPS_KEY,
                    REGISTRATION_KEY):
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
