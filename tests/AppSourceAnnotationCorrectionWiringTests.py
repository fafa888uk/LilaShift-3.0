#!/usr/bin/env python3
"""Verified annotation corrections for the coda catalog.

Field report (2027-01-02): the one-tap chain correctly refused
the Facet entry in the built-in coda catalog — the source
prints com.facet.app, the IPA is really com.huami.facet. A
full audit of the catalog (every listed IPA downloaded and
inspected) found six entries whose printed bundle ID and/or
version is wrong, and a fix request to the source author is
still unmerged, so the app carries a verified correction
table for that one catalog:

1. a correction fires only for the exact advertised
   bundle-ID + version pair AND the exact audited actual
   bundle-ID + version pair, and only when the entry came
   from the coda catalog URL itself — no fuzzy matching, no
   name guessing, no other source;
2. when it fires, the shared mismatch predicate re-runs as
   if the source had printed the corrected annotation, so
   every remaining check (including a declared build) still
   applies at full strength;
3. the install chain accepts the staged package under the
   same correction, installs it under the IPA's actual
   bundle ID, and says so in the success message; the
   download-only path simply reports no mismatch;
4. the two coda entries with no printed bundle ID are NOT
   in the table: they parse as synthetic IDs, were never
   blocked, and gain no new leeway here.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CENTER = (ROOT / "GestaltX/AppStore/AppSourceCenter.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


PAIRS = [
    ("com.demo.app", "1.0", "com.example.dongmangongheguo", "1.0.0"),
    ("com.facet.app", "0.4.9", "com.huami.facet", "0.4.9"),
    ("com.reloc.app", "1.0.7", "dev.reloc.ios", "1.0.7"),
    ("com.wclab.app", "2.0.5", "com.huami.wclab", "2.0.5"),
    ("com.meow.player", "1.7.0", "com.meow.player.ios", "1.7.0"),
    ("org.ppsspp.ppsspp", "2.0.2", "org.ppsspp.ppsspp", "20000.2.0"),
]


class CorrectionTableTests(unittest.TestCase):
    def test_table_holds_exactly_the_audited_pairs(self):
        table = body_of(CENTER, "codaAnnotationCorrections",
                        "static func verifiedAnnotationCorrection")
        self.assertEqual(table.count("VerifiedAnnotationCorrection("), len(PAIRS))
        for advertised_id, advertised_version, actual_id, actual_version in PAIRS:
            self.assertIn(f'advertisedBundleID: "{advertised_id}"', table)
            self.assertIn(f'advertisedVersion: "{advertised_version}"', table)
            self.assertIn(f'actualBundleID: "{actual_id}"', table)
            self.assertIn(f'actualVersion: "{actual_version}"', table)

    def test_missing_bundle_entries_are_not_in_the_table(self):
        table = body_of(CENTER, "codaAnnotationCorrections",
                        "static func verifiedAnnotationCorrection")
        # GestaltEdit and 果多 print no bundle ID; they parse
        # as synthetic IDs and were never blocked, so the table
        # must not grow entries (or leeway) for them.
        self.assertNotIn("me.ssus.gestaltedit1", table)
        self.assertNotIn("me.rrmm.hongguo", table)

    def test_matcher_is_fail_closed_on_source_and_both_pairs(self):
        matcher = body_of(CENTER, "static func verifiedAnnotationCorrection",
                          "static func annotationMismatch")
        self.assertIn("sourceURL.absoluteString == AppSourceCenter.codaCatalog", matcher)
        self.assertIn("$0.advertisedBundleID == advertisedBundleID", matcher)
        self.assertIn("$0.advertisedVersion == advertisedVersion", matcher)
        self.assertIn("$0.actualBundleID == actualBundleID", matcher)
        self.assertIn("$0.actualVersion == actualVersion", matcher)

    def test_predicate_reruns_with_the_corrected_annotation(self):
        predicate = body_of(CENTER, "static func annotationMismatch", "func fetchIPA")
        self.assertIn("verifiedAnnotationCorrection(", predicate)
        self.assertIn("correctedApp.bundleIdentifier = correction.actualBundleID", predicate)
        self.assertIn("correctedVersion.version = correction.actualVersion", predicate)
        self.assertIn("return annotationMismatch(app: correctedApp, "
                      "version: correctedVersion, info: info)", predicate)
        # The ordinary checks still follow, unchanged.
        self.assertIn("guard let actual = info.version, !actual.isEmpty else { return true }",
                      predicate)
        self.assertIn("build != info.build", predicate)


class PlumbingTests(unittest.TestCase):
    def test_fetches_receive_and_pass_the_source(self):
        fetch_ipa = body_of(CENTER, "func fetchIPA", "func fetchDownload")
        self.assertIn("sourceURL: URL? = nil", fetch_ipa)
        self.assertIn("sourceURL: sourceURL", fetch_ipa)
        fetch_download = body_of(CENTER, "func fetchDownload",
                                 "nonisolated static func fetchInspected")
        self.assertIn("sourceURL: URL? = nil", fetch_download)
        self.assertIn("sourceURL: sourceURL", fetch_download)

    def test_centre_threads_its_source_url_through(self):
        wrapper = body_of(CENTER, "private func downloadPackage(", "func install(app:")
        self.assertIn("sourceURL: URL) async throws -> URL", wrapper)
        self.assertIn("reader.fetchIPA(app: app, version: version, sourceURL: sourceURL",
                      wrapper)
        self.assertIn("reader.fetchDownload(app: app, version: version, sourceURL: sourceURL",
                      wrapper)
        install = body_of(CENTER, "func install(app:", "func confirmRename(")
        self.assertIn("downloadPackage(app: app, version: version,", install)
        self.assertIn("sourceURL: sourceURL)", install)
        download = body_of(CENTER, "func download(app: AppSourceApp, version: AppSourceVersion,",
                           "func shareableDownload")
        self.assertIn("downloadForKeeping(app: app, version: version,", download)
        self.assertIn("sourceURL: sourceURL)", download)

    def test_install_gate_accepts_the_corrected_identity(self):
        install = body_of(CENTER, "func install(app:", "func confirmRename(")
        self.assertIn("AppSourceReader.verifiedAnnotationCorrection(", install)
        self.assertIn("actualBundleID: staged.bundleID, actualVersion: staged.version",
                      install)
        self.assertIn("|| correction != nil", install)
        self.assertIn("annotationCorrection: correction", install)

    def test_finish_install_uses_actual_id_and_says_so(self):
        finish = body_of(CENTER, "private func finishInstall(", "// MARK: Auto-update")
        self.assertIn("annotationCorrection != nil || app.hasSyntheticBundleID", finish)
        self.assertIn("installedID = pending.bundleID", finish)
        # The link still keys update checks to the printed ID.
        self.assertIn("link.sourceBundleID = app.bundleIdentifier", finish)
        # Tracking registers the ID that was actually installed.
        self.assertIn("id: installedID, source: sourceURL.absoluteString", finish)
        self.assertIn("源里标注有误，已按 IPA 实际信息安装", finish)


if __name__ == "__main__":
    unittest.main()
