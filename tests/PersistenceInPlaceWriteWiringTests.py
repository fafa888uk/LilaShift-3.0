# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the line-E persistence audit (item 1):
every MobileGestalt-cache / system-plist write path must use the
in-place write protocol — pwrite from offset 0, ftruncate only a
shorter tail, F_FULLFSYNC (fsync fallback) — and must never open
the target with O_TRUNC or replace it by rename/temp-file swap.

Pins:
- DevicePlistWriter (the GestaltFileStore.commit device path)
  already implements the protocol and stays that way;
- Splork CacheTokenAccess (region write / backup restore / RW
  probe) routes through MGInPlaceWrite with no O_TRUNC open left;
- the hotd0g shim's hd_write_file no longer opens O_TRUNC and
  finishes with ftruncate + F_FULLFSYNC;
- Hotd0g.writeDescriptor lands bytes with pwrite and flushes
  with F_FULLFSYNC.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


def code_only(text):
    """Strip // and /* */ comments so a protocol note in a comment
    cannot satisfy (or trip) a code-level pin."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return "\n".join(line.split("//")[0] for line in text.splitlines())


class PersistenceInPlaceWriteWiringTests(unittest.TestCase):
    def test_device_plist_writer_protocol(self):
        src = code_only(read("LilaShift/DevicePlistWriter.swift"))
        for token in ("pwrite", "ftruncate", "F_FULLFSYNC"):
            self.assertIn(token, src, token)
        self.assertNotIn("replaceItemAt", src)

    def test_cache_token_access_in_place(self):
        src = code_only(read("LilaShift/Splork/CacheTokenAccess.m"))
        self.assertIn("MGInPlaceWrite", src)
        self.assertIn("pwrite", src)
        self.assertIn("ftruncate", src)
        self.assertIn("F_FULLFSYNC", src)
        self.assertNotIn("O_TRUNC", src)
        # Both the region write and the backup restore go through
        # the in-place helper (definition + two call sites minimum).
        self.assertGreaterEqual(src.count("MGInPlaceWrite("), 3)

    def test_hotd0g_shim_write_file_in_place(self):
        src = code_only(read("LilaShift/Facet/Access/Hotd0gShim.m"))
        start = src.index("hd_write_file")
        body = src[start:start + 4000]
        self.assertNotIn("O_TRUNC", body)
        self.assertIn("ftruncate", body)
        self.assertIn("F_FULLFSYNC", body)

    def test_hotd0g_swift_descriptor_pwrite_fullfsync(self):
        src = code_only(read("LilaShift/Facet/Core/Hotd0g.swift"))
        start = src.index("writeDescriptor")
        body = src[start:start + 3000]
        self.assertIn("Darwin.pwrite", body)
        self.assertIn("F_FULLFSYNC", body)
        self.assertIn("ftruncate", body)


if __name__ == "__main__":
    unittest.main()
