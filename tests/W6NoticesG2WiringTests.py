# SPDX-License-Identifier: GPL-3.0-only
"""Registration checks for line G2: the GPL-3.0 design
references behind the viewer line (WQFiles and Regitela) must
be recorded in BOTH third-party notice files, and the two
files must stay byte-identical."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NOTICES = ROOT / "THIRD_PARTY_NOTICES.md"
IN_APP = ROOT / "LilaShift" / "Licenses" / "ThirdPartyNotices.txt"


class W6NoticesG2WiringTests(unittest.TestCase):
    def test_both_projects_registered_in_both_files(self):
        for path in (NOTICES, IN_APP):
            text = path.read_text(encoding="utf-8")
            with self.subTest(file=path.name):
                self.assertIn("kolbicz/WQFiles (GPL-3.0)", text)
                self.assertIn("6d. Regitela (design reference, GPL-3.0)", text)
                self.assertIn("https://github.com/ichitaso/Regitela", text)
                self.assertIn("W6 viewer line", text)

    def test_files_in_sync(self):
        self.assertEqual(NOTICES.read_bytes(), IN_APP.read_bytes())


if __name__ == "__main__":
    unittest.main()
