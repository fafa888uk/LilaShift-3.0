# SPDX-License-Identifier: GPL-3.0-only
import importlib.util
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("sync", ROOT / "scripts/sync-aurora-public.py")
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


class AuroraPublicReleaseTests(unittest.TestCase):
    def test_current_cards_history_and_changelogs(self):
        for name, expected in sync.outputs().items():
            with self.subTest(file=name):
                self.assertTrue((ROOT / name).read_text(encoding="utf-8") == expected, name)
        for name in ("docs/FAQ_ZH-CN.md", "docs/INSTALL_ZH-CN.md", *sync.READMES):
            page = (ROOT / name).read_text(encoding="utf-8")
            self.assertNotRegex(page, r"releases/download/v5\.[13]\.[0-9]+/")
            self.assertIn("https://fafa888.uk/downloads/", page)

    def test_rejects_revocation_mismatches_and_release_reuse(self):
        doc = json.loads((ROOT / sync.CHANNEL).read_text(encoding="utf-8"))
        for invalid in ({"channel": "beta"}, {"revoked": True}, {"status": "draft"}, {"signature": ""},
                        {"downloadURL": "https://example.invalid/wrong.ipa"}):
            with self.assertRaises(ValueError):
                sync.validate({**doc, **invalid})
        history = json.loads((ROOT / sync.HISTORY).read_text(encoding="utf-8"))
        self.assertEqual(sync.history(history, doc), history)
        with self.assertRaises(ValueError):
            sync.history(history, {**doc, "sha256": "0" * 64})

    def test_later_build_updates_only_published_fields(self):
        doc = json.loads((ROOT / sync.CHANNEL).read_text(encoding="utf-8"))
        future = dict(doc, version="9.9.9", buildNumber=99999999, fileSize=12345,
                      downloadURL=sync.BASE + "/v9.9.9/LilaShift_Aurora_9.9.9_99999999_unsigned.ipa")
        for name in sync.READMES:
            page = (ROOT / name).read_text(encoding="utf-8")
            updated = sync.card(page, future)
            self.assertIn(future["downloadURL"], updated)
            self.assertIn("12345 bytes", updated)
            self.assertEqual(sync.card(updated, doc), page)
        result = sync.history({"releases": [doc]}, future)
        self.assertEqual(result["releases"][1], doc)
        with self.assertRaises(ValueError):
            sync.history(result, doc)
