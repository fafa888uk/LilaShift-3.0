"""Wiring checks for PERF-AUDIT P2-2 (favorites decode).

Feature links used to decode + canonicalize the raw favorites
string in every link body. The set is now decoded once at the
root and passed down through the environment.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
ROOT_VIEW = (ROOT / "GestaltX" / "AuroraRootView.swift").read_text(encoding="utf-8")


class PerfFavoritesTests(unittest.TestCase):
    def test_root_decodes_once_and_provides_set(self):
        self.assertIn(".environment(\\.lilaFavoriteIDs, favoriteIDSet)", ROOT_VIEW)
        self.assertIn("Set(LilaFeatureRegistry.canonicalIDs(LilaUsageStore.decode(favoritesRaw)))",
                      ROOT_VIEW)

    def test_link_reads_membership_only(self):
        link = ROOT_VIEW.split("struct AuroraFeatureLink")[1].split("struct AuroraFeatureDetailView")[0]
        self.assertIn("favoriteIDs.contains(feature.id)", link)
        self.assertNotIn("LilaUsageStore.decode(favoritesRaw)", link)


if __name__ == "__main__":
    unittest.main()
