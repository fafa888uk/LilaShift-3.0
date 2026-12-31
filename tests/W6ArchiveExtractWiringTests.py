# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for line G2 group 11: tar / gz / deb
extraction (audit 1-15).

Pins:
- all four kinds are recognised (tar, tar.gz/tgz, single .gz,
  .deb via its ar container and data.tar in gz/xz/plain form);
- tar parsing verifies header checksums and handles GNU
  longname and pax path records;
- link entries (hardlink AND symlink) are refused, and every
  file entry passes the existing CustomizationFiles guards
  with the shared size caps — no second guard implementation;
- gzip uses the Compression framework stream with a cap, and
  a failed extraction removes the partial folder;
- the extractor is registered in the hub.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EXTRACT = ROOT / "LilaShift" / "W6ArchiveExtract.swift"
HUB = ROOT / "LilaShift" / "W6FileViewerHub.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class W6ArchiveExtractWiringTests(unittest.TestCase):
    def test_kinds(self):
        src = read(EXTRACT)
        for token in ('".tar.gz"', '".tgz"', '".tar"', '".deb"', '".gz"',
                      '"!<arch>\\n"', '"data.tar"'):
            self.assertIn(token, src)
        self.assertIn("COMPRESSION_LZMA", src)
        self.assertIn("COMPRESSION_ZLIB", src)

    def test_tar_parsing_rigor(self):
        src = read(EXTRACT)
        self.assertIn("checksum", src.lower())
        self.assertIn("0x4C", src)   # GNU longname 'L'
        self.assertIn("0x78", src)   # pax 'x'
        self.assertIn("parsePaxPath", src)

    def test_guards_reused_and_links_refused(self):
        src = read(EXTRACT)
        self.assertIn("CustomizationFiles.checked(entry.name, in: folder, missing: true)", src)
        self.assertIn("CustomizationFiles.maximumFile", src)
        self.assertIn("CustomizationFiles.maximumTotal", src)
        # '1' hardlink / '2' symlink case falls into unsafeEntry.
        self.assertIn("case 0x31, 0x32:", src)
        self.assertIn("throw W6ArchiveExtractError.unsafeEntry", src)
        self.assertIn("maximumEntries = 4000", src)

    def test_partial_folder_removed_on_failure(self):
        src = read(EXTRACT)
        self.assertIn("try? FileManager.default.removeItem(at: folder)", src)
        self.assertIn('action: "extract"', src)

    def test_hub_registration(self):
        hub = read(HUB)
        self.assertIn("W6ArchiveKind.of(url) != nil", hub)
        self.assertIn("W6ArchiveExtractView(url: url)", hub)


if __name__ == "__main__":
    unittest.main()
