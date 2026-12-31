# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the timestamped signing record.

The persisted last-result record (aurora.signing.lastResult)
survives relaunches and version changes; without a time it was
indistinguishable from the outcome of the operation just
attempted — a leftover "protected package" failure from an old
import read as the current build failing. Pins: the record
writes a timestamp, the centre republishes it on launch, and
the idle displays use the timestamped text while the live
progress line keeps the raw message.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")


class SigningLastResultTimeTests(unittest.TestCase):
    def test_record_writes_timestamp(self):
        self.assertIn('"aurora.signing.lastResultAt"', CENTER)
        self.assertIn("defaults.set(now, forKey: Self.lastAtKey)", CENTER)
        self.assertIn("var messageAt: Date?", CENTER)

    def test_display_text_appends_time(self):
        self.assertIn("var lastResultDisplayText: String", CENTER)
        self.assertIn("lastResultDateFormatter", CENTER)

    def test_idle_displays_use_timestamped_text(self):
        self.assertIn('signCopy("上次操作：", "Last operation: ") + center.lastResultDisplayText',
                      VIEW)
        self.assertIn("center.busy ? center.message : center.lastResultDisplayText", VIEW)


if __name__ == "__main__":
    unittest.main()
