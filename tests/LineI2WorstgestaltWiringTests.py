# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 group 1: worstgestalt editor parity wiring."""
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_catalog_row_tap_stages_edit(self):
        v = read("LilaShift/LowPortViews.swift")
        self.assertIn("catalogDraft", v); self.assertIn("FieldDraft(originalKey: entry.key", v)
        self.assertIn("FieldDraft(key: entry.key)", v)  # key absent from cache can still start
        self.assertIn(".sheet(item: $catalogDraft)", v)
    def test_json_direct_input(self):
        d = read("LilaShift/GestaltDocument.swift")
        self.assertIn("parseJSONPlist", d); self.assertIn('trimmed.hasPrefix("json:")', d)
        self.assertIn('trimmed.hasPrefix("{")', d)
    def test_top_level_rename_and_delete(self):
        m = read("LilaShift/GestaltManager.swift")
        self.assertNotIn("Top-level keys cannot be renamed", m)
        self.assertIn("func removeTopLevelField", m); self.assertIn("doc.setTopLevel(nil, for: originalKey)", m)
        v = read("LilaShift/MGControlViews.swift")
        self.assertIn("deletesTopKey", v); self.assertIn("model.removeTopLevelField(key)", v)
        self.assertNotIn("Top-level keys cannot be renamed or deleted.", v)
if __name__ == "__main__": unittest.main()
