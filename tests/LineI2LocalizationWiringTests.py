# SPDX-License-Identifier: GPL-3.0-only
"""Line I2 group 7: TW/HK picker split shipped; tr/ar tables are
synced from upstream but STAGED (partial coverage) — the repo's
completeness gate forbids shipping a locale until every key is
translated, and the upstream tables cover only part of the key set."""
import json, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
class T(unittest.TestCase):
    def test_staged_tables_exist(self):
        for name in ("tr.json","ar.json"):
            d=json.loads(read(f"localization/upstream-partial/{name}"))
            self.assertGreater(len(d), 400)
            # staged, not in the shipped localization/*.json set
            self.assertFalse((ROOT/"localization"/name).exists())
    def test_picker_split(self):
        loc = read("LilaShift/Localization.swift")
        self.assertIn('"zh-Hant-TW"', loc); self.assertIn('"zh-Hant-HK"', loc)
        shared = read("Shared/SharedAppGroups.swift")
        self.assertIn('"zh-Hant-TW": return', shared); self.assertIn('"zh-Hant-HK": return', shared)
    def test_governance_note(self):
        self.assertIn("upstream-partial", read("localization/GOVERNANCE.md"))
if __name__ == "__main__": unittest.main()
