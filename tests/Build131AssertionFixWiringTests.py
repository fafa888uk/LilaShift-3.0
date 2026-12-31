# SPDX-License-Identifier: GPL-3.0-only
r"""Wiring guards for the 25 XCTest assertion failures of build #131.

Build #131 (commit e411e207) was the first 6.3 build to compile
in full; its XCTest run executed 2177 tests with 25 assertion
failures. Each failure was classified before it was touched —
stale expectation, missing data, stale fixture, or a real
product bug — and the statically checkable half of every fix is
pinned here so a regression fails locally instead of on the
build machine.

* Store Demo Mode data gap (line I2 capability, key
  aadL+4GFBDe6DdsUD2HGGw): the curated key shipped with no
  Chinese name/description, no MGDatabase seed record and no
  PresetCatalog Chinese content row, and it sat in no ToolGroup
  section. All four are data, added in the tables' own style;
  the seed record's `introduced` stays nil because neither
  MGKeys version data nor The Apple Wiki names a version.
* OTA variant fixtures: line K (5090a872) moved the package
  variant component sets to include the Widgets extension on
  purpose (old combinations keep failing closed); two fixture
  builders in OTAUpdateCenterTests were missed by that sync.
* SHA-256 convergence: PosterBoardDataBackup and
  APFSStagingVault carried private SHA-256 implementations;
  both now delegate to BackupEngine, the one implementation.
* PosterBoard backup naming: the one-second-precision stamp
  let a restore's safety backup overwrite the archive being
  restored; names now carry a unique suffix.
* WallpaperChannel.packURL: an http (non-https) absolute URL
  fell through to the relative-path branch and was resolved
  against the channel repository; absolute URLs with a
  non-https scheme are now dropped outright.
* W6Sorting.sections: sections were re-sorted alphabetically,
  burying the directories-first section; they now follow the
  arrival order of the sorted entries, "#" last.
* Snapshot references: the diagnostics and presets dashboard
  references predate the integration's catalog growth; the
  project's snapshot helper records with `record: .missing`,
  so the two stale references are intentionally absent and CI
  re-records them (the Stage 14 pattern).
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class StoreDemoDataTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Cross-check the seed and both localized rows against the name table.
        table = read("LilaShift/AppleWikiKeyTable.swift")
        keys = re.findall(r'^\s*"([^"]+)":\s*"StoreDemoMode",\s*$', table, re.M)
        if len(keys) != 1:
            raise AssertionError("expected one StoreDemoMode name mapping")
        cls.store_demo_key = keys[0]

    def test_chinese_names_cover_store_demo_key(self):
        src = read("LilaShift/MGKeyChineseNames.swift")
        self.assertEqual(src.count(f'"{self.store_demo_key}"'), 2,
                         "name and description rows for the store demo key")

    def test_seed_has_store_demo_record_and_83_records(self):
        src = read("LilaShift/MGDatabaseSeed.swift")
        record = re.search(
            r'MGKeyRecord\(\s*keyID:\s*"StoreDemoMode",[^)]*?obfuscatedName:\s*"([^"]+)"', src)
        self.assertIsNotNone(record, "missing StoreDemoMode seed record")
        self.assertEqual(record.group(1), self.store_demo_key)
        self.assertEqual(src.count("MGKeyRecord("), 83)

    def test_preset_catalog_has_store_demo_content(self):
        src = read("LilaShift/PresetCatalog.swift")
        self.assertIn('"storeDemo": PresetContent(', src)

    def test_store_demo_grouped_in_internal_features(self):
        src = read("LilaShift/ContentView.swift")
        self.assertIn('"internalSettings", "storeDemo"', src)


class SHA256ConvergenceTests(unittest.TestCase):
    def test_posterboard_backup_delegates(self):
        src = read("LilaShift/PosterBoardDataBackup.swift")
        self.assertIn("BackupEngine.sha256Hex(of: data)", src)
        self.assertNotIn("SHA256", src)
        self.assertNotIn("import CryptoKit", src)

    def test_apfs_vault_delegates_streaming(self):
        src = read("LilaShift/APFSStagingVault.swift")
        self.assertIn("BackupEngine.sha256Hex", src)
        self.assertNotIn("SHA256(", src)
        self.assertNotIn("SHA256.hash", src)
        self.assertNotIn("import CryptoKit", src)


class PosterBoardNamingTests(unittest.TestCase):
    def test_backup_names_are_unique(self):
        src = read("LilaShift/PosterBoardDataBackup.swift")
        self.assertIn("UUID().uuidString.prefix(8)", src)


class WallpaperPackURLTests(unittest.TestCase):
    def test_non_https_absolute_urls_are_dropped(self):
        src = read("LilaShift/WallpaperCatalogIncrement.swift")
        body = src[src.index("func packURL(for reference: String)"):]
        body = body[:body.index("static func decodeIndex")]
        self.assertIn('guard scheme == "https"', body)


class W6SectionsOrderTests(unittest.TestCase):
    def test_sections_follow_entry_order(self):
        src = read("LilaShift/W6FileOrganization.swift")
        body = src[src.index("static func sections(_ entries:"):]
        body = body[:body.index("static func sectionKey")]
        self.assertIn("order.append(key)", body)
        self.assertNotIn("grouped.keys.sorted", body)


class OTAVariantFixtureTests(unittest.TestCase):
    def test_variant_component_sets_keep_widgets(self):
        src = read("LilaShift/OTA/OTAModels.swift")
        self.assertIn('aurora + ".ShareExtension", aurora + ".Widgets"]', src)
        self.assertIn('aurora + ".Widgets", aurora + ".PacketTunnel"]', src)

    def test_fixtures_build_widgets_appex(self):
        src = read("tests/OTAUpdateCenterTests.swift")
        self.assertIn('OTAConfig.releaseBundleIdentifier + ".Widgets"', src)
        self.assertIn('let widgets = aurora + ".Widgets"', src)
        self.assertIn("package(appexes: [share, widgets])", src)
        self.assertIn("package(appexes: [share, widgets, tunnel])", src)


class CatalogGrowthTests(unittest.TestCase):
    def test_seven_integration_pages_registered(self):
        src = read("LilaShift/FeatureCatalog.swift")
        for page_id in ("page.accessProbe", "page.keyCatalog",
                        "page.keyCatalogSettingsPhone", "page.systemOverwrite",
                        "page.installedWallpapers", "page.controlCenterLayout",
                        "page.watchPairing"):
            self.assertIn(f'page(id: "{page_id}"', src, page_id)
        ids = re.findall(r'page\(id: "(page\.\w+)"', src)
        self.assertEqual(len(ids), len(set(ids)))
        self.assertNotIn("page.watchGestalt", ids)
        self.assertNotIn("case .watchGestalt:", read("LilaShift/AuroraClassicPageHost.swift"))


class RegionPersistenceAlignmentTests(unittest.TestCase):
    def test_document_tests_expect_legacy_suffix_creation_on_ios27(self):
        src = read("tests/DocumentTests.swift")
        self.assertIn("GestaltKeys.legacyRegionInfo : GestaltKeys.regionInfo", src)


class SnapshotRerecordTests(unittest.TestCase):
    def test_rerecorded_references_backfilled_from_build132(self):
        # The stale references were deleted for build #131 so CI would
        # re-record them; build #132 recorded fresh references and they
        # were backfilled from its recorded-snapshots artifact.
        base = ROOT / "tests/__Snapshots__/DashboardV3SnapshotTests"
        for name in ("testV3DiagnosticsDestinationSnapshot"
                     ".v3-diagnostics-populated.png",
                     "testV3PresetsDestinationSnapshot"
                     ".aurora-presets-populated.png"):
            path = base / name
            self.assertTrue(path.exists(), name)
            self.assertGreater(path.stat().st_size, 1_000_000, name)


if __name__ == "__main__":
    unittest.main()
