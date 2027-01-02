# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for signing-chain stage observability.

Device evidence (2027-01-02, 6.4.13): the bound-profile
rename re-sign of WeChat failed on device with the same
mismatch wording as 6.4.12, while the receipt-readback fix
verified in the shipped package provably cannot fire for
that material shape. The audit verdict: the defect is
unobservable diagnosis — the chain's guards share near-
identical copy and the last-result record kept no stage,
guard or component, so two fixes were aimed by inference
and missed.

Fix pinned here (observation only, no judgment change):
every guard throw in the execution chain (BundleSigner
.signWithOutcome plus SigningWorker.signAndInstall and its
export variant signedFile) leaves carrying a SigningStage
(eight stages), the component bundle ID in context (nil
when the guard judges the whole package or material set)
and the original error untouched. The centre persists the
three fields with the last result and the signing page
shows one extra line under it. Existing failure wording is
produced from the unwrapped error, byte for byte.

Pins:
- the stage type, its eight cases and Chinese names, and
  the stage-error wrapper exist in the engine;
- no guard throw inside signWithOutcome is bare (the one
  raw throw left sits inside the index-readback tagger
  closure, which attaches the stage on the way out);
- the worker tags the device gate (pairing + checkImport),
  the rename plan, material selection and its own post-sign
  / post-install verification guards; the only bare throws
  left in signAndInstall are the entry/routing guards and
  the install-channel suspension conversions, each with
  its own dedicated copy;
- the centre unwraps the tag before rendering copy and
  before choosing an export next step, persists exactly
  three new fields with the last result, clears them on
  any other record, and the signing page renders the stage
  line next to the last result.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "SigningEngine" / "Sources" / "SigningEngine" / "SigningEngine.swift"
WORKER = ROOT / "GestaltX" / "Signing" / "SigningWorker.swift"
CENTER = ROOT / "GestaltX" / "Signing" / "SigningCenter.swift"
VIEW = ROOT / "GestaltX" / "Signing" / "SigningView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def sign_with_outcome_body():
    src = read(ENGINE)
    return src[src.index("public static func signWithOutcome"):]


def sign_and_install_body():
    src = read(WORKER)
    return src[src.index("func signAndInstall"):]


def signed_file_body():
    src = read(WORKER)
    return src[src.index("func signedFile"):src.index("private func workDirectory")]


