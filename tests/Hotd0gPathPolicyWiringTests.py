# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the hotd0g path policy
(3106 v3.2.14 / Erosion-CN v1.0.19 route plan).

Pins the route discipline:
- Library paths are local-swap ONLY (never Photos — a
  Library path through Photos poisons the shared XPC
  connection on 27.3);
- Containers and Media are Photos ONLY;
- other mobile paths fall back local-swap -> bookmark ->
  fid;
- MobileGestalt's own directory is never a file-grant
  target;
- canonicalization folds `..` before any root check and
  containment is component-boundary exact.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POLICY = ROOT / "LilaShift" / "Hotd0gPathPolicy.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class Hotd0gPathPolicyWiringTests(unittest.TestCase):
    def test_route_discipline(self):
        policy = read(POLICY)
        self.assertIn("case .library:", policy)
        self.assertIn("return isLocalSwapEligible(raw) ? [.localSwap] : []", policy)
        self.assertIn("case .containers, .media:", policy)
        self.assertIn("return [.photos]", policy)
        self.assertIn("return [.localSwap, .bookmark, .fid]", policy)

    def test_mobilegestalt_excluded(self):
        policy = read(POLICY)
        self.assertIn('mobileGestaltRoot = "/private/var/mobile/Library/MobileGestalt"', policy)
        self.assertIn("return !isUnderRoot(path, root: mobileGestaltRoot)", policy)

    def test_canonicalization_before_checks(self):
        policy = read(POLICY)
        self.assertIn("static func canonicalPrivatePath", policy)
        self.assertIn('if component == ".."', policy)
        self.assertIn('path.hasPrefix(rootPath + "/")', policy)


if __name__ == "__main__":
    unittest.main()
