# SPDX-License-Identifier: GPL-3.0-only
"""Wallet card detail navigation tests (60000012).

Device crash GestaltX-2026-12-24-194340.ips: EXC_BREAKPOINT in
CardDetailView.card.getter via SwiftUI EnvironmentObject.error().
FacetToolHost injects the Facet models as environment objects into
the tool page itself; a page pushed onto the surrounding navigation
stack does NOT inherit environment objects applied to a page inside
the stack, so the detail page's @EnvironmentObject lookup trapped
the first time a card was tapped. The list page worked because it
IS the injected page. These tests pin the explicit hand-off so the
detail page can never depend on that lookup again, and pin that no
other Facet page is a pushed destination relying on the same
pattern (WalletCardTool's NavigationLink is the module's only one).
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class WalletDetailNavigationTests(unittest.TestCase):
    def test_detail_page_takes_model_explicitly(self):
        src = read("LilaShift/Facet/App/WalletCardTool.swift")
        self.assertNotIn(
            "@EnvironmentObject private var model: FacetWalletModel",
            src.split("struct CardDetailView")[1].split("struct CardRowContent")[0],
            "CardDetailView must not look the wallet model up in the "
            "environment; pushed destinations do not inherit it")
        self.assertIn("@ObservedObject var model: FacetWalletModel", src)

    def test_navigation_link_passes_the_model(self):
        src = read("LilaShift/Facet/App/WalletCardTool.swift")
        self.assertIn("CardDetailView(cardID: card.id, model: model)", src)

    def test_wallet_link_is_the_only_pushed_destination_in_facet(self):
        facet_dir = ROOT / "LilaShift" / "Facet"
        links = []
        for swift in facet_dir.rglob("*.swift"):
            for line in swift.read_text(encoding="utf-8").splitlines():
                if "NavigationLink" in line and not line.strip().startswith("//"):
                    links.append(f"{swift.name}: {line.strip()}")
        self.assertEqual(
            len(links), 1,
            "a new pushed destination in the Facet module must be "
            "audited for the environment-inheritance trap: " + "; ".join(links))


if __name__ == "__main__":
    unittest.main()
