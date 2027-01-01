#!/usr/bin/env python3
"""Source detail page: download and sign-install are separate actions.

Field report (2027-01-02): the Facet entry in a community source
advertises bundle ID com.facet.app while the real IPA is
com.huami.facet. The one-tap chain correctly refused to install
it — but the user could not even keep the downloaded file, so
there was no way to sign it with another tool either.

The fix splits the two actions without weakening any check:
1. the detail page offers Download next to the one-tap
   Download-sign-install button, and every version row offers
   Download next to Install;
2. download-only runs the same transport, digest and package
   inspection, but a source-annotation mismatch is reported,
   not thrown — the file is kept;
3. the one-tap path still treats mismatch as fatal, through the
   single shared `annotationMismatch` definition;
4. the kept file is staged through the signing centre's
   existing import, so it shows up as the pending import on the
   Signing page and can be signed/installed from there;
5. the downloaded entry on the detail page carries a share /
   export action (system share sheet, so the user can hand the
   IPA to Files or another signing tool) and a route to the
   Signing page, and it only offers the file while that staged
   package is still the pending import.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CENTER = (ROOT / "GestaltX/AppStore/AppSourceCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/AppStore/AppSourceView.swift").read_text(encoding="utf-8")
SIGNING_CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
SIGNING_WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class MismatchDefinitionTests(unittest.TestCase):
    def test_single_shared_mismatch_definition(self):
        self.assertEqual(CENTER.count("static func annotationMismatch"), 1)
        predicate = body_of(CENTER, "static func annotationMismatch", "func fetchIPA")
        # ESign entries (synthetic IDs) skip only the identity
        # comparison; the version and build checks still run, so
        # there is no early return that exempts them wholesale.
        self.assertIn("guard app.hasSyntheticBundleID", predicate)
        self.assertIn("|| info.bundleID == app.bundleIdentifier else { return true }", predicate)
        self.assertNotIn("guard !app.hasSyntheticBundleID else { return false }", predicate)
        self.assertIn("guard let actual = info.version, !actual.isEmpty else { return true }", predicate)
        self.assertIn("VersionCompare.compare(actual, version.version) == 0 else { return true }", predicate)
        self.assertIn("build != info.build", predicate)

    def test_install_path_still_throws_on_mismatch(self):
        fetch = body_of(CENTER, "func fetchIPA", "func fetchDownload")
        self.assertIn("annotationMismatch(app: app, version: version, info: info,", fetch)
        self.assertIn("sourceURL: sourceURL", fetch)
        self.assertIn("throw AppSourceIssue.mismatch", fetch)
        # The install path still deletes the rejected file.
        self.assertIn("removeItem(at: file)", fetch)

    def test_download_path_never_throws_mismatch(self):
        fetch = body_of(CENTER, "func fetchDownload", "nonisolated static func fetchInspected")
        self.assertIn("fetchInspected(version, transfer: transfer", fetch)
        self.assertIn("annotationMismatch(app: app, version: version, info: info,", fetch)
        self.assertIn("sourceURL: sourceURL", fetch)
        self.assertNotIn("AppSourceIssue.mismatch", fetch)
        self.assertNotIn("removeItem", fetch)


class DownloadActionTests(unittest.TestCase):
    def test_download_stages_through_existing_signing_import(self):
        download = body_of(CENTER, "func download(app: AppSourceApp, version: AppSourceVersion,",
                           "func shareableDownload")
        self.assertIn("SigningCenter.shared.importIPA(result.file)", download)
        self.assertIn("SigningCenter.shared.pendingPackageURL()", download)
        self.assertIn("downloadedPackage = DownloadedSourcePackage(", download)

    def test_download_reports_mismatch_without_failing(self):
        download = body_of(CENTER, "func download(app: AppSourceApp, version: AppSourceVersion,",
                           "func shareableDownload")
        self.assertIn("if result.mismatch", download)
        mismatch_note = download.index("if result.mismatch")
        # The mismatch branch records a normal (non-failed) message.
        branch = download[mismatch_note:mismatch_note + 900]
        self.assertNotIn("failed: true", branch)
        self.assertIn("将以 IPA 实际信息为准", branch)

    def test_shareable_download_requires_still_pending(self):
        shareable = body_of(CENTER, "func shareableDownload", "/// Full closed loop")
        self.assertIn("pending.bundleID == downloaded.actualBundleID", shareable)
        # The pending package sits at a fixed path, so the entry
        # also pins the import timestamp of the identity it staged.
        self.assertIn("pending.importedAt == downloaded.pendingImportedAt", shareable)
        self.assertIn("FileManager.default.fileExists(atPath: downloaded.fileURL.path)", shareable)

    def test_pending_package_url_comes_from_pending_store(self):
        worker = body_of(SIGNING_WORKER, "func pendingPackageURL()", "func boundCertificateExport()")
        self.assertIn("pendingStore.current()", worker)
        self.assertIn("pendingStore.packageURL", worker)
        centre = body_of(SIGNING_CENTER, "func pendingPackageURL()", "func importIPA(_ url: URL)")
        self.assertIn("await worker.pendingPackageURL()", centre)


class DetailPageTests(unittest.TestCase):
    def test_main_actions_are_split(self):
        self.assertIn('"appSource.download.\\(app.bundleIdentifier)"', VIEW)
        self.assertIn('"appSource.install.\\(app.bundleIdentifier)"', VIEW)
        self.assertIn("await center.download(", VIEW)
        self.assertIn("await center.install(", VIEW)

    def test_version_rows_offer_download_and_install(self):
        self.assertIn('"appSource.downloadVersion.\\(app.bundleIdentifier).\\(version.version)"', VIEW)
        self.assertIn('"appSource.installVersion.\\(app.bundleIdentifier).\\(version.version)"', VIEW)

    def test_downloaded_entry_has_share_and_signing_route(self):
        entry = body_of(VIEW, "center.shareableDownload(for: app)", "if let description = app.localizedDescription")
        self.assertIn("ShareLink(item: downloaded.fileURL)", entry)
        self.assertIn('"appSource.shareDownloaded.\\(app.bundleIdentifier)"', entry)
        self.assertIn('"appSource.openSigning.\\(app.bundleIdentifier)"', entry)
        self.assertIn("downloaded.mismatch", entry)
        self.assertIn(".navigationDestination(isPresented: $showSigning)", VIEW)
        self.assertIn("@Environment(\\.signingDestination)", VIEW)


if __name__ == "__main__":
    unittest.main()
