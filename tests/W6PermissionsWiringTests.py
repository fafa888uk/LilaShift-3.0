# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 2: permission self-lock
diagnosis (W-04), one-tap chmod repair (W-05) and the general
chmod editor (audit 2-39).

Pins:
- diagnosis is computed from the stat mode bits and the
  process's effective uid/gid class, and names the exact bit to
  add;
- a real open probe grounds the diagnosis in the actual errno;
- chmod records the original mode in the operation log BEFORE
  changing anything, and verifies by lstat read-back;
- the editor offers both the nine rwx toggles and an octal
  field, and is reachable from the viewer hub.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PERMS = ROOT / "LilaShift" / "W6Permissions.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6PermissionsWiringTests(unittest.TestCase):
    def test_diagnosis_from_stat_bits_and_class(self):
        src = read(PERMS)
        self.assertIn("W6PermissionDiagnosis.diagnose", src)
        self.assertIn("geteuid()", src)
        self.assertIn("getegid()", src)
        self.assertIn("suggestedMode", src)
        self.assertIn("permission is missing — add bit", src)

    def test_probe_is_a_real_open(self):
        src = read(PERMS)
        self.assertIn("open(path, O_RDONLY)", src)
        self.assertIn("readErrno", src)

    def test_chmod_logs_original_then_verifies_readback(self):
        src = read(PERMS)
        apply = src[src.index("static func apply"):]
        log_at = apply.index('W6OperationLog.record(\n            action: "chmod"')
        chmod_at = apply.index("chmod(path, mode_t(newMode))")
        verify_at = apply.index("readbackMismatch")
        self.assertLess(log_at, chmod_at)
        self.assertLess(chmod_at, verify_at)
        self.assertIn('action: "chmod-verified"', src)

    def test_editor_has_toggles_and_octal(self):
        src = read(PERMS)
        self.assertIn("W6PermissionEditorView", src)
        self.assertIn('TextField("0644", text: $octalText)', src)
        self.assertIn("Int(text, radix: 8)", src)
        self.assertIn("Fix Permissions in One Tap", src)

    def test_hub_registers_permissions(self):
        self.assertIn("W6PermissionEditorView(url: url)", read(HUB))


if __name__ == "__main__":
    unittest.main()
