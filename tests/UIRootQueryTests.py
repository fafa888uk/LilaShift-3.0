import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class UIRootQueryTests(unittest.TestCase):
    """Tab-root lookups in the UI suite must be scoped to the scroll
    view that actually carries the screen identifier.

    CI build 6b2c076's accessibility trees show every ScrollView tab
    root identifier on TWO elements: the screen's ScrollView
    (full-window frame) and the page background's host element
    ({{0, -165}, {620, 1039}}), which an untyped descendants query
    returns first and which is never hittable. Unit-hosted journey
    tests already query app.scrollViews for the same identifiers.
    """

    def test_no_untyped_root_lookup_remains(self):
        source = read("UITests/LilaShiftNavigationUITests.swift")
        self.assertNotIn("descendants(matching: .any)[roots", source)

    def test_open_queries_the_scroll_view(self):
        source = read("UITests/LilaShiftNavigationUITests.swift")
        self.assertIn("app.scrollViews[roots[index]].firstMatch", source)

    def test_network_root_uses_collection_view_query(self):
        # The network hub root (NetworkHubView) is a List, exposed
        # in the accessibility tree as a collection view (CI build
        # 6b2c076's tree: CollectionView, full-window frame, with
        # the "network-hub" identifier). Scroll-view and table
        # queries for it can never match (CI builds 6b2c165 and
        # 6b2c23f both failed with "Missing root for tab 3").
        source = read("UITests/LilaShiftNavigationUITests.swift")
        self.assertIn("app.collectionViews[roots[2]].firstMatch", source)
        self.assertIn("app.collectionViews[roots[index]].firstMatch", source)
        self.assertNotIn("app.scrollViews[roots[2]]", source)
        self.assertNotIn("app.tables[roots[2]]", source)


if __name__ == "__main__":
    unittest.main()
