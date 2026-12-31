# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 7: media/image preview
(W-20e) and the Quick Look entry (audit 1-13).

Pins:
- Quick Look is a QLPreviewController representable (public
  API) and is offered for every file from the hub;
- the image preview supports pinch zoom and pan with a
  double-tap reset;
- video and audio go through AVPlayer / VideoPlayer;
- viewer switching lives in the hub: media files list the
  media preview next to Quick Look and the other viewers.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MEDIA = ROOT / "LilaShift" / "W6MediaPreview.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6MediaPreviewWiringTests(unittest.TestCase):
    def test_quicklook_public_api(self):
        src = read(MEDIA)
        self.assertIn("QLPreviewController", src)
        self.assertIn("QLPreviewControllerDataSource", src)
        self.assertIn("import QuickLook", src)

    def test_image_zoom_and_pan(self):
        src = read(MEDIA)
        self.assertIn("MagnifyGesture()", src)
        self.assertIn("DragGesture()", src)
        self.assertIn("onTapGesture(count: 2)", src)

    def test_media_player(self):
        src = read(MEDIA)
        self.assertIn("AVPlayer(url: url)", src)
        self.assertIn("VideoPlayer(player: player)", src)
        self.assertIn("import AVKit", src)

    def test_hub_registers_media_and_quicklook(self):
        hub = read(HUB)
        self.assertIn("W6QuickLookView(url: url)", hub)
        self.assertIn("W6ImagePreviewView(url: url)", hub)
        self.assertIn("W6MediaPlayerView(url: url)", hub)
        self.assertIn("W6MediaKind.of(url)", hub)


if __name__ == "__main__":
    unittest.main()
