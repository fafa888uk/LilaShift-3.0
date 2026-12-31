from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(relative):
    return (ROOT / relative).read_text(encoding="utf-8")


class SigningImportSizeTests(unittest.TestCase):
    """Large-IPA import: the signing centre's size budget must fit
    real 600 MB-class packages. The old per-entry ceiling
    (512 MiB uncompressed) rejected them with the importLimit
    error even though extraction already streams in chunks."""

    def test_archive_budget_constants_raised(self):
        source = read("LilaShift/Signing/SigningArchive.swift")
        self.assertIn("static let maxIPAFileBytes = 2 << 30", source)
        self.assertIn("static let maxIPAEntryBytes: UInt64 = 2 << 30", source)
        self.assertIn("static let maxIPATotalBytes: UInt64 = 4 << 30", source)
        # The extract guards go through the named budget, not the
        # old literals.
        self.assertIn("size > 0, size <= maxIPAFileBytes", source)
        self.assertIn("item.uncompressedSize <= maxIPAEntryBytes", source)
        self.assertIn("guard total <= maxIPATotalBytes", source)
        self.assertNotIn("512 << 20", source)

    def test_existing_archive_validation_kept(self):
        source = read("LilaShift/Signing/SigningArchive.swift")
        # Empty files, entry-count, symlink and Info.plist checks
        # stay in force; only the size ceilings moved.
        self.assertIn("size > 0", source)
        self.assertIn("count <= 40_000", source)
        self.assertIn("item.type != .symlink", source)
        self.assertIn('parts.last == "Info.plist" && item.uncompressedSize > 2 << 20', source)
        self.assertIn("guard crc == item.checksum, size == item.uncompressedSize", source)

    def test_worker_uses_the_shared_budget(self):
        source = read("LilaShift/Signing/SigningWorker.swift")
        self.assertIn("bytes <= SigningArchive.maxIPAFileBytes", source)
        self.assertNotIn("bytes <= 1 << 30", source)

    def test_routed_inbox_ipa_limit_matches(self):
        source = read("Shared/SharedFileRouting.swift")
        self.assertIn("case .ipa: 2 << 30", source)
        # Staging and claiming stay chunked copies, never a
        # whole-file read into memory.
        self.assertIn("input.read(upToCount: 256 * 1024)", source)

    def test_inspector_streams_executable_instead_of_loading_it(self):
        source = read("LilaShift/DVTPort/Core/DVTInstallPipeline.swift")
        self.assertIn("executableReports(archive, appPrefix", source)
        self.assertIn("try executableReports(archive", source)
        # The executable entry no longer goes through the
        # whole-entry in-memory reader.
        self.assertNotIn("entryData(archive, appPrefix", source)
        self.assertIn("options: .mappedIfSafe", source)
        # Info.plist still uses the small in-memory reader and the
        # error taxonomy is unchanged.
        self.assertIn("let infoData = try entryData(archive, infoEntry.path)", source)
        for token in ['"missing-entry"', '"entry-extract-failed"', '"executable-not-macho"']:
            self.assertIn(token, source)


if __name__ == "__main__":
    unittest.main()
