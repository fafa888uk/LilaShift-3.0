#!/usr/bin/env python3
"""Bound-certificate export for use in another signing tool.

User request (2027-01-02): after downloading an IPA from a
source, the user wants to sign it in an external tool — which
also needs the certificate bound in LilaShift. The Signing page
therefore offers an explicit export of the bound (imported)
certificate: the saved .p12 plus all saved profiles in one ZIP,
shared through the system share sheet / Files.

Pins:
1. the export is built from the saved material as-is — the .p12
   bytes are the stored archive (original password kept), and
   the identity is opened with the saved password before
   anything is written, so the exported pair is known to belong
   together;
2. only explicitly imported material counts as the bound
   certificate (account-obtained material is not exported);
3. the ZIP layout matches the certificate handout layout the
   import path accepts: one certificate.p12 entry plus one
   .mobileprovision per profile (named by profile UUID);
4. the centre only builds the package; the view confirms first
   (risk note + password source), then presents the export
   sheet showing the saved .p12 password and the share action —
   nothing is exported silently;
5. the entry point is gated on the imported identity being the
   active signing method.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")
CENTRE = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")
ITEM = (ROOT / "GestaltX/Signing/BoundCertificateExport.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class ExportBuildTests(unittest.TestCase):
    def test_export_uses_saved_material_as_is(self):
        build = body_of(WORKER, "func boundCertificateExport()", "\n    func ")
        self.assertIn("try SigningStorage.load()", build)
        self.assertIn("(BoundCertificateExport.archiveEntryName, material.archive)", build)
        self.assertIn("password: material.password", build)

    def test_identity_is_verified_before_writing(self):
        build = body_of(WORKER, "func boundCertificateExport()", "\n    func ")
        self.assertLess(build.index("try material.identity()"),
                        build.index("Archive(url: target, accessMode: .create)"))

    def test_only_imported_material_exports(self):
        build = body_of(WORKER, "func boundCertificateExport()", "\n    func ")
        self.assertIn("material.importedIdentity == true", build)
        self.assertIn("guard !material.profiles.isEmpty", build)

    def test_zip_layout_is_p12_plus_profiles(self):
        build = body_of(WORKER, "func boundCertificateExport()", "\n    func ")
        self.assertIn('profile.uuid + ".mobileprovision"', build)
        self.assertIn('"certificate.p12"', ITEM)
        self.assertIn('static let fileName = "LilaShift-Certificate.zip"', ITEM)

    def test_export_item_cleans_up_its_temp_directory(self):
        self.assertIn("deinit", ITEM)
        self.assertIn('hasPrefix("Certificate-")', ITEM)


class ExportFlowTests(unittest.TestCase):
    def test_centre_builds_only_and_requires_imported_identity(self):
        export = body_of(CENTRE, "func exportBoundCertificate()", "\n    @discardableResult\n    func importIPA")
        self.assertIn("overview.usesImportedIdentity", export)
        self.assertIn("try await worker.boundCertificateExport()", export)
        # The centre never shares or writes the package itself.
        self.assertNotIn("ShareLink", export)
        self.assertNotIn("UIActivityViewController", export)

    def test_view_entry_is_gated_and_confirmed(self):
        self.assertIn('"signing-export-certificate"', VIEW)
        gate = VIEW.index('"signing-export-certificate"')
        self.assertIn("if center.overview.usesImportedIdentity",
                      VIEW[max(0, gate - 1200):gate])
        self.assertIn("confirmingCertExport = true", VIEW)
        dialog = body_of(VIEW, '.confirmationDialog(signCopy("导出绑定证书？", "Export the bound certificate?")',
                         ".sheet(item: $certExport)")
        self.assertIn("await center.exportBoundCertificate()", dialog)
        # The confirmation states the risk and the password source.
        self.assertIn("可以用这张证书签名应用", dialog)
        self.assertIn("随证书保存在本 App 内的密码", dialog)

    def test_export_sheet_shows_password_and_share(self):
        sheet = body_of(VIEW, ".sheet(item: $certExport)", ".sheet(isPresented: $picking)")
        self.assertIn("value: item.password", sheet)
        self.assertIn("ShareLink(item: item.url)", sheet)
        self.assertIn('"signing-export-certificate-share"', sheet)


if __name__ == "__main__":
    unittest.main()
