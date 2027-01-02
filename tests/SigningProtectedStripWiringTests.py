#!/usr/bin/env python3
"""FairPlay-protected extensions: a strip exit at import, not a wall.

Field report (2027-01-02): importing an IPA whose main app is
unprotected but whose extension is FairPlay-encrypted stopped the
whole import with "a bundled app or extension is protected".
Measured on the field sample (and confirmed against the vendored
signer's behaviour, which never checks cryptid at all): the main
executable and every library are clean, only the extension is
encrypted, and an encrypted extension cannot be signed but can be
stripped with the user's confirmation.

The wiring pinned here:
1. the archive check returns a named list of protected components
   (kind + path relative to the app root) instead of throwing a
   class-level error; structural problems still throw;
2. a protected main executable or library stays a hard, named
   refusal; protected extensions become one named proposal
   (`protectedComponents`) unless the exact confirmed set is
   passed to extract, which then removes those directories and
   reports what it stripped;
3. the signing centre pauses the import as a proposal (not a
   failure) and re-runs it with exactly that set on confirmation;
   the OTA handoff path never strips;
4. the stripped set is recorded on the pending import and every
   later re-extraction of the stored package strips it again;
5. the signing page shows the proposal (each component named,
   with confirm and cancel) and states what was stripped after
   an import that used it.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
ARCHIVE = (ROOT / "GestaltX/Signing/SigningArchive.swift").read_text(encoding="utf-8")
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class ArchiveVerdictTests(unittest.TestCase):
    def test_check_returns_a_named_list(self):
        signature = body_of(ARCHIVE, "static func verifyExecutables",
                            "static func readInfoPlist")
        self.assertIn("-> [ProtectedComponent]", signature)
        self.assertIn("var protected: [ProtectedComponent] = []", signature)
        self.assertIn("return protected", signature)
        # The old class-level extension error is gone: no code
        # path reports protection without naming the component.
        self.assertNotIn("protectedExtension", ARCHIVE)
        self.assertNotIn("protectedExtension", WORKER)
        self.assertNotIn("protectedExtension", CENTER)

    def test_resolution_order_and_proposal(self):
        body = body_of(ARCHIVE, "static func resolveProtectedComponents",
                       "static func verifyNoProtectedComponents")
        # Main first, library second, extensions last: the two
        # fatal classes are refused even when a strip set exists.
        self.assertLess(body.index(".main"), body.index(".library"))
        self.assertLess(body.index(".library"), body.index("extensionComponent"))
        self.assertIn("throw SigningPackageIssue.protectedCode(main.displayName)", body)
        self.assertIn("throw SigningPackageIssue.protectedLibrary(library.displayName)", body)
        # Extensions require the whole set confirmed, then are
        # removed and reported by name.
        self.assertIn("confirmed.isSubset(of: strippingProtectedExtensions)", body)
        self.assertIn("throw SigningPackageIssue.protectedComponents(confirmed.sorted())", body)
        self.assertIn("try fm.removeItem(at: directory)", body)
        self.assertIn("return stripped.sorted()", body)

    def test_extract_signature_and_gate(self):
        extract = body_of(ARCHIVE, "static func extract",
                          "static func resolveProtectedComponents")
        self.assertIn("strippingProtectedExtensions: Set<String> = []", extract)
        self.assertIn("(app: URL, strippedProtectedExtensions: [String])", extract)
        gate = body_of(ARCHIVE, "static func verifyNoProtectedComponents",
                       "static func verifyExecutables")
        self.assertIn("strippingProtectedExtensions: []", gate)


class WorkerWiringTests(unittest.TestCase):
    def test_pending_record_keeps_the_stripped_set(self):
        self.assertIn("var protectedStrippedPaths: [String]? = nil", WORKER)
        self.assertIn("protectedStrippedPaths: strippedProtected.isEmpty ? nil : strippedProtected", WORKER)

    def test_handoff_never_strips(self):
        self.assertIn("let stripSet = handoff == nil ? strippingProtectedExtensions : []", WORKER)

    def test_reextractions_reuse_the_recorded_set(self):
        self.assertIn("strippingProtectedExtensions: Set(selected.protectedStrippedPaths ?? [])", WORKER)
        self.assertIn("Set(pending.protectedStrippedPaths ?? [])", WORKER)
        # The renewal/install re-checks stay on the plain gate.
        self.assertEqual(WORKER.count("SigningArchive.verifyNoProtectedComponents(in: app)"), 3)


class CentreProposalTests(unittest.TestCase):
    def test_proposal_state_and_actions(self):
        self.assertIn("struct ProtectedStripProposal: Equatable, Sendable", CENTER)
        self.assertIn("@Published private(set) var protectedStripProposal: ProtectedStripProposal?", CENTER)
        confirm = body_of(CENTER, "func confirmProtectedStrip()",
                          "func dismissProtectedStripProposal()")
        self.assertIn("strippingProtectedExtensions: Set(proposal.components)", confirm)
        self.assertIn("protectedStripSource: proposal.sourceURL", confirm)

    def test_import_pauses_instead_of_failing(self):
        run = body_of(CENTER, "private func runImport", "func renewSignedApp")
        self.assertIn("case .protectedComponents(let components) = issue", run)
        self.assertIn("record(issue.message, failed: false)", run)
        # Only plain imports can pause: the OTA update import
        # does not pass a strip source.
        ota = body_of(CENTER, "func importOTAUpdate", "private func runImport")
        self.assertNotIn("protectedStripSource", ota)


class ViewTests(unittest.TestCase):
    def test_proposal_card_names_every_component(self):
        self.assertIn("center.protectedStripProposal", VIEW)
        self.assertIn("ForEach(proposal.components, id: \\.self)", VIEW)
        self.assertIn('"signing-protected-strip-confirm"', VIEW)
        self.assertIn('"signing-protected-strip-cancel"', VIEW)
        self.assertIn("await center.confirmProtectedStrip()", VIEW)
        self.assertIn("center.dismissProtectedStripProposal()", VIEW)

    def test_stripped_set_is_stated_after_import(self):
        self.assertIn("pending.protectedStrippedPaths", VIEW)
        self.assertIn('"signing-protected-stripped-note"', VIEW)


if __name__ == "__main__":
    unittest.main()
