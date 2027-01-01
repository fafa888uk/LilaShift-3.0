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
                      "InstalledAppGroups.defaults(for: .share)",
                      "GestaltKeys.devicePath",
                      "recordedAt"):
            self.assertIn(token, src, token)

    def test_no_hardcoded_group_suite(self):
        # The store must resolve its suite through the really
        # granted group routes, never the source-declared group
        # name: neither re-signing line grants GestaltKeys.group,
        # so a suite named by it silently resolved to nothing.
        src = read("GestaltX/PersistenceFingerprint.swift")
        self.assertNotIn("UserDefaults(suiteName: GestaltKeys.group)", src)
        self.assertNotIn("suiteName: GestaltKeys", src)
        self.assertNotIn("UserDefaults(suiteName:", src)
        # The no-route degradation stays the documented standard
        # defaults fallback, not a fabricated group store.
        self.assertIn("?? .standard", src)

    def test_suite_change_migration_or_explicit_reset_marker(self):
        # P2-4: the store moved to the granted share-route suite;
        # pre-move history must not silently read as "no record".
        # First empty read of the new store either migrates a
        # legacy standard-defaults value in (and removes the old
        # key) or leaves an explicit suite-reset marker.
        src = read("GestaltX/PersistenceFingerprint.swift")
        load = src.split("private static func load()")[1].split("\n    }")[0]
        self.assertIn("UserDefaults.standard.data(forKey: defaultsKey)", load)
        self.assertIn("store.set(data, forKey: defaultsKey)", load)
        self.assertIn("UserDefaults.standard.removeObject(forKey: defaultsKey)", load)
        self.assertIn("suiteResetMarkerKey", src)
        self.assertIn("Persistence.fingerprints.v1.suiteResetAt", src)
        self.assertIn("store.set(Date(), forKey: suiteResetMarkerKey)", load)
        self.assertIn("static var suiteResetMarkedAt", src)
        # Recording real history clears the marker again.
        save = src.split("private static func save(")[1].split("\n    }")[0]
        self.assertIn("store.removeObject(forKey: suiteResetMarkerKey)", save)
        # The migration deliberately does NOT resurrect direct
        # resolution of the source-declared group suite.
        self.assertNotIn("UserDefaults(suiteName:", src)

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
        for path in (ROOT / "GestaltX").rglob("*.swift"):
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
