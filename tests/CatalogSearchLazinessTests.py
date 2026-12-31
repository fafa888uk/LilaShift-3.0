import pathlib

import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class CatalogSearchLazinessTests(unittest.TestCase):
    """Search results in the feature catalog must stay lazy.

    The catalog card's content lives in a LazyVStack. The grouped
    search branch used to wrap each category group in a plain
    VStack, which collapses the whole group into one lazy child:
    every matching row (a broad search can match dozens of the
    128 catalog entries) is then built and layered as soon as the
    group header approaches the viewport, which is exactly the
    scroll hitch the lazy stack exists to avoid. The group header
    and its rows must be direct children of the LazyVStack.
    """

    def test_search_groups_are_not_wrapped_in_a_plain_vstack(self):
        source = read("LilaShift/FeatureCatalogViews.swift")
        start = source.find("ForEach(result?.groups ?? []")
        self.assertNotEqual(start, -1, "grouped search branch not found")
        branch = source[start:start + 700]
        self.assertIn("catalogRow(item)", branch)
        self.assertNotIn("VStack", branch)


if __name__ == "__main__":
    unittest.main()
