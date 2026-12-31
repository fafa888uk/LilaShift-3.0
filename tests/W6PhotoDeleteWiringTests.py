# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 9: DCIM deletion through
the Photos library (W-07).

Pins:
- the library route uses the public Photos API
  (PHPhotoLibrary.performChanges + PHAssetChangeRequest),
  requests read-write authorization first, and matches the
  file to its asset by original filename via PHAssetResource;
- both routes are offered side by side, with the Recently
  Deleted (~30 days) and thumbnail-difference wording on the
  page;
- the direct route takes a safety-net backup before removing
  the file, and protected media folders are refused;
- the entry appears in the hub only for DCIM media.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PHOTO = ROOT / "LilaShift" / "W6PhotoDelete.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6PhotoDeleteWiringTests(unittest.TestCase):
    def test_photos_api_route(self):
        src = read(PHOTO)
        self.assertIn("import Photos", src)
        self.assertIn("PHPhotoLibrary.requestAuthorization(for: .readWrite)", src)
        self.assertIn("PHAssetChangeRequest.deleteAssets", src)
        self.assertIn("PHAssetResource.assetResources(for: asset)", src)
        self.assertIn("originalFilename", src)

    def test_wording_states_both_differences(self):
        src = read(PHOTO)
        self.assertIn("about 30 days", src)
        self.assertIn("Thumbnails the Photos library generated can remain behind", src)

    def test_direct_route_backs_up_and_protects_folders(self):
        src = read(PHOTO)
        direct = src[src.index("static func deleteFileDirectly"):]
        self.assertLess(direct.index("W6EditorSafety.backup(url)"),
                        direct.index("FileManager.default.removeItem(at: url)"))
        self.assertIn("isProtectedFolder", src)
        for name in ('"Purchases"', '"Recordings"', '"Books"', '"DCIM"', '"PhotoData"', '"iTunes_Control"'):
            self.assertIn(name, src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn("W6PhotoLibraryDelete.isDCIMMedia(url)", hub)
        self.assertIn("W6PhotoDeleteView(url: url)", hub)


if __name__ == "__main__":
    unittest.main()
