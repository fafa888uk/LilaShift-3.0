# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 group 7: tr/ar locales + TW/HK picker split."""
import json, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_tables_exist(self):
        for name in ("tr.json","ar.json"):
            d=json.loads(read(f"localization/{name}")); self.assertGreater(len(d), 400)
    def test_picker_split_and_new_locales(self):
        loc = read("GestaltX/Localization.swift")
        self.assertIn('"zh-Hant-TW"', loc); self.assertIn('"zh-Hant-HK"', loc)
        self.assertIn('("tr", "Türkçe")', loc); self.assertIn('("ar", "العربية")', loc)
        shared = read("Shared/SharedAppGroups.swift")
        self.assertIn('"tr", "ar"', shared); self.assertIn('"zh-Hant-TW": return', shared)
    def test_catalog_has_tr_ar(self):
        cat = json.loads(read("GestaltX/Localizable.xcstrings"))
        locs=set()
        for e in cat["strings"].values(): locs |= set(e["localizations"])
        self.assertIn("tr", locs); self.assertIn("ar", locs)
if __name__ == "__main__": unittest.main()
