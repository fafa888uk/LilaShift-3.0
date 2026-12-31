# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks pinning the wallet card code to upstream.

Device reports, in order:
- 58000059/58000060: opening Wallet Cards crashed (scan path).
- 58000061: the list opens, tapping ANY card crashes.
- 58000062: tapping a card STILL crashes, after scan thumbnail
  production was reverted to image(fromArt:) -> thumbnail(fromImage:).

The 58000062 revert kept every non-upstream layer the two failed
fixes had added around that pipeline (modified Skins.image(fromArt:)
with pixel gates and capped PDF rendering, firstArtCandidate size
gates, per-card autoreleasepool/logging, NSRecursiveLock, and the
ImageIO thumbnail producers). Per the user's instruction the wallet
implementation was re-checked against the original open-source
source — Facet v0.2.3 by huami (GPL-3.0),
https://github.com/huami1314/Facet/releases/tag/v0.2.3 — and the
upstream files were ported back verbatim:

- LilaShift/Facet/Core/CardStore.swift  (upstream Sources/Core/)
- LilaShift/Facet/Core/Skins.swift      (upstream Sources/Core/)
- LilaShift/Facet/Core/WalletCard.swift (upstream Sources/Core/,
  one localisation adaptation: subtitle uses L("Artwork replaced"))

These checks pin that arrangement so a merge cannot silently
re-introduce the post-transplant wallet layers again. The detail
page's stage marker stays (diagnostics only, not upstream logic).
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CARDSTORE = ROOT / "LilaShift" / "Facet" / "Core" / "CardStore.swift"
SKINS = ROOT / "LilaShift" / "Facet" / "Core" / "Skins.swift"
WALLETTOOL = ROOT / "LilaShift" / "Facet" / "App" / "WalletCardTool.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class WalletCardUpstreamPortTests(unittest.TestCase):
    def test_scan_uses_upstream_pipeline_and_reader(self):
        store = read(CARDSTORE)
        self.assertIn("let art = readFirstArt(dir)", store)
        self.assertIn(
            "let thumb = art.flatMap(Skins.image(fromArt:))"
            ".flatMap { Skins.thumbnail(fromImage: $0) }", store)
        self.assertIn("let hash = art.map { Self.digest($0) } ?? \"-\"", store)

    def test_scan_has_no_post_transplant_layers(self):
        store = read(CARDSTORE)
        for token in ("firstArtCandidate", "NSRecursiveLock",
                      "Skins.pixelSize(ofArt:", "BackupEngine.sha256Hex"):
            self.assertNotIn(token, store)
        # Upstream digest is CryptoKit SHA256 in-file.
        self.assertIn("import CryptoKit", store)
        self.assertIn("SHA256.hash(data: data)", store)

    def test_skins_is_upstream_surface(self):
        skins = read(SKINS)
        for token in ("ArtThumbnailSafety", "thumbnailPNG(fromArt",
                      "thumbnail(fromArtData", "boundedImage(fromPhotoData",
                      "pixelSize(ofArt", "maxArtBytes", "maxRenderDimension"):
            self.assertNotIn(token, skins)
        # Upstream image(fromArt:): raster first via UIImage(data:),
        # PDF rendered at its raw media-box size.
        self.assertIn("if let image = UIImage(data: data) { return image }", skins)
        self.assertIn("UIGraphicsImageRenderer(size: rect.size, format: format)", skins)
        self.assertIn("cg.scaleBy(x: 1, y: -1)", skins)

    def test_detail_picker_matches_upstream(self):
        tool = read(WALLETTOOL)
        self.assertIn("let image = UIImage(data: data)", tool)
        self.assertNotIn("boundedImage", tool)

    def test_detail_open_leaves_stage_marker(self):
        tool = read(WALLETTOOL)
        self.assertIn('[wallet] detail open', tool)
        self.assertNotIn('[wallet] detail open \\(cardID)', tool)

    def test_swift_upstream_behavior_tests_exist(self):
        swift = read(ROOT / "tests" / "SandboxTokenAutoImportTests.swift")
        self.assertIn("WalletCardUpstreamBehaviorTests", swift)
        self.assertIn("testImageFromArtRendersPDFArt", swift)


if __name__ == "__main__":
    unittest.main()
