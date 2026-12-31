# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Batch J: the R2 "false staging" pattern
in R2RegionAutomation and R2OTABlock (same defect as Batch I-1).

FieldDraft's contract is "text starts as the original value's text,
and an unchanged text returns the original object" (pinned by
tests/FieldValuePrecisionTests.swift). A draft built with the
CURRENT value as originalValue plus NEW text therefore stages the
current value whenever the key already exists with a value of the
same kind — a silent no-op that the page then reported as staged.

These checks pin, for both files:
- staging drafts carry NO originalValue;
- staged state is read back from the preview and verified before
  any success is reported, with rollback on mismatch;
- the region automation keeps its post-apply device re-read.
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


class RegionAutomationStagingTests(unittest.TestCase):
    def setUp(self):
        self.src = read("LilaShift/R2RegionAutomation.swift")

    def test_no_original_value_anywhere(self):
        self.assertNotIn(
            "originalValue:", self.src,
            "A draft built with the current value and new text stages "
            "the current value (parsedValue shortcut)")

    def test_stage_helper_builds_draft_without_original_value(self):
        body = function_body(self.src, "private static func stage")
        self.assertIn("FieldDraft(", body)
        self.assertNotIn("originalValue:", body)

    def test_staged_preview_is_verified_before_apply(self):
        self.assertIn("stage-verify-mismatch", self.src,
                      "Staged values must be read back from the preview "
                      "and mismatches must fail before apply")
        body = function_body(self.src, "static func setUSRegion")
        verify_at = body.index("stage-verify-mismatch")
        apply_at = body.index("manager.apply()")
        self.assertLess(verify_at, apply_at,
                        "Preview verification must happen before apply")

    def test_failed_staging_rolls_back(self):
        self.assertIn("private static func rollback", self.src)
        body = function_body(self.src, "private static func rollback")
        self.assertIn("removeField", body)

    def test_post_apply_device_reread_kept(self):
        self.assertIn("GESTALT_REGION_SUCCESS", self.src)
        self.assertIn("verify-mismatch", self.src)


class OTABlockStagingTests(unittest.TestCase):
    def setUp(self):
        self.src = read("LilaShift/R2OTABlock.swift")

    def test_no_original_value_anywhere(self):
        self.assertNotIn(
            "originalValue:", self.src,
            "A draft built with the current value and new text stages "
            "the current value (parsedValue shortcut)")

    def test_set_gestalt_stages_without_original_value(self):
        body = function_body(self.src, "private func setGestalt")
        self.assertIn("FieldDraft(", body)
        self.assertNotIn("originalValue:", body)

    def test_staged_flags_verified_before_success_status(self):
        body = function_body(self.src, "private func setGestalt")
        self.assertIn("gestaltBlocked(in: gestalt.preview", body,
                      "Staged flags must be read back from the preview "
                      "before the page may claim they are staged")
        verify_at = body.index("gestaltBlocked(in: gestalt.preview")
        success_at = body.index("Device flags staged")
        self.assertLess(verify_at, success_at,
                        "Read-back verification must precede the "
                        "success status text")

    def test_failed_staging_rolls_back(self):
        self.assertIn("rollbackGestaltKeys", self.src)
        body = function_body(self.src, "private func rollbackGestaltKeys")
        self.assertIn("removeField", body)

    def test_prefs_layer_readback_verification_kept(self):
        body = function_body(self.src, "static func setPrefsBlocked")
        self.assertIn("prefsBlocked() == blocked", body)


if __name__ == "__main__":
    unittest.main()
