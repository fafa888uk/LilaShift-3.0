"""Wiring checks for the build 66 compile fixes.

Four Swift type-check failures shipped in the 6.4.10 batch
because the local regression could not see them: a destination
identifier switch that missed two new enum cases, a ForEach
over the feature list written in a form the home view does not
use elsewhere, glass-card call sites passing a padding label
the card's init never declared, and references to LilaColors
members that do not exist. Each check below pins one of those
shapes so the same class of error fails locally next time.
"""

import glob
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def swift_sources():
    return sorted(ROOT.glob("GestaltX/**/*.swift"))


class DestinationIdentifierCoverageTests(unittest.TestCase):
    def test_identifier_switch_covers_every_destination_case(self):
        source = read("GestaltX/AuroraDestination.swift")
        decl = source[source.index("enum AuroraDestination"):
                      source.index("static func resolve")]
        cases = set()
        for line in decl.splitlines():
            line = line.strip()
            if not line.startswith("case "):
                continue
            for token in line[len("case "):].split(","):
                name = token.strip().split("(")[0].strip()
                if name:
                    cases.add(name)
        self.assertIn("cloudBackup", cases)
        self.assertIn("modelSpoof", cases)

        ident = source[source.index("var identifier: String {"):]
        ident = ident[:ident.index("\n}\n")]
        covered = set(re.findall(r"case \.(\w+)", ident))
        self.assertEqual(cases, covered)


class HomeBandForEachTests(unittest.TestCase):
    def test_core_rows_use_the_enumerated_foreach_form(self):
        # After the 6.4.11 home rollback the bands are gone;
        # the compact row list keeps the enumerated form.
        home = read("GestaltX/AuroraHomeView.swift")
        block = home[home.index("private func coreRows"):
                     home.index("private func coreCard")]
        self.assertIn("ForEach(Array(entries.enumerated()), id: \\.element.id)",
                      block)


class GlassCardCallShapeTests(unittest.TestCase):
    def test_glass_card_init_keeps_its_declared_shape(self):
        design = read("GestaltX/AuroraDesignSystem.swift")
        self.assertIn("init(cornerRadius: CGFloat = LilaSpacing.cardRadius, "
                      "tint: Color? = nil,", design)

    def test_no_call_site_passes_undeclared_labels(self):
        for path in swift_sources():
            text = path.read_text(encoding="utf-8")
            for match in re.finditer(r"LilaGlassCard\(([^)]*)\)", text):
                labels = re.findall(r"(\w+)\s*:", match.group(1))
                for label in labels:
                    self.assertIn(label, ("cornerRadius", "tint"),
                                  "%s passes LilaGlassCard label %s"
                                  % (path.name, label))


class LilaColorsReferenceTests(unittest.TestCase):
    @staticmethod
    def declared_members():
        design = read("GestaltX/AuroraDesignSystem.swift")
        body = design[design.index("enum LilaColors {"):]
        members = set()
        for line in body.splitlines()[1:]:
            if line == "}":
                break
            match = re.match(r"\s*static (?:let|var|func) (\w+)", line)
            if match:
                members.add(match.group(1))
        return members

    def test_every_lila_colors_reference_exists(self):
        members = self.declared_members()
        self.assertIn("ink", members)
        self.assertIn("muted", members)
        for path in swift_sources():
            text = path.read_text(encoding="utf-8")
            for match in re.finditer(r"LilaColors\.(\w+)", text):
                self.assertIn(match.group(1), members,
                              "%s references LilaColors.%s"
                              % (path.name, match.group(1)))

    def test_removed_aliases_are_not_referenced(self):
        for path in swift_sources():
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("LilaColors.ink2", text, path.name)
            self.assertNotIn("LilaColors.ink3", text, path.name)


if __name__ == "__main__":
    unittest.main()
