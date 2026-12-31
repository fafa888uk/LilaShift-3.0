"""Wiring checks for the full-feature support badges (item 16).

Badges must come from one computed source (FeatureSupport
Center + Resolver over the gate and the annotation system),
never from per-page labels; unreadable features land on the
grey unverified state; the kernel class reads its registry
from the hard-line table and its range is 27.0-27.2.1; the
centre recomputes when signing material or defaults change;
all three surfaces render the shared badge view and the
tools page has the available-only filter.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


CORE = read("GestaltX/FeatureSupport.swift")


class FeatureSupportTests(unittest.TestCase):
    def test_six_states_exist(self):
        for token in ("case available", "case experimental",
                      "case unsupported(requirement: String)",
                      "case actionable(PrerequisiteAction)",
                      "case kernelChannel(active: Bool)", "case unverified"):
            self.assertIn(token, CORE)

    def test_experimental_annotation_keeps_its_own_state(self):
        # The annotation path: the .experimental branch (the
        # one right before .unavailable in the availability
        # switch) resolves to the experimental state, never
        # to plain available.
        self.assertIn("return .experimental\n        case .unavailable:",
                      CORE)
        # A gate pass must not launder it either: gate
        # .available still defers to an experimental
        # annotation, while the gate vetoes keep outranking.
        self.assertIn(
            "annotation?.availability == .experimental\n"
            "                    ? .experimental : .available",
            CORE)
        # Badge copy and dot follow the existing style:
        # its own label, the caution dot colour.
        self.assertIn('LilaCopy.localized("实验功能", "Experimental")', CORE)
        self.assertIn("case .experimental: return LilaColors.warning", CORE)

    def test_kernel_registry_comes_from_hard_lines(self):
        self.assertIn("CapabilityHardLines.all.first(where:", CORE)
        self.assertIn('"system-font-effect-window"', CORE)
        self.assertIn('kernelRangeText = "iOS 27.0–27.2.1"', CORE)

    def test_kernel_range_bounds(self):
        self.assertIn("if minor == 2 { return patch <= 1 }", CORE)

    def test_undetermined_maps_to_unverified(self):
        self.assertIn("case .undetermined:\n            return .unverified", CORE)
        self.assertIn("guard let annotation else { return .unverified }", CORE)

    def test_recompute_triggers(self):
        self.assertIn("SigningCenter.shared.$overview", CORE)
        self.assertIn("UserDefaults.didChangeNotification", CORE)
        self.assertIn("diagnostics.objectWillChange", CORE)

    def test_automatic_device_facts(self):
        self.assertIn("ProcessInfo.processInfo.operatingSystemVersion", CORE)

    def test_surfaces_render_shared_badge(self):
        self.assertIn("FeatureSupportBadgeView(featureID: feature.id)",
                      read("GestaltX/AuroraToolDirectory.swift"))
        self.assertIn("FeatureSupportBadgeView(featureID: entry.id)",
                      read("GestaltX/AuroraHomeView.swift"))
        self.assertIn("FeatureSupportBadgeView(featureID: feature.id)",
                      read("GestaltX/AuroraClassicPageHost.swift"))
        self.assertIn("FeatureSupportBadgeView(featureID: feature.id)",
                      read("GestaltX/AuroraDesignSystem.swift"))

    def test_available_only_filter(self):
        directory = read("GestaltX/AuroraToolDirectory.swift")
        self.assertIn('accessibilityIdentifier("aurora-tools-available-only")', directory)
        self.assertIn("support.state(for: $0.id) == .available", directory)

    def test_centre_injected_at_root(self):
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn(".environmentObject(supportCenter)", root)
        self.assertIn("FeatureSupportCenter(", root)


if __name__ == "__main__":
    unittest.main()
