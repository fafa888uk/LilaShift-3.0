# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Batch I: R2 local/device isolation and
backup deletion protection (LS-AUDIT-0011/0012 follow-ups).

The Swift behaviour tests live in tests/SiriCapabilityTests.swift
(R2IdentityBackupStoreTests) and tests/BackupDeletionTests.swift
(BackupDeletionProtectionTests) and need Xcode; these checks run
anywhere and pin the safety invariants a merge must not silently
drop:

- the R2 page's staging drafts carry NO originalValue (FieldDraft
  returns the original object when the text is unchanged, so a
  draft built with the current value plus new text staged the
  CURRENT identity values while reporting success);
- the R2 identity backup store is tri-state (missing / loaded /
  unreadable) and its save requires the read-only detection key
  and never overwrites an existing backup file;
- the R2 two-stage flow is gated to live device documents and
  stages atomically with read-back verification;
- BackupsViews deletion consults the LegacyAI deletion
  protection, which reads the experiment record through the
  typed store reader (never the load()-based manager property).
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function_body(source, signature):
    """Return the brace-balanced body following `signature`."""
    start = source.index(signature)
    brace = source.index("{", start)
    depth = 0
    for i in range(brace, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if depth == 0:
                return source[brace:i + 1]
    raise AssertionError("unbalanced braces after " + signature)


class R2StagingDraftTests(unittest.TestCase):
    def test_stage_draft_carries_no_original_value(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        self.assertNotIn("originalValue: extra[key]", r2,
                         "A draft built with the current value and new text "
                         "stages the current value (parsedValue shortcut)")
        self.assertIn("FieldDraft(originalKey: key, key: key, kind: kind, text: text)", r2)

    def test_staging_is_atomic_with_readback_verification(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        self.assertIn("stageAtomically", r2)
        self.assertIn("stagingVerificationFailed", r2)
        body = function_body(r2, "private func stageAtomically")
        self.assertIn("reversed()", body, "Rollback walks touched keys in reverse")
        self.assertIn("removeField", body, "Rollback removes keys that were absent before")


class R2IdentityBackupStoreTests(unittest.TestCase):
    def test_store_is_tri_state(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        self.assertIn("enum R2IdentityBackupStatus", r2)
        self.assertIn("case unreadable", r2)
        self.assertIn("static func status(at", r2)

    def test_save_requires_proven_identity_and_never_overwrites(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        body = function_body(r2, "static func save(from extra")
        self.assertIn("verifiedDetectedProductType", body,
                      "The backup may only record an identity proven by the read-only detection key")
        self.assertIn("backupAlreadyExists", body)
        self.assertIn("backupUnreadable", body)
        self.assertIn("recordedIdentityKeys", body)

    def test_verified_detection_has_no_writable_fallback(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        body = function_body(r2, "static func verifiedDetectedProductType")
        self.assertIn("detectedProductTypeKey", body)
        self.assertNotIn("productTypeKey]", body.replace("detectedProductTypeKey]", ""),
                         "The proven detection must not fall back to the writable identity key")


class R2DeviceLocalIsolationTests(unittest.TestCase):
    def test_two_stage_flow_is_gated_to_device_documents(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        self.assertIn("sourceIsDevice", r2)
        for signature in ("private func stageSpoof", "private func restoreIdentity"):
            body = function_body(r2, signature)
            self.assertIn("localDocument", body,
                          signature + " must refuse a locally opened file")

    def test_restore_prevalidates_every_identity_key(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        body = function_body(r2, "private func restoreIdentity")
        self.assertIn("inconsistentBackup", body,
                      "A key with neither a recorded value nor an absent mark must refuse the restore")
        self.assertIn("modelNumberKey", body,
                      "The restore cross-checks the recorded model number, not the product type alone")

    def test_blockers_are_precomputed_for_the_ui(self):
        r2 = read("LilaShift/R2SiriAISpoof.swift")
        self.assertIn("private var stageBlocker", r2)
        self.assertIn("private var restoreBlocker", r2)


class BackupDeletionProtectionWiringTests(unittest.TestCase):
    def test_protection_reads_the_typed_store(self):
        backups = read("LilaShift/BackupsViews.swift")
        self.assertIn("enum BackupDeletionProtection", backups)
        self.assertIn("LegacyAIExperimentStore.read()", backups,
                      "Protection must use the typed read; load() reports corruption as no record")
        body = function_body(backups, "static func blocker(for record: BackupRecord,")
        self.assertIn("preWriteBackupID", body)
        self.assertIn(".rolledBack", body)
        self.assertIn("record.source == .device", body,
                      "When the record is unreadable, only device backups stay protected")

    def test_every_delete_entry_consults_the_protection(self):
        backups = read("LilaShift/BackupsViews.swift")
        self.assertGreaterEqual(backups.count("deletionBlocker"), 4,
                                "Card controls, swipe action and the delete action all consult the blocker")
        body = function_body(backups, "private func delete(_ record: BackupRecord)")
        self.assertIn("BackupDeletionProtection.blocker", body,
                      "The delete action re-checks with a fresh read before deleting")
        self.assertLess(body.index("BackupDeletionProtection.blocker"),
                        body.index("model.deleteBackup"),
                        "The protection check runs before any deletion")
        self.assertIn("deletionNotice", backups,
                      "A blocked delete surfaces the real reason instead of failing silently")


if __name__ == "__main__":
    unittest.main()
