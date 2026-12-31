# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the APFS staging vault
(3106 v3.2.14 mechanism, reimplemented).

Pins the transaction contract:
- staging is a clonefile CoW clone with a copy fallback;
- the current target is renamed to the backup sibling
  before the staged file moves in;
- commit is verified by read-back (byte count + SHA-256)
  and a mismatch rolls the backup back;
- residue from an interrupted transaction is recoverable;
- the mechanism reference is credited in both notice files.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VAULT = ROOT / "LilaShift" / "APFSStagingVault.swift"
NOTICES_MD = ROOT / "THIRD_PARTY_NOTICES.md"
NOTICES_TXT = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"


def read(path):
    return path.read_text(encoding="utf-8")


class APFSStagingVaultWiringTests(unittest.TestCase):
    def test_transaction_shape(self):
        vault = read(VAULT)
        self.assertIn("enum APFSStagingVault", vault)
        self.assertIn('backupSuffix = ".lila-pre-replace-bak"', vault)
        self.assertIn("static func replaceFile(at target:", vault)
        self.assertIn("moveItem(atPath: target, toPath: backup)", vault)
        self.assertIn("moveItem(atPath: staging, toPath: target)", vault)

    def test_clone_with_copy_fallback(self):
        vault = read(VAULT)
        self.assertIn("lila_apfs_clonefile(source, destination, 0) == 0", vault)
        self.assertIn("fm.copyItem(atPath: source, toPath: destination)", vault)

    def test_readback_verification_and_rollback(self):
        vault = read(VAULT)
        self.assertIn("actualHash == expectedHash", vault)
        self.assertIn("static func recoverResidue(around target:", vault)
        self.assertIn("static func residueBackups(under directory:", vault)

    def test_license_credit(self):
        for path in (NOTICES_MD, NOTICES_TXT):
            notices = read(path)
            self.assertIn("3106 v3.2.14", notices)
            self.assertIn("APFSStagingVault.swift", notices)


if __name__ == "__main__":
    unittest.main()
