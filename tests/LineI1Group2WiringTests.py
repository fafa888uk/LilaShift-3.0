# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for Line I1 group 2 (T-05, T-06).

- T-05: the supervision guard only ever PREVENTS switching
  supervision on: enabling requires a genuine MDM enrollment in
  the current file, disabling is always allowed, and the guard
  is enforced inside the profile tool's cloud-config write path
  before any bytes are written.
- T-06: the boot-safety policy classifies keys into
  identity / bootCapability / runtime, newly enabling a boot
  capability requires the verified machine matrix (fail-closed),
  turning one off is always allowed, and the gate is hooked at
  the unified device commit entry.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
AUDIT = ROOT / "LilaShift" / "SupervisionAudit.swift"
PROFILES = ROOT / "LilaShift" / "R2ProfilesTool.swift"
POLICY = ROOT / "LilaShift" / "GestaltBootSafetyPolicy.swift"
DOCUMENT = ROOT / "LilaShift" / "GestaltDocument.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class LineI1Group2WiringTests(unittest.TestCase):
    def test_supervision_guard_direction(self):
        audit = read(AUDIT)
        self.assertIn("enum SupervisionGuard", audit)
        self.assertIn("allowsEnablingSupervision", audit)
        # Disabling is the recovery direction: never blocked.
        self.assertIn("if !requested { return true }", audit)

    def test_supervision_guard_enforced_before_write(self):
        profiles = read(PROFILES)
        guard_at = profiles.index("SupervisionGuard.allows(")
        write_at = profiles.index('for (key, value) in changes { root[key] = NSNumber(value: value) }')
        self.assertLess(guard_at, write_at)

    def test_boot_policy_classification(self):
        policy = read(POLICY)
        for token in ("GestaltBootKeyClass", ".bootCapability", ".identity",
                      ".runtime", "classify", "decideValueWrite"):
            self.assertIn(token, policy)
        # Identity set and capability set from the upstream table.
        self.assertIn('"oYicEKzVTz4/CxxE05pEgQ"', policy)
        self.assertIn('"YlEtTtHlNesRBMal1CqRaA"', policy)
        self.assertIn('"SAGvsp6O6kAQ4fEfDJpC4Q"', policy)

    def test_boot_policy_fail_closed_and_off_always_allowed(self):
        policy = read(POLICY)
        self.assertIn("if !requested { return .allow }", policy)
        # Liquid Glass low-power has no verified machine: the
        # matrix returns false for it unconditionally.
        liquid = policy[policy.index('if key == CapabilityKey.liquidGlassLowPower'):]
        self.assertIn("return false", liquid[:200])

    def test_boot_gate_hooked_at_unified_commit(self):
        document = read(DOCUMENT)
        self.assertIn("GestaltBootSafetyPolicy.validateCommit(", document)
        gate = document.index("GestaltBootSafetyPolicy.validateCommit(")
        impl = document.index("private func commitImpl")
        self.assertGreater(gate, impl)


if __name__ == "__main__":
    unittest.main()
