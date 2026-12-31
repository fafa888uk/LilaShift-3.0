# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for line L: scoped custom overwrite,
wallet pass suffix editing, residue cleanup and the
SBIconVisibility SpringBoard tweak.

Pins:
- the overwrite engine refuses targets whose Hotd0g route
  plan is empty (system fonts, /private/var/db, ...) instead
  of pretending to write them;
- overwrites are size-preserving (zero padding), snapshot
  before writing, go through Hotd0g.writeVerified and can be
  restored from the snapshot;
- the pass suffix edit snapshots pass.json, writes verified
  and reads the suffix back;
- residue rules only cover /private/var/mobile/Library roots
  and deletions verify the path is gone;
- the page is wired through catalog, destination, host,
  tool directory and search registry;
- SBIconVisibility is an SBCatalog tweak on the
  .globalPreferences domain (PlistStore backup/read-back);
- no upstream project/author names appear in user-facing
  strings of the new files.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "LilaShift" / "SystemOverwrite" / "SystemOverwriteEngine.swift"
VIEW = ROOT / "LilaShift" / "SystemOverwrite" / "SystemOverwriteView.swift"
SPRINGBOARD = ROOT / "LilaShift" / "Facet" / "Core" / "SpringBoard.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class ScopeTests(unittest.TestCase):
    def test_scope_uses_route_plan(self):
        body = read(ENGINE)
        self.assertIn("Hotd0gPathPolicy.routePlan(for: rawPath).isEmpty", body)
        self.assertIn("outOfScope", body)

    def test_size_preserving_padding(self):
        body = read(ENGINE)
        self.assertIn("static func padded(_ source: Data, to targetLength: Int) -> Data?", body)
        self.assertIn("source.count <= targetLength", body)
        self.assertIn("out.append(Data(count: targetLength - source.count))", body)

    def test_snapshot_before_verified_write_and_restore(self):
        body = read(ENGINE)
        apply = body[body.index("static func overwrite"):body.index("/// Writes the snapshot")]
        self.assertLess(apply.index("snapshotIfNeeded"), apply.index("Hotd0g.writeVerified"))
        self.assertIn("static func restore(path rawPath: String) throws", body)


class PassSuffixTests(unittest.TestCase):
    def test_suffix_edit_snapshots_writes_and_reads_back(self):
        body = read(ENGINE)
        edit = body[body.index("static func setSuffix"):]
        self.assertLess(edit.index("snapshotIfNeeded"), edit.index("Hotd0g.writeVerified"))
        self.assertIn("primaryAccountSuffix", edit)
        self.assertIn("readSuffix(jsonPath: jsonPath)", edit)


class ResidueTests(unittest.TestCase):
    def test_rules_only_cover_mobile_library(self):
        body = read(ENGINE)
        rules = body[body.index("static let residueRules"):body.index("/// Pure matcher")]
        for root in rules.split('root: "')[1:]:
            self.assertTrue(root.startswith("/private/var/mobile/Library"), root)
        self.assertNotIn("/var/tmp", rules)
        self.assertNotIn("/var/root", rules)

    def test_delete_verifies_gone(self):
        body = read(ENGINE)
        delete = body[body.index("static func deleteResidue"):]
        self.assertIn("!Hotd0g.fileExists(canonical)", delete)


class WiringTests(unittest.TestCase):
    def test_page_wired_everywhere(self):
        self.assertIn("case systemOverwrite", read(ROOT / "LilaShift" / "LilaShiftDestination.swift"))
        self.assertIn("case .systemOverwrite: SystemOverwriteView()",
                      read(ROOT / "LilaShift" / "LilaShiftClassicPageHost.swift"))
        self.assertIn('"page.systemOverwrite"', read(ROOT / "LilaShift" / "FeatureCatalog.swift"))
        self.assertIn('"page.systemOverwrite"', read(ROOT / "LilaShift" / "LilaShiftToolDirectory.swift"))
        self.assertIn('"page.systemOverwrite"', read(ROOT / "LilaShift" / "LilaShiftFeatureRegistry.swift"))

    def test_hidden_icons_tweak_on_global_preferences(self):
        body = read(SPRINGBOARD)
        self.assertIn('SBTweak(key: "SBIconVisibility", domain: .globalPreferences', body)

    def test_no_upstream_names_in_new_ui_files(self):
        for path in (ENGINE, VIEW):
            body = read(path)
            for banned in ("Lara", "lara", "DarkSword", "Terminus", "roooot", "Ping-2o"):
                self.assertNotIn(banned, body, f"{banned} in {path.name}")


if __name__ == "__main__":
    unittest.main()
