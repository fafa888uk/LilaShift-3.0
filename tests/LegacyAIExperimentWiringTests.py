# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for 「老机型 AI 实验开启」 (the legacy-device
AI identity experiment) and the iMessage fix batch (2026-12-26).

The Swift behaviour tests live in tests/LegacyAIExperimentTests.swift
and need Xcode; these checks run anywhere and pin the safety
invariants a merge must not silently drop:

- the default write set never writes the regulatory model number;
- the identity transaction is the only spoofing-direction exception
  to the two commit guards, and it is checked by both of them;
- the Full US model number is a separate switch, default off;
- the grouped restores follow the snapshot diff, not the region
  mode selected at restore time (the restore trap);
- the R2 page stages the AI group flag as a Boolean and carries
  the iMessage / FaceTime warnings and the four-field record.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function_body(source, signature):
    """Return the brace-balanced body following `signature`."""
    start = source.index(signature)
    brace = source.index("{", start)
    depth = 0
    for i in range(brace, len(source)):
        if source[i] == "{":
            depth += 1
        elif source[i] == "}":
            depth -= 1
            if depth == 0:
                return source[brace:i + 1]
    raise AssertionError("unbalanced braces after " + signature)


class LegacyAIExperimentWiringTests(unittest.TestCase):
    def test_experiment_file_and_target(self):
        src = read("GestaltX/LegacyAIExperiment.swift")
        for needle in ("iPhone16,1", "D83AP", "t8130", "iPhone 15 Pro"):
            self.assertIn(needle, src)
        # The 15 Pro's US regulatory model must not appear anywhere
        # in the experiment: the default write set never writes it.
        self.assertNotIn("A2848", src)
        body = function_body(src, "static func stageWriteSet")
        self.assertNotIn("modelNumber", body)
        self.assertNotIn("regionInfo", body)
        self.assertNotIn("setCacheOptions", body)
        self.assertNotIn("setAdvAISlot", body)
        self.assertIn("applyRegion(code: \"LL\")", body)
        self.assertIn("ChinaUnlock.aiCapabilities", body)

    def test_transaction_is_checked_by_both_guards(self):
        document = read("GestaltX/GestaltDocument.swift")
        self.assertIn("struct IdentityWriteTransaction", document)
        self.assertIn("identityTransaction: IdentityWriteTransaction? = nil", document)
        self.assertIn("preservesDeviceIdentity(of: expected, transaction: identityTransaction)",
                      document)
        self.assertIn("declaresOnlyHardwareIdentity", document)
        security = read("GestaltX/SecurityEngine.swift")
        self.assertIn("identityTransaction: IdentityWriteTransaction? = nil", security)
        self.assertIn("allowed.formUnion(identityTransaction.declaredKeys)", security)

    def test_manager_entry_points_and_transaction_use(self):
        manager = read("GestaltX/GestaltManager.swift")
        for needle in ("func applyLegacyAIExperiment()",
                       "func restoreLegacyAIExperimentIdentity()",
                       "func rollbackLegacyAIExperiment()",
                       "identityTransaction: LegacyAIExperimentTarget.transaction",
                       "GXCopyPhysicalHardwareIdentity()"):
            self.assertIn(needle, manager)
        # Eligibility is judged on the physical identity, and the
        # restores consume the flow's own backup through the
        # hardware-restore engine.
        self.assertIn("record.matchesPreFlowBackup(backupDocument)", manager)
        self.assertIn("files.restoreHardwareIdentity(from: verified.backup", manager)

    def test_full_us_model_is_separate_switch_default_off(self):
        capabilities = read("GestaltX/Capabilities.swift")
        self.assertIn("enum ChinaUnlockUSModelSetting", capabilities)
        self.assertIn('"GestaltX.chinaUnlockIncludesUSModel"', capabilities)
        self.assertIn("UserDefaults.standard.bool(forKey: userDefaultsKey)", capabilities,
                      "bool(forKey:) is false when unset — the switch defaults off")
        manager = read("GestaltX/GestaltManager.swift")
        # Both staging paths gate the model on the switch — and,
        # since the region became a choice (6.4.10), on the staged
        # region being US: the US model only ever pairs with LL.
        self.assertIn("chinaUnlockRegionMode == .fullUS, selection.regionCodeID "
                      "== ChinaUnlock.regionCodeID,\n               chinaUnlockIncludesUSModel", manager)
        self.assertIn("chinaUnlockRegionMode == .fullUS, ChinaUnlockRegionChoice.stored "
                      "== ChinaUnlock.regionCodeID,\n           chinaUnlockIncludesUSModel", manager)
        self.assertEqual(manager.count("chinaUnlockIncludesUSModel, "
                                       "let usModel = chinaUnlockUSModelPreset"), 2,
                         "Both staging paths (unlock + eSIM/region) gate the model on the switch")
        content = read("GestaltX/ContentView.swift")
        self.assertIn('"china-unlock-us-model"', content)

    def test_grouped_restores_use_snapshot_diff_not_current_mode(self):
        manager = read("GestaltX/GestaltManager.swift")
        self.assertGreaterEqual(manager.count("restoreSuffixAndModelBySnapshotDiff"), 3,
                                "Helper definition plus both restore call sites")
        for signature in ("func restoreChinaUnlock() -> Bool",
                          "func restoreChinaESIMRegion() -> Bool"):
            body = function_body(manager, signature)
            self.assertNotIn("if chinaUnlockRegionMode == .fullUS", body,
                             signature + " must not gate the suffix/model restore on the current mode")
            self.assertIn("restoreSuffixAndModelBySnapshotDiff", body)

    def test_r2_group_flag_boolean_and_warnings(self):
        r2 = read("GestaltX/R2SiriAISpoof.swift")
        # The flag field is declared once and shared by all
        # three spoof modes; the invariant is unchanged — the
        # group flag stages as a Boolean, never an integer.
        self.assertIn("groupFlagKey, kind: PlistValueKind.boolean", r2)
        self.assertNotIn("groupFlagKey, kind: PlistValueKind.integer", r2)
        self.assertNotIn("groupFlagKey, kind: .integer", r2)
        # The warning copy names the identity-bound services the
        # diagnosis found at risk, not only Face ID and dictation.
        self.assertIn("iMessage 与 FaceTime 可能无法激活", r2)
        self.assertIn("没有手机号注册路径", r2)
        # The identity backup records all four identity fields.
        self.assertIn("recordedIdentityKeys", r2)
        self.assertIn("modelNumberKey = GestaltKeys.modelNumber", r2)
        body = function_body(r2, "static func save(from extra")
        self.assertIn("recordedIdentityKeys", body)

    def test_experiment_card_wiring(self):
        content = read("GestaltX/ContentView.swift")
        self.assertIn("struct LegacyAIExperimentCard", content)
        self.assertIn("老机型 AI 实验开启", content)
        self.assertIn("iMessage 与 FaceTime 可能无法激活", content)
        self.assertIn("伪装状态下不要升级系统", content)
        self.assertIn("仅恢复身份（保留 AI）", content)
        self.assertIn("全部回滚", content)
        dashboard = read("GestaltX/SharedDashboardDestination.swift")
        self.assertIn("LegacyAIExperimentCard()", dashboard)

    def test_swift_tests_exist(self):
        tests = read("tests/LegacyAIExperimentTests.swift")
        for needle in ("testDefaultWriteSetContents",
                       "testTransactionCommitLandsDeclaredFieldsOnly",
                       "testSameWriteSetWithoutTransactionIsRejected",
                       "testTransactionRejectsUndeclaredModelChange",
                       "testCaptureAndRollbackPlan",
                       "testFullUSModelNumberIsOptIn",
                       "testGroupedRestoresUseSnapshotDiffNotCurrentMode"):
            self.assertIn(needle, tests)


if __name__ == "__main__":
    unittest.main()
