# SPDX-License-Identifier: GPL-3.0-only
"""FacetToolHost: the availability gate stays for real
devices, and UI tests (where no Facet channel can exist)
render the tool so its own controls can be exercised — the
LilaUITesting precedent used for popup suppression. CI build
6b2c3c07: the host-gated Samae preset page could never show
its name field in the simulator, by design of the gate."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class FacetHostUITestBypassTests(unittest.TestCase):
    def test_gate_and_bypass_both_present(self):
        source = read("LilaShift/Facet/App/FacetModule.swift")
        # The gate itself is untouched.
        self.assertIn("switch module.availability(for: probePath)", source)
        self.assertIn("case .available:", source)
        self.assertIn("case .unavailable(let reason):", source)
        # The bypass renders the content under UI testing only.
        self.assertIn("if LilaUITesting.isActive", source)
        self.assertLess(source.index("if LilaUITesting.isActive"),
                        source.index("switch module.availability(for: probePath)"))


if __name__ == "__main__":
    unittest.main()
