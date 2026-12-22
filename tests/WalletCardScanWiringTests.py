# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the wallet card open-page crash fix.

Device report (58000060): tapping into Wallet Cards crashed instantly.
Root cause: CardStore.scan() runs automatically on page open and used to
decode every card's first art unbounded — Skins.image(fromArt:) rendered
PDF art at raw media-box size and raster art went through a full
UIImage(data:) decode plus a second thumbnail render. Those are native
crashes / memory terminations, not Swift errors, so the previous
release's do/catch guard could not catch them.

These checks pin the bounded path so a merge cannot silently restore
the unbounded decode in the scan path.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CARDSTORE = ROOT / "GestaltX" / "Facet" / "Core" / "CardStore.swift"
SKINS = ROOT / "GestaltX" / "Facet" / "Core" / "Skins.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class WalletCardScanWiringTests(unittest.TestCase):
    def test_scan_uses_bounded_thumbnail_not_unbounded_decode(self):
        store = read(CARDSTORE)
        self.assertIn("Skins.thumbnailPNG(fromArt:", store)
        self.assertNotIn("Skins.image(fromArt:)", store)
        self.assertNotIn("Skins.thumbnail(fromImage:", store)

    def test_scan_checks_art_size_before_reading(self):
        store = read(CARDSTORE)
        self.assertIn("firstArtCandidate", store)
        self.assertIn("maxArtBytes", store)
        self.assertIn("attributesOfItem", store)
        # Size gate must be evaluated before the file is read into memory.
        self.assertLess(store.index("candidate.byteCount <= Self.maxArtBytes"),
                        store.index("fm.contents(atPath: candidate.path)"))

    def test_scan_logs_art_metadata_per_card(self):
        store = read(CARDSTORE)
        for token in ("bytes=", "type=", "pixels="):
            self.assertIn(token, store)

    def test_skins_thumbnail_path_is_bounded(self):
        skins = read(SKINS)
        self.assertIn("ArtThumbnailSafety", skins)
        self.assertIn("isSafePixelSize", skins)
        self.assertIn("pdfRenderSize", skins)
        # Raster thumbnails must come from ImageIO, not a full decode.
        self.assertIn("CGImageSourceCreateThumbnailAtIndex", skins)
        self.assertIn("kCGImageSourceThumbnailMaxPixelSize", skins)

    def test_image_from_art_pdf_branch_validates_size(self):
        skins = read(SKINS)
        start = skins.index("static func image(fromArt")
        end = skins.index("static func pixelSize(ofArt")
        branch = skins[start:end]
        self.assertIn("ArtThumbnailSafety.isSafePixelSize(rect.size)", branch)

    def test_swift_regression_tests_exist(self):
        swift = read(ROOT / "tests" / "WalletCardThumbnailSafetyTests.swift")
        self.assertIn("WalletCardThumbnailSafetyTests", swift)
        self.assertIn("testRejectsExcessivePixelCountEvenWhenSidesPass", swift)
        self.assertIn("testPDFRenderSizeRejectsAbnormalMediaBox", swift)


if __name__ == "__main__":
    unittest.main()