class SigningStageObservabilityWiringTests(unittest.TestCase):
    def test_stage_type_and_wrapper_exist(self):
        engine = read(ENGINE)
        self.assertIn("public enum SigningStage: String, Sendable, Equatable", engine)
        for case in ("materialSelection", "entitlementGeneration", "bridgeSigning",
                     "indexReadback", "receiptReadback", "deviceGate",
                     "workerVerification", "renamePlan"):
            self.assertIn("case " + case, engine)
        for name in ("材料选材", "权利生成", "桥接签名", "索引回读",
                     "回执回读", "执行前设备门", "Worker 后验", "改名计划"):
            self.assertIn('return "' + name + '"', engine)
        self.assertIn("public struct SigningStageError: Error", engine)
        self.assertIn("public let stage: SigningStage", engine)
        self.assertIn("public let componentID: String?", engine)
        self.assertIn("public let underlying: Error", engine)
        self.assertIn("public func signingStageTagged", engine)

    def test_engine_chain_throws_all_carry_a_stage(self):
        body = sign_with_outcome_body()
        # Every guard throw is wrapped or passes through the
        # tagger; the single raw throw left is the index
        # readback loop's, inside its tagger closure.
        self.assertEqual(body.count("throw SigningProfileError"), 0)
        self.assertEqual(body.count("throw SigningRenameError"), 0)
        self.assertEqual(body.count("throw SigningEnhancementError"), 0)
        self.assertEqual(body.count("throw SigningFailure"), 1)
        self.assertGreater(body.index("throw SigningFailure"),
                           body.index("signingStageTagged(.indexReadback, item.id)"))
        for token in ("stage: .bridgeSigning", "SigningFailure.signingFailed",
                      "signingStageTagged(.entitlementGeneration",
                      "signingStageTagged(.indexReadback",
                      "signingStageTagged(.receiptReadback",
                      "stage: .indexReadback",
                      "stage: .receiptReadback",
                      "stage: .renamePlan",
                      "stage: .materialSelection"):
            self.assertIn(token, body)

    def test_worker_device_gate_and_rename_plan_tagged(self):
        body = sign_and_install_body()
        self.assertIn("try stageTagged(.deviceGate, nil) { try Self.requireInstallPairing(store) }",
                      body)
        gate = body.index("try stageTagged(.deviceGate, id)")
        check = body.index("try checkImport(profiles,", gate)
        sign = body.index("BundleSigner.signWithOutcome", gate)
        self.assertLess(gate, check)
        self.assertLess(check, sign)
        self.assertIn("try stageTagged(.renamePlan, id)", body)
        self.assertIn("stage: .renamePlan, componentID: renameTarget", body)

    def test_worker_verification_guards_tagged(self):
        body = sign_and_install_body()
        # Post-sign rename/receipt guard, prior-receipt guard
        # and the post-install device readback guard.
        self.assertGreaterEqual(body.count("stage: .workerVerification"), 3)
        self.assertGreaterEqual(
            body.count("underlying: SigningLocalError.installUnverified"), 2)
        self.assertIn("underlying: SigningLocalError.wrongTeam", body)

    def test_worker_bare_throws_are_only_the_named_exclusions(self):
        body = sign_and_install_body()
        bare = [line.strip() for line in body.splitlines()
                if "throw SigningLocalError" in line
                or "throw SigningFailure" in line
                or "throw OTAUpdateHandoffError" in line]
        self.assertEqual(sorted(bare), sorted([
            "guard pending() == nil else { throw SigningLocalError.renewalPending }",
            "!pluginWeakDowngrade else { throw SigningLocalError.useRenewal }",
            "throw SigningLocalError.invalidArchive",
            "throw SigningLocalError.renewalSuspended(.notInstalled)",
            "throw SigningLocalError.renewalSuspended(.installedVersionMismatch)",
        ]))

    def test_signed_file_chain_tagged(self):
        body = signed_file_body()
        self.assertIn("try stageTagged(.deviceGate, snapshot.bundleID)", body)
        self.assertIn("stage: .workerVerification, componentID: selected.bundleID", body)
        bare = [line for line in body.splitlines()
                if "throw SigningLocalError" in line]
        self.assertEqual(len(bare), 1)
        self.assertIn("renewalPending", bare[0])

    def test_centre_unwraps_before_rendering(self):
        center = read(CENTER)
        description = center[center.index("func signingDescription"):]
        self.assertIn("case let staged as SigningStageError:", description)
        self.assertIn("return signingDescription(staged.underlying)", description)
        self.assertIn("return exportNextStep(for: staged.underlying)", center)
        self.assertIn("func signingDiagnosticCode(for error: Error) -> String", center)
        self.assertIn('"SigningFailure.\\(failure.rawValue)"', center)

    def test_centre_persists_three_fields_with_last_result(self):
        center = read(CENTER)
        for key in ('"aurora.signing.lastStage"', '"aurora.signing.lastComponent"',
                    '"aurora.signing.lastDiagnostic"'):
            self.assertIn(key, center)
        self.assertIn("struct SigningStageRecord: Equatable", center)
        self.assertIn("var lastStageRecord: SigningStageRecord?", center)
        self.assertIn("stageError: SigningStageError? = nil", center)
        self.assertIn("defaults.set(stageRecord.stage.rawValue, forKey: Self.lastStageKey)",
                      center)
        self.assertIn("defaults.set(stageRecord.diagnosticCode, forKey: Self.lastDiagnosticKey)",
                      center)
        self.assertIn("defaults.removeObject(forKey: Self.lastStageKey)", center)
        self.assertIn("var lastResultStageDisplayText: String?", center)
        self.assertIn('?? signCopy("无组件上下文", "no component context")', center)
        # The perform catch feeds the tag into the record.
        perform = center[center.index("private func perform(task: SigningInstallTask"):]
        self.assertIn("let stageError = error as? SigningStageError", perform)
        self.assertIn("record(text, failed: true, stageError: stageError)", perform)
        self.assertIn("notifyResult(text, failed: true, stageError: stageError)", perform)

    def test_signing_page_shows_stage_line(self):
        view = read(VIEW)
        self.assertIn("center.lastResultStageDisplayText", view)
        self.assertIn('"signing-install-stage"', view)
        self.assertIn('"signing-message-stage"', view)
        # The stage line is appended under the last result;
        # the last-result text itself is untouched.
        status = view.index('"signing-install-status"')
        stage_line = view.index('"signing-install-stage"')
        self.assertLess(status, stage_line)


if __name__ == "__main__":
    unittest.main()
