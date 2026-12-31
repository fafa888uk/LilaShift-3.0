"""Wiring checks for the bundled 早早睡软件源 (item 9, 6.4.10).

The source ships in the first-launch default list with its
display title, existing installs on the original defaults get
it through the one-time migration, and the catalog parser
tolerates its entries with an empty bundleIdentifier.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CENTER = (ROOT / "GestaltX" / "AppStore" / "AppSourceCenter.swift").read_text(encoding="utf-8")
CORE = (ROOT / "GestaltX" / "AppStore" / "AppSourceCore.swift").read_text(encoding="utf-8")
STORE_TESTS = (ROOT / "tests" / "AppSourceStoreTests.swift").read_text(encoding="utf-8")

CODA_URL = "https://raw.githubusercontent.com/sleepynni/feidudu-source/main/coda-source.json"


class CodaSourceTests(unittest.TestCase):
    def test_coda_is_a_first_launch_default_with_title(self):
        self.assertIn(f'static let codaCatalog = "{CODA_URL}"', CENTER)
        self.assertIn('static let codaTitle = "早早睡软件源"', CENTER)
        self.assertIn("originalDefaults + [codaCatalog]", CENTER)

    def test_existing_installs_migrate_once(self):
        self.assertIn("aurora.appSource.migrated.coda.v1", CENTER)
        self.assertIn("missingCoda(in:", CENTER)

    def test_parser_synthesizes_missing_bundle_ids(self):
        self.assertIn("var bundleIdentifier: String?", CORE)
        self.assertIn("syntheticID(", CORE)
        self.assertIn("synthetic: missingID", CORE)

    def test_regression_fixture_exists(self):
        self.assertIn("testCodaSourceShapeParsesWithIDLessEntries", STORE_TESTS)
        self.assertIn("com.feidudu.source", STORE_TESTS)


if __name__ == "__main__":
    unittest.main()
