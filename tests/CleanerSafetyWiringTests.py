# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the cleaner safety depth (T-18):
the 16-entry protected absolute-path blacklist reconciled
entry by entry with the upstream policy, (dev, ino) identity
re-validation between scan and delete, and the three-stage
confirmation gate wired into the batch clean.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POLICY = ROOT / "LilaShift" / "CleanerSafetyPolicy.swift"
ENGINE = ROOT / "LilaShift" / "CacheCleanEngine.swift"
VIEW = ROOT / "LilaShift" / "CacheCleanView.swift"
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"
# Vendored verbatim copy of the upstream policy (provenance in the
# fixture's header): the entry-by-entry reconciliation must run on
# any checkout, including CI runners with no maintainer-local
# research folders (build #115 failed on exactly that).
UPSTREAM = (ROOT / "tests" / "fixtures"
            / "upstream-3106-CleanerSafetyPolicy.swift")


def read(path):
    return path.read_text(encoding="utf-8")


def protected_paths(source):
    block = source.split("protectedAbsolutePaths: [String] = [")[1].split("]")[0]
    return re.findall(r'"(/[^"]+)"', block)


class CleanerSafetyWiringTests(unittest.TestCase):
    def test_blacklist_matches_upstream_entry_by_entry(self):
        upstream = protected_paths(read(UPSTREAM))
        self.assertEqual(len(upstream), 16)
        local = protected_paths(read(POLICY))
        self.assertEqual(local, upstream)

    def test_component_prefix_matching(self):
        policy = read(POLICY)
        self.assertIn("static func hasComponentPrefix(path:", policy)
        self.assertIn('return path.hasPrefix(prefix + "/")', policy)
        self.assertIn("static func isProtectedSystemPath", policy)
        # Raw traversal is refused before canonicalization.
        self.assertIn('rawComponents.contains("..")', policy)

    def test_identity_snapshot_revalidation(self):
        policy = read(POLICY)
        self.assertIn("struct FileIdentitySnapshot: Equatable, Codable", policy)
        self.assertIn("static func captureResolved(atPath", policy)
        self.assertIn("func matchesCurrentPath", policy)
        self.assertIn("st.st_dev == device && st.st_ino == inode", policy)
        engine = read(ENGINE)
        # Scan-time capture inside the lease, pre-clean check.
        self.assertIn("measureAppCacheWithIdentities", engine)
        self.assertIn("CleanerSafetyPolicy.checkTarget(", engine)
        self.assertIn("Identity changed since the scan; skipped for safety.", engine)
        view = read(VIEW)
        self.assertIn("expectedIdentities: scanIdentities[app.bundleID] ?? [:]", view)

    def test_blacklist_wired_into_refusal(self):
        engine = read(ENGINE)
        self.assertIn("CleanerSafetyPolicy.isProtectedSystemPath(targetPath)", engine)
        self.assertIn("The target is on the protected system path list.", engine)

    def test_three_stage_gate(self):
        policy = read(POLICY)
        self.assertIn("final class ConfirmationGate", policy)
        for stage in ("case idle", "case scopeAcknowledged", "case authorized"):
            self.assertIn(stage, policy)
        for method in ("func begin(operationID:", "func acknowledgeScope(operationID:",
                       "func authorize(operationID:"):
            self.assertIn(method, policy)
        view = read(VIEW)
        self.assertIn("cleanGate.begin(operationID: cleanOperationID)", view)
        self.assertIn("cleanGate.acknowledgeScope(operationID: cleanOperationID)", view)
        self.assertIn("cleanGate.authorize(operationID: cleanOperationID)", view)
        # The gate binds to the exact selection.
        self.assertIn('"batch:" + selection.sorted().joined(separator: ",")', view)

    def test_protected_bundles_and_notices(self):
        policy = read(POLICY)
        for bundle in ("com.fafa.lilashift.aurora", "com.apple.springboard",
                       "com.apple.Preferences", "com.apple.PosterBoard"):
            self.assertIn(f'"{bundle}"', policy)
        self.assertIn("CleanerSafetyPolicy.swift", read(NOTICES))


if __name__ == "__main__":
    unittest.main()
