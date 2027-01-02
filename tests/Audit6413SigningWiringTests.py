#!/usr/bin/env python3
"""6.4.13 full-audit round, signing chain (round 1).

Pins the three signing fixes that came out of the end-to-end
paper walk of the field failure (WeChat + single bound profile
+ rename):

1. `verifyExecutables` deduplicates executables: a framework
   dylib is enumerated on its own and also named by the
   framework's Info.plist, and must be counted once.
2. `resolveProtectedComponents` deduplicates protected
   extensions by relative path and removes deepest-first,
   skipping paths already gone: a protected app nested inside
   a protected appex must not make the second removal throw
   NSFileNoSuchFileError after the user confirmed the strip.
3. The engine asserts the selection/readback index alignment
   invariant before signing, and the install path re-runs the
   import device-coverage gate (checkImport) on the exact
   profile set immediately before signWithOutcome.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
ARCHIVE = (ROOT / "GestaltX/Signing/SigningArchive.swift").read_text(encoding="utf-8")
ENGINE = (ROOT / "SigningEngine/Sources/SigningEngine/SigningEngine.swift").read_text(encoding="utf-8")
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class ExecutableDedupTests(unittest.TestCase):
    def test_verify_executables_deduplicates_by_standardized_path(self):
        body = body_of(ARCHIVE, "static func verifyExecutables",
                       "static func readInfoPlist")
        self.assertIn("var executablePaths = Set<String>()", body)
        self.assertEqual(body.count("executablePaths.insert("), 2)
        self.assertIn("executable.standardizedFileURL.path", body)

    def test_strip_deduplicates_and_removes_deepest_first(self):
        body = body_of(ARCHIVE, "static func resolveProtectedComponents",
                       "static func verifyNoProtectedComponents")
        self.assertIn("seenPaths.insert($0.relativePath).inserted", body)
        # Deepest path first so a nested protected app is removed
        # before (or independently of) its protected parent appex.
        self.assertIn('split(separator: "/").count', body)
        # Removal is idempotent: a path already removed as part of
        # its parent is skipped, not thrown on.
        self.assertIn("if fm.fileExists(atPath: directory.path)", body)
        self.assertIn("try fm.removeItem(at: directory)", body)


class EngineAlignmentTests(unittest.TestCase):
    def test_alignment_guard_precedes_signing(self):
        body = ENGINE[ENGINE.index("public static func signWithOutcome"):]
        guard_at = body.index("selected.count == components.count")
        sign_at = body.index("LSSignBundle(app.path")
        self.assertLess(guard_at, sign_at)
        self.assertIn("effectiveIDs.count == components.count", body)


class InstallDeviceGateTests(unittest.TestCase):
    def test_check_import_runs_before_sign_with_outcome(self):
        body = WORKER[WORKER.index("func signAndInstall"):]
        gate_at = body.index("try checkImport(profiles,")
        sign_at = body.index("BundleSigner.signWithOutcome(")
        self.assertLess(gate_at, sign_at)
        # The gate targets the device actually being installed
        # to (the paired device), falling back to the UDID the
        # material was imported for.
        self.assertIn("store.loadPeerDevice()?.udid ?? material.deviceUDID", body)


class CoverageMirrorRemovalTests(unittest.TestCase):
    def test_preflight_lends_no_anchor_verdict(self):
        # The preflight once mirrored single-profile
        # derivation: an uncovered extension borrowed the main
        # component's verdict. That mirror waved through the
        # package the system later refused at install time
        # (2027-01-02 field failure), so it is gone — every
        # component is judged on its own identifier.
        self.assertNotIn("derivationDiagnosis", CENTER)
        self.assertNotIn("status: status(of: anchor)", CENTER)


if __name__ == "__main__":
    unittest.main()
