# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the line-E persistence audit (item 3):
the P-02 probe's persistence self-check.

Pins:
- the fingerprint store exists with record + compare halves,
  hashes values (SHA-256), and persists to the App Group
  defaults keyed by target path;
- the recording hook sits at the ONE unified write entry
  (GestaltFileStore.commitImpl, after the verified readback) —
  not sprinkled across feature pages;
- the probe page compares on open (read-only), lists mismatches
  as suspected system reverts, lands them in the session log,
  and also reports the check inside a full probe run.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class PersistenceFingerprintWiringTests(unittest.TestCase):
    def test_store_shape(self):
        src = read("GestaltX/PersistenceFingerprint.swift")
        for token in ("enum PersistenceFingerprint",
                      "recordMGCacheWrite",
                      "mismatchesAgainstCurrentCache",
                      "sha256Hex",
                      "GestaltKeys.group",
                      "GestaltKeys.devicePath",
                      "recordedAt"):
            self.assertIn(token, src, token)

    def test_recording_hook_at_unified_entry(self):
        doc = read("GestaltX/GestaltDocument.swift")
        hook = "PersistenceFingerprint.recordMGCacheWrite(edited: edited, original: expected.document)"
        self.assertEqual(doc.count(hook), 1)
        # The hook sits after the verified-readback marker inside
        # commitImpl, so a fingerprint only ever describes a
        # write that provably landed.
        verified = doc.index('eventSink("Readback: verified")')
        self.assertGreater(doc.index(hook), verified)

    def test_no_per_page_recording(self):
        # Feature pages must not record fingerprints themselves;
        # the unified entry is the only caller.
        offenders = []
        for source_dir in (ROOT / "GestaltX", ROOT / "LilaShift"):
            for path in source_dir.rglob("*.swift"):
                if path.name in ("PersistenceFingerprint.swift", "GestaltDocument.swift"):
                    continue
                text = path.read_text(encoding="utf-8")
                if "PersistenceFingerprint.recordMGCacheWrite" in text or "PersistenceFingerprint.record(path" in text:
                    offenders.append(path.name)
        self.assertEqual(offenders, [])

    def test_probe_page_compare_and_log(self):
        view = read("GestaltX/AccessProbeView.swift")
        for token in ("PersistenceFingerprint.mismatchesAgainstCurrentCache()",
                      "PersistenceFingerprint.records()",
                      ".onAppear { refreshPersistence() }",
                      "[persistence]",
                      "appendSessionLog"):
            self.assertIn(token, view, token)
        self.assertIn("疑似被系统恢复", view)


if __name__ == "__main__":
    unittest.main()
