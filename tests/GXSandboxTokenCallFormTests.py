# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the GXSandboxToken call form.

Codemagic build #33 failed compiling the GestaltX app target at
FacetAccessTier.swift:130:47 with "function produces expected type
'[String]'; did you mean to call it with '()'?" — the six-fix token
ledger merge (463bd16) read `GXSandboxToken.activeTokenPaths` as if it
were a Swift property like Hotd0g's `static var activeTokenPaths`, but
GXSandboxToken is an Objective-C class whose header declares
`+ (NSArray<NSString *> *)activeTokenPaths;`, a class method that Swift
imports as a function. These checks pin the call form on the Swift side
and the method form on the header side so the two cannot drift apart
again silently.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TIER = ROOT / "LilaShift" / "Facet" / "Core" / "FacetAccessTier.swift"
HEADER = ROOT / "LilaShift" / "Splork" / "GXSandboxToken.h"


class GXSandboxTokenCallFormTests(unittest.TestCase):
    def test_swift_side_calls_the_objc_method(self):
        text = TIER.read_text(encoding="utf-8")
        self.assertIn("GXSandboxToken.activeTokenPaths()", text)
        self.assertNotIn("GXSandboxToken.activeTokenPaths)", text)

    def test_header_declares_a_method_not_a_property(self):
        text = HEADER.read_text(encoding="utf-8")
        self.assertIn("+ (NSArray<NSString *> *)activeTokenPaths;", text)


if __name__ == "__main__":
    unittest.main()
