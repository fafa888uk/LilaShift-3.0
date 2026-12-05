# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
import json
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


def script(name):
    path = Path(__file__).resolve().parents[1] / "scripts" / name
    spec = importlib.util.spec_from_file_location(path.stem, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


fixtures = script("generate-aurora55-perf-fixtures.py")
gallery = script("stage-personal-gallery-fixture.py")


class PersonalGalleryFixtureTests(unittest.TestCase):
    def test_converts_existing_pack_fixture_without_changing_source_or_repairing_inputs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with patch.object(fixtures, "DIMENSIONS", ((8, 12),)):
                fixtures.wallpapers(root / "wallpapers", False)
            manifest = (root / "wallpapers" / "manifest.json").read_bytes()
            target = root / "personal"
            self.assertEqual(gallery.stage(root, target), {"ready": 64, "missing": 8, "corrupt": 8})
            for i, record in enumerate(json.loads(manifest)):
                item = target / record["id"]
                entry = plistlib.loads((item / "Entry.plist").read_bytes())
                self.assertEqual(entry["id"], record["id"])
                self.assertEqual(entry["sha256"], record["sha256"])
                self.assertEqual(entry["width"], 8)
                self.assertEqual(entry["height"], 12)
                self.assertEqual((item / "Original.png").read_bytes(),
                                 (root / "wallpapers" / record["original"]).read_bytes())
                thumbnail = item / "Thumbnail.png"
                self.assertEqual(thumbnail.exists(), i < 64 or i >= 72)
                if thumbnail.exists():
                    self.assertEqual(thumbnail.read_bytes().startswith(b"\x89PNG"), i < 64)
            self.assertEqual((root / "wallpapers" / "manifest.json").read_bytes(), manifest)
            with self.assertRaises(FileExistsError):
                gallery.stage(root, target)

    def test_rejects_original_digest_mismatch_before_writing_output(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with patch.object(fixtures, "DIMENSIONS", ((8, 12),)):
                fixtures.wallpapers(root / "wallpapers", False)
            manifest = json.loads((root / "wallpapers" / "manifest.json").read_bytes())
            (root / "wallpapers" / manifest[0]["original"]).write_bytes(b"damaged synthetic original")
            target = root / "personal"
            with self.assertRaisesRegex(ValueError, "checksum mismatch"):
                gallery.stage(root, target)
            self.assertFalse(target.exists())
