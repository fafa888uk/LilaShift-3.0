# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the wallet card crash fixes.

Device reports, in order:
- 58000060: opening Wallet Cards crashed instantly (scan path).
- 58000061: the list opens and renders, but tapping ANY card crashes.
  Older builds (transplant through 58000058) opened card details fine,
  and CardDetailView itself has not changed since the transplant.

Regression archaeology (git): the detail page's only input that changed
in both regression builds is how scan() produces WalletCard.thumbnailPNG.
58000059 (78ee9ae) switched production from the original pipeline
(image(fromArt:) -> thumbnail(fromImage:)) to the ImageIO thumbnail path
(thumbnail(fromArtData:)); 58000061 (ecb7c94) switched again to
thumbnailPNG(fromArt:). Production therefore reverts to the proven
pipeline, keeping the input gates both fixes added (byte-size check
before the read; byte/pixel validation inside image(fromArt:) with its
capped PDF rendering). These checks pin that arrangement so a merge
cannot silently re-switch scan thumbnail production, and pin the
detail page's photo-picker load to the bounded decoder.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CARDSTORE = ROOT / "GestaltX" / "Facet" / "Core" / "CardStore.swift"
SKINS = ROOT / "GestaltX" / "Facet" / "Core" / "Skins.swift"


def read(path):
    return path.read_text(encoding="utf-8")


WALLETTOOL = ROOT / "GestaltX" / "Facet" / "App" / "WalletCardTool.swift"


class WalletCardScanWiringTests(unittest.TestCase):
    def test_scan_uses_proven_thumbnail_pipeline(self):
        # Regression revert: scan thumbnail production is the
        # pipeline every working build used. The ImageIO thumbnail
        # producers introduced by 78ee9ae / ecb7c94 must NOT be
        # what scan() calls (they may exist for other callers).
        store = read(CARDSTORE)
        self.assertIn("Skins.image(fromArt: art).flatMap { Skins.thumbnail(fromImage: $0) }", store)
        self.assertNotIn("Skins.thumbnailPNG(fromArt:", store)
        self.assertNotIn("Skins.thumbnail(fromArtData:", store)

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

    def test_skins_scan_pipeline_inputs_are_gated(self):
        skins = read(SKINS)
        self.assertIn("ArtThumbnailSafety", skins)
        self.assertIn("isSafePixelSize", skins)
        self.assertIn("pdfRenderSize", skins)
        # image(fromArt:) — the scan pipeline's decoder — refuses
        # oversize byte counts before decoding anything.
        start = skins.index("static func image(fromArt")
        end = skins.index("static func pixelSize(ofArt")
        branch = skins[start:end]
        self.assertIn("data.count <= maxArtBytes", branch)
        # Raster branch: pixel size validated after decode, before
        # the image is handed to the thumbnail renderer.
        self.assertIn("ArtThumbnailSafety.isSafePixelSize(px)", branch)
        # thumbnail(fromImage:) refuses non-finite / zero sizes.
        tstart = skins.index("static func thumbnail(fromImage")
        tend = skins.index("static func boundedImage(fromPhotoData")
        tbranch = skins[tstart:tend]
        self.assertIn("size.width.isFinite", tbranch)

    def test_image_from_art_pdf_branch_validates_size(self):
        skins = read(SKINS)
        start = skins.index("static func image(fromArt")
        end = skins.index("static func pixelSize(ofArt")
        branch = skins[start:end]
        self.assertIn("ArtThumbnailSafety.isSafePixelSize(rect.size)", branch)

    def test_detail_picker_load_is_bounded(self):
        # The detail page's photo picker must decode through the
        # bounded loader, never a full-size UIImage(data:) of the
        # picked photo.
        tool = read(WALLETTOOL)
        self.assertIn("Skins.boundedImage(fromPhotoData: data)", tool)
        skins = read(SKINS)
        self.assertIn("static func boundedImage(fromPhotoData", skins)
        bstart = skins.index("static func boundedImage(fromPhotoData")
        bend = skins.index("static func thumbnail(fromArtData")
        bbranch = skins[bstart:bend]
        self.assertIn("ArtThumbnailSafety.isSafePixelSize", bbranch)
        self.assertIn("kCGImageSourceThumbnailMaxPixelSize", bbranch)

    def test_detail_open_leaves_stage_marker(self):
        tool = read(WALLETTOOL)
        self.assertIn('[wallet] detail open \\(cardID)', tool)

    def test_swift_regression_tests_exist(self):
        swift = read(ROOT / "tests" / "WalletCardThumbnailSafetyTests.swift")
        self.assertIn("WalletCardThumbnailSafetyTests", swift)
        self.assertIn("testRejectsExcessivePixelCountEvenWhenSidesPass", swift)
        self.assertIn("testPDFRenderSizeRejectsAbnormalMediaBox", swift)


if __name__ == "__main__":
    unittest.main()
