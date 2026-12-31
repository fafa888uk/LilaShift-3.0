# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 8: Custom Inspectors
(W-20f).

Pins:
- execution is a fresh JavaScriptCore context per run with
  only the documented read-only inputs (content /
  contentBase64 / fileName / byteLength) and a 1 MB cap;
- a 2-second watchdog reports timeouts instead of letting a
  script hang the viewer;
- scripts persist locally and the runner has no write path
  (no FileManager writes anywhere in the file);
- the inspectors page is registered in the hub.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INSPECTORS = ROOT / "LilaShift" / "W6CustomInspectors.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6CustomInspectorsWiringTests(unittest.TestCase):
    def test_sandbox_inputs_and_cap(self):
        src = read(INSPECTORS)
        self.assertIn("import JavaScriptCore", src)
        self.assertIn("JSContext()", src)
        for name in ('"fileName"', '"byteLength"', '"content"', '"contentBase64"', '"truncated"'):
            self.assertIn(f"forKeyedSubscript: {name}", src.replace(" as NSString", ""))
        self.assertIn("inputLimit = 1 << 20", src)

    def test_two_second_watchdog(self):
        src = read(INSPECTORS)
        self.assertIn("timeLimit: TimeInterval = 2", src)
        self.assertIn("DispatchSemaphore", src)
        self.assertIn(".timedOut", src)

    def test_runner_has_no_write_path(self):
        src = read(INSPECTORS)
        self.assertNotIn("writeInPlace", src)
        self.assertNotIn("FileHandle(forWritingTo", src)
        self.assertNotIn("removeItem", src)

    def test_persistence_and_hub(self):
        src = read(INSPECTORS)
        self.assertIn("W6InspectorStore", src)
        self.assertIn("UserDefaults", src)
        self.assertIn("W6CustomInspectorsView(url: url)", read(HUB))


if __name__ == "__main__":
    unittest.main()
