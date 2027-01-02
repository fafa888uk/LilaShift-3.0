#!/usr/bin/env python3
"""6.4.13 full-audit round, source + install chain (round 3).

Pins:
1. The install-time second identity gate covers version and
   build as well as the bundle ID: without a verified
   correction, the staged pending must pass the same
   annotationMismatch check (fed with the pending's own
   version/build) that the download passed.
2. The keep-download capture compares the staged pending's
   version and build against the inspected file info, not
   only its bundle ID.
3. The bound-certificate export re-verifies every profile
   (parseable, unexpired, containing the identity's
   certificate) and fails closed; no fallback-named profile
   is exported.
4. PendingRename carries the verified annotation correction
   through confirmRename into finishInstall.
5. shareableDownload only returns the entry while the staged
   pending still is this app's download (source ID, actual
   ID, import timestamp and on-disk file all checked).
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CENTER = (ROOT / "GestaltX/AppStore/AppSourceCenter.swift").read_text(encoding="utf-8")
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class SecondGateTests(unittest.TestCase):
    def test_staged_version_and_build_are_checked(self):
        body = body_of(CENTER, "let stagedMatches = pending.map",
                       "let candidates = SigningCenter.shared.overview.pendingRenameCandidates")
        self.assertIn("correction != nil || !AppSourceReader.annotationMismatch(", body)
        self.assertIn("bundleID: staged.bundleID, version: staged.version,", body)
        self.assertIn("build: staged.build, isFairPlayEncrypted: false", body)
        self.assertIn("stagedMatches else {", CENTER)

    def test_keep_download_capture_compares_version_and_build(self):
        body = body_of(CENTER, "let imported = await SigningCenter.shared.importIPA(result.file)",
                       "downloadedPackage = DownloadedSourcePackage(")
        self.assertIn("pending.bundleID == result.info.bundleID", body)
        self.assertIn('pending.version == (result.info.version ?? "")', body)
        self.assertIn('pending.build == (result.info.build ?? "")', body)


class BoundExportTests(unittest.TestCase):
    def test_profiles_reverified_fail_closed(self):
        body = body_of(WORKER, "func boundCertificateExport()", "\n    func ")
        self.assertIn("let identity = try material.identity()", body)
        self.assertIn("throw SigningFailure.untrustedProfile", body)
        self.assertIn("profile.expiration > Date()", body)
        self.assertIn("profile.certificates.contains(identity.certificate)", body)
        self.assertNotIn("profile-\\(index + 1).mobileprovision", body)


class PendingRenameTests(unittest.TestCase):
    def test_correction_carried_through_confirm(self):
        self.assertIn(
            "var annotationCorrection: AppSourceReader.VerifiedAnnotationCorrection? = nil",
            CENTER)
        self.assertIn("annotationCorrection: correction)", CENTER)
        body = body_of(CENTER, "func confirmRename", "private func finishInstall")
        self.assertIn("annotationCorrection: rename.annotationCorrection", body)


class ShareableDownloadTests(unittest.TestCase):
    def test_shareable_download_guards(self):
        body = body_of(CENTER, "func shareableDownload",
                       "/// Full closed loop for one source app version")
        self.assertIn("downloaded.sourceBundleID == app.bundleIdentifier", body)
        self.assertIn("pending.bundleID == downloaded.actualBundleID", body)
        self.assertIn("pending.importedAt == downloaded.pendingImportedAt", body)
        self.assertIn("FileManager.default.fileExists(atPath: downloaded.fileURL.path)", body)


if __name__ == "__main__":
    unittest.main()
