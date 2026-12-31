# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the native TikTok Liquid Glass writer.

The TikTok entry used to route through a ported upstream
store; the native writer in AppGlassTikTok.swift is
LilaShift's own implementation built from storage-format
facts (key names, paths, container formats). These checks
pin that the native route is the one wired up, that the
write-set facts and the transaction/rollback discipline are
present in the source, and that the Swift behaviour tests
exist. The Swift tests themselves need Xcode; these checks
run anywhere.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APPGLASS = ROOT / "LilaShift" / "Facet" / "AppGlass"
TIKTOK = APPGLASS / "AppGlassTikTok.swift"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class TikTokGlassWiringTests(unittest.TestCase):
    def test_native_writer_not_the_ported_store(self):
        source = TIKTOK.read_text(encoding="utf-8")
        self.assertIn("TikTokGlassEngine", source)
        self.assertIn("TikTokGlassCodec", source)
        # The TikTok route must not go through the ported
        # store, and the native file names no upstream
        # project or author.
        self.assertNotIn("ZBTikTokStore", source)
        self.assertNotIn("TikTokCodec", source)
        self.assertNotIn("GlassForSlabs", source)
        self.assertNotIn("GlassAssistant", source)
        self.assertNotIn("VincentGan", source)

    def test_write_set_facts_present(self):
        source = TIKTOK.read_text(encoding="utf-8")
        for needle in (
            "com.aweme.AWEStorage.foundation",
            "com.aweme.abtestManager.persistDataKey",
            "aweme.snssdk.com.v1.settings",
            "com.aweme.TTKLibraCommonManager.groupData",
            "ttk_tabbar_liquid_glass_config",
            "ttk_tabbar_liquid_glass_enabled",
            "ttk_tabbar_non_fullscreen_liquid_glass_enabled",
            "infra-filestorage/ab_chunk/regular",
            "com.aweme.TTKLibraCommonManager.groupData.chunk",
            "__metadata",
            "UnifyStorage.sqlite",
            "UNIFYTABLE",
        ):
            self.assertIn(needle, source, needle)

    def test_transaction_baseline_and_rollback_discipline(self):
        source = TIKTOK.read_text(encoding="utf-8")
        for needle in (
            "BEGIN IMMEDIATE",
            "COMMIT",
            "ROLLBACK",
            "wal_checkpoint",
            "captureBaselineIfNeeded",
            "func rollback",
            "func stage",
            "func commit",
            "func restore",
            # FvS1 envelope header bytes ("FvS1" + LE32 v1).
            "0x46, 0x76, 0x53, 0x31",
            # ttzip wrapper preserved per record.
            "ttzip",
        ):
            self.assertIn(needle, source, needle)

    def test_zstd_compression_declared_and_licensed(self):
        header = (APPGLASS / "Vendor" / "LilaZstd.h").read_text(
            encoding="utf-8")
        self.assertIn("ZSTD_compress", header)
        self.assertIn("ZSTD_compressBound", header)
        # The vendored zstd keeps its BSD license alongside.
        license_text = (
            APPGLASS / "Upstream" / "Vendor" / "Zstd" / "LICENSE"
        ).read_text(encoding="utf-8")
        self.assertIn("Redistribution and use", license_text)

    def test_catalog_and_view_carry_tiktok_facts(self):
        catalog = (APPGLASS / "AppGlassCatalog.swift").read_text(
            encoding="utf-8")
        self.assertIn("com.zhiliaoapp.musically", catalog)
        self.assertIn("ab_chunk", catalog)
        view = (APPGLASS / "AppGlassView.swift").read_text(
            encoding="utf-8")
        # Honest copy: the adapted TikTok version and the
        # fully-quit precondition are stated on the card.
        self.assertIn("48.3.0", view)
        self.assertIn("AppGlassCatalog.tiktok.id", view)

    def test_swift_behaviour_tests_exist(self):
        tests = read("tests/AppGlassTests.swift")
        for needle in (
            "testTikTokEnableThenDisableRestoresPerKey",
            "testTikTokCommitFailureRollsBackDatabase",
            "testTikTokCommitFailureRollsBackChunk",
            "testTikTokPreconditionsRefuseBeforeWriting",
            "testTikTokGroupDataPlaceholderStaysUntouched",
            "testTikTokRestorePutsBackBaselineBytes",
            "testTikTokCodecWrappersRoundTrip",
            "testTikTokChunkEnvelopeRoundTrip",
        ):
            self.assertIn(needle, tests, needle)


if __name__ == "__main__":
    unittest.main()
