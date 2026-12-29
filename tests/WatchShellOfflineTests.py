# SPDX-License-Identifier: GPL-3.0-only
"""Watch shell page offline pins (audit2 lane C, C-legacy-2; R4).

The Apple Watch Gestalt page was an honest shell: the watch-side
helper app target does not exist, WatchCacheDataPatch.layouts is an
empty table (tableLoaded permanently false, every patch entry point
throws offsetsNotLoaded), every catalog row rendered disabled at
0.55 opacity with an "unverified" tag, and both pickers were disabled.
Nothing in the app consumed the catalog, wire protocol or patch code
outside GestaltX/WatchGestalt/ itself. Per the user's 2026-12-29 R4
order the page and every entry point are offline; the sources stay in
the tree, unreachable, until a real watch helper exists.

These tests pin the offline state so the entry cannot silently
come back without the helper.
"""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class WatchShellOfflineTests(unittest.TestCase):
    def test_no_catalog_registration(self):
        self.assertNotIn("page.watchGestalt", read("GestaltX/FeatureCatalog.swift"))

    def test_not_in_tool_directory(self):
        self.assertNotIn("page.watchGestalt", read("GestaltX/AuroraToolDirectory.swift"))

    def test_no_destination_case(self):
        self.assertNotIn("case watchGestalt", read("GestaltX/AuroraDestination.swift"))

    def test_page_host_does_not_render_the_shell(self):
        self.assertNotIn("WatchGestaltView()", read("GestaltX/AuroraClassicPageHost.swift"))

    def test_sources_kept_for_a_future_helper(self):
        # Offline means unreachable, not deleted: the protocol core and
        # catalog stay in the tree for the day a watch helper exists.
        for rel in (
            "GestaltX/WatchGestalt/WatchGestaltView.swift",
            "GestaltX/WatchGestalt/WatchGestaltCatalog.swift",
            "GestaltX/WatchGestalt/WatchGestaltWire.swift",
            "GestaltX/WatchGestalt/WatchCacheDataPatch.swift",
        ):
            self.assertTrue((ROOT / rel).exists(), rel)


if __name__ == "__main__":
    unittest.main()
