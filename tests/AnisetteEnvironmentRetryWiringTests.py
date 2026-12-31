# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the anisette -29004 work (line C,
2026-12-29, per SIGNING-FEASIBILITY.md section B).

Pins:
- -29004 is singled out of the generic GrandSlam bucket as a
  named classification (environment mismatch), and -20970 as a
  named unclassified rejection — neither falls through to the
  generic `.grandSlam` case any more;
- -20970 is never auto-retried (its meaning is unverified);
- X-Apple-I-SRL-NO is driven by the identity state
  (`effectiveSerialNumber`), not an unconditional "0" literal,
  and the fallback to "0" lives in exactly one place;
- the -29004 retry is capped by a named constant equal to 1,
  hangs off the existing signInOnce loop and rotates the
  identity through the existing AnisetteClient mutation path —
  no parallel retry flow;
- the user-facing copy in SigningCenter handles both new
  cases and invents no cause for -20970.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIGNING = ROOT / "SigningEngine/Sources/SigningEngine/AppleIDSigning.swift"
CENTER = ROOT / "LilaShift/Signing/SigningCenter.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class AnisetteEnvironmentRetryWiringTests(unittest.TestCase):
    def test_29004_named_classification(self):
        source = read(SIGNING)
        self.assertIn("static let environmentMismatchCode = -29004", source)
        self.assertIn("case environmentMismatch(Int)", source)
        self.assertIn("case environmentMismatchCode:", source)
        self.assertIn("return .environmentMismatch(code)", source)

    def test_20970_named_unclassified(self):
        source = read(SIGNING)
        self.assertIn("static let unclassifiedRejectionCode = -20970", source)
        self.assertIn("case unclassifiedRejection(Int, String)", source)
        self.assertIn("case unclassifiedRejectionCode:", source)
        self.assertIn("return .unclassifiedRejection(code, message)", source)
        # Unverified meaning: the classification comment must say
        # so instead of inventing a cause.
        self.assertIn("meaning is not", source)
        self.assertIn("unclassified Apple rejection code", source)

    def test_20970_is_never_retried(self):
        source = read(SIGNING)
        self.assertNotIn("catch AppleIDError.unclassifiedRejection", source)

    def test_srl_no_comes_from_state_not_literal(self):
        source = read(SIGNING)
        self.assertIn('"X-Apple-I-SRL-NO": state.effectiveSerialNumber', source)
        self.assertNotIn('"X-Apple-I-SRL-NO": "0"', source)
        # The state carries the field and the single fallback.
        self.assertIn("public var serialNumber: String?", source)
        self.assertIn("public var effectiveSerialNumber: String", source)
        self.assertIn('guard let serialNumber, !serialNumber.isEmpty else { return "0" }',
                      source)

    def test_retry_capped_at_exactly_once(self):
        source = read(SIGNING)
        self.assertIn("static let maxEnvironmentMismatchRetries = 1", source)
        self.assertIn(
            "where environmentRetries < Self.maxEnvironmentMismatchRetries",
            source)
        self.assertIn("environmentRetries += 1", source)
        self.assertIn("catch AppleIDError.environmentMismatch", source)

    def test_retry_uses_existing_rotation_path(self):
        source = read(SIGNING)
        # Rotation is an AnisetteClient mutation next to the
        # existing adoptModernIdentity/resetIdentity pair, called
        # from the existing signInOnce loop — no second loop.
        self.assertIn("func rotateIdentity()", source)
        self.assertIn("anisette.rotateIdentity()", source)
        self.assertEqual(source.count("func signInOnce()"), 1)
        self.assertIn('progress("anisette-rotated")', source)

    def test_user_copy_handles_both_new_cases(self):
        center = read(CENTER)
        self.assertIn("case .environmentMismatch(let code):", center)
        self.assertIn("case .unclassifiedRejection(let code, _):", center)
        self.assertIn("环境不匹配", center)
        self.assertIn("未分类的拒绝码", center)


if __name__ == "__main__":
    unittest.main()
