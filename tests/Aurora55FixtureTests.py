# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
import json
import plistlib
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

generator = Path(__file__).resolve().parents[1] / "scripts" / "generate-aurora55-perf-fixtures.py"
spec = importlib.util.spec_from_file_location("fixture_generator", generator)
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)


class Aurora55FixtureTests(unittest.TestCase):
    def test_png_is_deterministic_and_matches_declared_dimensions(self):
        first = fixture.png(32, 64, 5)
        self.assertEqual(first, fixture.png(32, 64, 5))
        self.assertNotEqual(first, fixture.png(32, 64, 6))
        self.assertEqual(first[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">II", first[16:24]), (32, 64))

    def test_gallery_has_missing_and_corrupt_preview_cases_and_imports(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(fixture, "DIMENSIONS", ((8, 12),)):
            root = Path(tmp)
            fixture.wallpapers(root, True)
            index = json.loads((root / "manifest.json").read_bytes())
            self.assertEqual(len(index), 80)
            self.assertEqual([row["preview"] for row in index], ["ready"] * 64 + ["missing"] * 8 + ["corrupt"] * 8)
            for i, row in enumerate(index):
                original = root / row["original"]
                pack = plistlib.loads((original.parent.parent / "Pack.plist").read_bytes())
                self.assertEqual(pack["id"], row["id"])
                self.assertEqual(fixture.checksum(original.read_bytes()), row["sha256"])
                preview = original.parent.parent / "Preview.png"
                self.assertEqual(preview.exists(), i < 64 or i >= 72)
                self.assertEqual("preview" in pack, preview.exists())
                if preview.exists():
                    self.assertEqual(preview.read_bytes().startswith(b"\x89PNG"), i < 64)
            with zipfile.ZipFile(root / "Import" / "Fixture 01.zip") as archive:
                self.assertEqual(archive.read("descriptors/fixture/Original.png"),
                                 (root / index[0]["original"]).read_bytes())

    def test_catalog_and_logs_include_edge_cases(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fixture.search_and_logs(root)
            search = json.loads((root / "search.json").read_bytes())
            self.assertGreaterEqual(len(search["pages"]), 45)
            self.assertGreaterEqual(len(search["presets"]), 46)
            self.assertIn("extra.nodeSubscription", search["aliases"])
            self.assertEqual(search["rapidQueries"][-1], "wallpaper")
            logs = [json.loads(line) for line in (root / "structured-logs.jsonl").read_text(encoding="utf-8").splitlines()]
            self.assertEqual(len(logs), 20_000)
            self.assertEqual({entry["level"] for entry in logs}, {"info", "warning", "error"})
            self.assertIn("UniqueDeviceID", logs[0]["detail"])
