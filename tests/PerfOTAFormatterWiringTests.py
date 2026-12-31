"""Wiring checks for PERF-AUDIT P3-1 (OTA date formatters).

Three OTA surfaces allocated a fresh ISO8601DateFormatter per
row; parsing now goes through one shared, lock-serialized
formatter.
"""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


class PerfOTAFormatterTests(unittest.TestCase):
    def test_shared_formatter_exists(self):
        models = read("GestaltX/OTA/OTAModels.swift")
        self.assertIn("enum OTADateFormatting", models)
        self.assertIn("private static let formatter = ISO8601DateFormatter()", models)

    def test_no_per_row_allocation_left(self):
        for rel in ("GestaltX/OTA/OTAMessageCenterView.swift",
                    "GestaltX/OTA/OTAResourceCenterView.swift",
                    "GestaltX/OTA/OTAUpdateView.swift"):
            self.assertNotIn("ISO8601DateFormatter()", read(rel), rel)
            self.assertIn("OTADateFormatting.date(from:", read(rel), rel)


if __name__ == "__main__":
    unittest.main()
