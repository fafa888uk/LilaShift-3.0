# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for performance batch 1 (P0-1 / P0-2 of the
2026-12-22 optimization audit).

1. Wallet thumbnails: scan() keeps the proven production pipeline
   (pinned by WalletCardScanWiringTests), and the decoded images
   are produced once at scan time and cached in the model's
   PreviewImageCache. List rows and the detail hero read the
   decoded image back — their bodies must never decode the
   thumbnail bytes again.
2. Foreground due checks: the root view's first .task and the
   didBecomeActive trigger both route through
   ForegroundChecksCoordinator (single entry, in-flight
   coalescing, minimum interval), and the home status card reads
   SigningCenter's cached overview instead of constructing a
   fresh SigningWorker read.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FACET_MODULE = ROOT / "LilaShift" / "Facet" / "App" / "FacetModule.swift"
WALLET_TOOL = ROOT / "LilaShift" / "Facet" / "App" / "WalletCardTool.swift"
WALLET_CARD = ROOT / "LilaShift" / "Facet" / "Core" / "WalletCard.swift"
COORDINATOR = ROOT / "LilaShift" / "ForegroundChecksCoordinator.swift"
ROOT_VIEW = ROOT / "LilaShift" / "LilaShiftRootView.swift"
HOME_VIEW = ROOT / "LilaShift" / "LilaShiftHomeView.swift"
SIGNING_CENTER = ROOT / "LilaShift" / "Signing" / "SigningCenter.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class WalletThumbnailCacheWiringTests(unittest.TestCase):
    def test_model_owns_preview_image_cache(self):
        module = read(FACET_MODULE)
        self.assertIn("PreviewImageCache", module)
        self.assertIn("thumbnailCache", module)
        self.assertIn("func thumbnailImage(for card: WalletCard) -> UIImage?", module)

    def test_thumbnail_key_covers_artwork_identity(self):
        # The cache key must change when the artwork changes,
        # or a replaced card face would serve the old decode.
        card = read(WALLET_CARD)
        self.assertIn("struct WalletThumbnailKey: Hashable", card)
        self.assertIn("artworkHash", card)
        self.assertIn("card.thumbnailPNG?.count", card)

    def test_decode_happens_before_cards_are_published(self):
        # CustomizationModel.loadPreviews pattern: store the
        # decoded image first, publish the data after, so the
        # first render already hits the cache.
        module = read(FACET_MODULE)
        rescan = module[module.index("func rescan("):]
        self.assertLess(rescan.index("thumbnailCache.store"),
                        rescan.index("self.cards = cards"))
        self.assertIn("Task.detached", rescan)

    def test_wallet_bodies_never_decode(self):
        tool = read(WALLET_TOOL)
        # No view in the wallet tool decodes thumbnail bytes in
        # its body any more. The remaining "UIImage(data:" decodes
        # live in event handlers only, each decoding a user-picked
        # item once on selection, never thumbnail bytes in a
        # render body:
        #   1. the photo picker's onChange handler, restored
        #      verbatim from upstream Facet v0.2.3 by the wallet
        #      port (58000063); the wallet line's upstream
        #      fidelity wins that spot.
        #   2. the local-library picker's selection handler
        #      (LibraryPickerButton, 6.2.0), which decodes the
        #      picked library entry's file once.
        # A third decode, or any decode of stored thumbnail
        # bytes, reintroduces the historical wallet crash/jank
        # and must fail here.
        self.assertNotIn("UIImage(data: card.thumbnailPNG", tool)
        self.assertEqual(tool.count("UIImage(data: data)"), 2)
        # Each decode is preceded by its own handler marker: the
        # library picker's button closure comes first in the
        # file, the photo picker's onChange handler second.
        self.assertLess(tool.index("LibraryPickerButton(kind: .wallet)"),
                        tool.index("UIImage(data: data)"))
        self.assertLess(tool.index("UIImage(data: data)"),
                        tool.index(".onChange(of: pickerItem)"))
        self.assertLess(tool.index(".onChange(of: pickerItem)"),
                        tool.rindex("UIImage(data: data)"))
        self.assertIn("model.thumbnailImage(for: card)", tool)
        self.assertIn("CardThumbnail(image:", tool)


class ForegroundCoordinatorWiringTests(unittest.TestCase):
    def test_coordinator_is_the_single_entry(self):
        coord = read(COORDINATOR)
        self.assertIn("final class ForegroundChecksCoordinator", coord)
        self.assertIn("static let shared", coord)
        self.assertIn("func runDueChecks(", coord)
        self.assertIn("minimumInterval", coord)
        self.assertIn("guard !running", coord)

    def test_coordinator_preserves_check_order(self):
        # Source auto-update, then signing renewal, then
        # sideload refresh — the order the root view used to
        # run inline, with its rationale.
        coord = read(COORDINATOR)
        self.assertLess(coord.index("AppSourceCenter.shared.autoUpdateDue()"),
                        coord.index("SigningCenter.shared.checkDue()"))
        self.assertLess(coord.index("SigningCenter.shared.checkDue()"),
                        coord.index("SideloadCenter.shared.refreshIfDue()"))

    def test_root_view_routes_both_triggers_through_coordinator(self):
        root = read(ROOT_VIEW)
        self.assertEqual(
            root.count("ForegroundChecksCoordinator.shared.runDueChecks()"), 2)
        # The three centres are no longer called directly here.
        self.assertNotIn("AppSourceCenter.shared.autoUpdateDue()", root)
        self.assertNotIn("SigningCenter.shared.checkDue()", root)
        self.assertNotIn("SideloadCenter.shared.refreshIfDue()", root)
        # The auto-restore foreground hook is not a due check
        # and stays on its own trigger.
        self.assertIn("AutoRestoreEngine.shared.appBecameActive()", root)

    def test_home_card_reads_cached_overview(self):
        home = read(HOME_VIEW)
        self.assertNotIn("SigningWorker().overview()", home)
        self.assertIn("SigningCenter.shared", home)
        self.assertIn("signing.overview", home)
        # Refresh is conditional: never-read or stale only.
        self.assertIn("signing.overviewReadAt == nil || signing.overviewStale", home)
        self.assertIn("await signing.readOverview()", home)

    def test_signing_center_tracks_successful_read_time(self):
        center = read(SIGNING_CENTER)
        self.assertIn("private(set) var overviewReadAt: Date?", center)
        self.assertIn("overviewReadAt = Date()", center)


if __name__ == "__main__":
    unittest.main()
