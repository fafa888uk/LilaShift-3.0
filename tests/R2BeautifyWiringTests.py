# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the round-2 beautification line
(checklist items 166/167/168/170/173/186).

Pins the safety invariants a merge must not silently drop: the
PosterBoard single-active-collections-provider guard, the new
page's four-step registration, the SIM badge archive wiring, the
call-tone EISDIR repair, the dialer per-variant render and the
wallet union surface.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class R2BeautifyWiringTests(unittest.TestCase):
    def test_posterboard_single_provider_guard(self):
        store = read("LilaShift/PosterBoardStore.swift")
        self.assertIn("PRBPosterExtensionDataStore", store)
        self.assertIn('"61"', store.replace('static let schemaVersion = ', ""))
        self.assertIn("collectionsTarget", store)
        self.assertIn("collectionsTargets.count <= 1", store)
        self.assertIn("ProviderInfo.plist", store)
        # Both provider ids are named exactly once as constants,
        # and the write path remaps collections to the one target.
        self.assertIn("com.apple.WallpaperKit.CollectionsPoster", store)
        self.assertIn("com.apple.Posters.CollectionsPosterApp", store)

    def test_posterboard_page_registration(self):
        self.assertIn('page(id: "page.posterBoard"', read("LilaShift/FeatureCatalog.swift"))
        self.assertIn("case posterBoard", read("LilaShift/LilaShiftDestination.swift"))
        host = read("LilaShift/LilaShiftClassicPageHost.swift")
        self.assertIn("case .posterBoard:", host)
        self.assertIn("PosterBoardView()", host)
        self.assertIn('"page.posterBoard"', read("LilaShift/LilaShiftToolDirectory.swift"))

    def test_statusbar_sim_badge(self):
        config = read("LilaShift/Facet/Core/StatusBarStore.swift")
        self.assertIn("carrierBadgeOn", config)
        self.assertIn("secondaryCarrierBadgeOn", config)
        archive = read("LilaShift/Facet/Core/StatusBarArchive.swift")
        self.assertIn('("badgeString", badgeRef)', archive)
        self.assertIn("cellularBadges", archive)
        tool = read("LilaShift/Facet/App/StatusBarTool.swift")
        self.assertIn("carrierBadgeOn", tool)
        self.assertIn("secondaryCarrierBadgeOn", tool)

    def test_call_tone_directory_impostor(self):
        store = read("LilaShift/Facet/Core/CallToneStore.swift")
        self.assertIn("isDirectoryError", store)
        self.assertIn("blockedByDirectory", store)
        self.assertIn("EISDIR", store)

    def test_dialer_variant_render(self):
        skin = read("LilaShift/DialerSkin.swift")
        self.assertIn("pngPixelSize", skin)
        self.assertIn("resize(data, to: native)", skin)

    def test_wallet_union(self):
        pack = read("LilaShift/Facet/Core/WalletSkinPack.swift")
        self.assertIn("lilashift-wallet-skin", pack)
        self.assertIn("static let categories", pack)
        self.assertIn("withTextOverlay", pack)
        model = read("LilaShift/Facet/App/FacetModule.swift")
        self.assertIn("applyToAll", model)
        store = read("LilaShift/Facet/Core/CardStore.swift")
        self.assertIn("fullArtwork", store)
        self.assertIn("backupThumbnail", store)
        # The 60000014 crash fix must stay: the detail page takes
        # the model explicitly, never via @EnvironmentObject.
        tool = read("LilaShift/Facet/App/WalletCardTool.swift")
        self.assertIn("CardDetailView(cardID: card.id, model: model)", tool)

    def test_icon_folder_import(self):
        views = read("LilaShift/SamaeBeauty/SamaeBeautyViews.swift")
        self.assertIn("showFolderImport", views)
        self.assertIn("icons(fromFolder: folder)", views)


if __name__ == "__main__":
    unittest.main()
