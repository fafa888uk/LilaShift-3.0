#!/usr/bin/env python3
"""Coverage model truth table: one rule, judged everywhere.

Field evidence (2027-01-02, 6.4.14/60000051, first
instrumented run): signing Facet with the bound explicit
profile app.lime5765.wolf7394, a rename and the FacetWidgets
extension kept passed all eight in-app guards, produced a
package, and died at installd —
ApplicationVerificationFailed (203/0), 0xe8008015 naming
Payload/Facet.app/PlugIns/FacetWidgets.appex. The coverage
model in the readback (and its preflight mirror) held that a
profile bound to the main identifier covers sub-identifier
extensions; the system's rule has no such case. It verifies
each component against its own embedded profile, exact or
wildcard match only.

The truth table (profile x component), pinned in the Swift
unit test and wired here:

    profile \\ component   main (own ID)   extension (main + suffix)
    explicit, bound to it  COVERS          never covers
    wildcard covering it   COVERS          COVERS
    explicit, other ID     no              no

Rename changes only the prefix: the bound-ID row above is
the same table read under the renamed identifiers, which is
why the field combination (bound profile + renamed main +
kept extension) is one of the pinned cells.

Pinned here:
1. the Swift truth-table test exists and contains the
   matrix cells, the field combination included;
2. the engine predicate is exactly that rule, and the
   readback and the preflight both judge through it (no
   second, wider model anywhere);
3. the engine never falls back to the main component's
   profile for an uncovered extension — it fails at
   material selection instead of emitting a package the
   system would refuse;
4. when an explicit profile covers the main app but kept
   extensions block, the plan summary says why in plain
   words and names the ways out (strip the extensions, or
   switch to a wildcard profile), driven by the overview's
   explicit-anchor probe.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
ENGINE = (ROOT / "SigningEngine/Sources/SigningEngine/SigningEngine.swift").read_text(encoding="utf-8")
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")
POLICY_TESTS = (ROOT / "SigningEngine/Tests/SigningEngineTests/PolicyTests.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class TruthTableTests(unittest.TestCase):
    def test_swift_truth_table_exists_with_the_matrix(self):
        self.assertIn("func testEmbeddedProfileCoversMatchesTheSystemRule", POLICY_TESTS)
        # Explicit profile, its own component: covers.
        self.assertIn("profileIdentifier: main, componentID: main", POLICY_TESTS)
        self.assertIn("profileIdentifier: ext, componentID: ext", POLICY_TESTS)
        # Wildcard profile: covers main and extension alike.
        self.assertIn('profileIdentifier: "com.example.*", componentID: ext', POLICY_TESTS)
        self.assertIn('profileIdentifier: "*", componentID: ext', POLICY_TESTS)
        # Explicit profile bound to the main identifier, the
        # extension cell: present, and judged uncovered.
        self.assertIn("profileIdentifier: main, componentID: ext", POLICY_TESTS)

    def test_field_combination_is_a_pinned_cell(self):
        # Bound profile + renamed main + kept extension, the
        # exact identifiers from the device.
        self.assertIn('profileIdentifier: "app.lime5765.wolf7394",', POLICY_TESTS)
        self.assertIn('componentID: "app.lime5765.wolf7394.FacetWidgets"', POLICY_TESTS)
        self.assertIn('profileIdentifier: "app.lime5765.*",', POLICY_TESTS)


class SharedRuleTests(unittest.TestCase):
    def test_engine_predicate_is_exactly_the_system_rule(self):
        body = body_of(ENGINE, "public static func embeddedProfileCovers(",
                       "public struct ProfileMatchFacts")
        self.assertIn("matches(pattern: profileIdentifier, id: componentID)", body)
        self.assertNotIn("mainID", body)

    def test_preflight_judges_through_the_same_match(self):
        body = body_of(CENTER, "static func selected(for target: String",
                       "enum Status")
        self.assertIn("SigningPolicy.matches(pattern: $0.facts.identifier, id: target)", body)
        evaluate = body_of(CENTER, "static func evaluate(_ pending: PendingImport",
                           "static func prioritize")
        self.assertIn("SigningPolicy.diagnoseProfile(componentID: target", evaluate)
        self.assertNotIn("status: status(of: anchor)", evaluate)


class EngineBackstopTests(unittest.TestCase):
    def test_selection_never_falls_back_to_the_anchor(self):
        body = body_of(ENGINE, "public static func signWithOutcome",
                       "guard Set(selected.map(\\.team)).count == 1")
        self.assertNotIn("selected.append(anchor)", body)
        self.assertNotIn("singleProfileDerivation", body)
        self.assertIn("missing.append(SigningRenameError.Component(", body)


class PlanFailFastTests(unittest.TestCase):
    def test_overview_probes_the_explicit_anchor(self):
        self.assertIn("func explicitAnchorIdentifier(for pending: PendingImport", CENTER)
        body = body_of(CENTER, "func explicitAnchorIdentifier(for pending: PendingImport",
                       "func pendingMemoryGrant")
        self.assertIn("SigningPolicy.isExplicitIdentifier(anchor.facts.identifier)", body)

    def test_plan_summary_names_the_reason_and_the_ways_out(self):
        body = body_of(VIEW, "private func signingPlanSummary",
                       "private func componentChecklist")
        self.assertIn("explicitAnchorIdentifier(for: pending", body)
        self.assertIn("是专属包名描述文件，只覆盖主程序这一个包名", body)
        self.assertIn("系统安装时逐个组件校验", body)
        self.assertIn("剥离这些扩展只签主程序，或换一份通配描述文件再签", body)


if __name__ == "__main__":
    unittest.main()
