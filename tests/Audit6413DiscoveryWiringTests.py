#!/usr/bin/env python3
"""6.4.13 full-audit round, discovery-layer + kernel live-proof pins.

Covers the fixes that landed outside rounds 1-9:
- App Store one-click install preflights signing material before
  the expensive download (discovery A3).
- Live library failures are per-operation, not one template (A6).
- Sideload import failures use the shared per-cause table (A7).
- Backup export distinguishes a damaged backup from a legacy one
  instead of the generic read failure (A8).
- Export next-steps are chosen by error kind (A9).
- The eSIM wizard requires an actually-successful backup, not a
  ticked checkbox (group B N4).
- Status-bar preset save/delete and settings import/export all
  surface failures (group B N5/N6).
- Wallet card export/pick/empty states surface failures (N7-N9).
- Icon editor pick/render failures surface (N8).
- Badge page has both empty states (N10); batch icon import
  separates an empty folder from a failed scan (N11/N12);
  backups page has a load-failed state with retry (N13); the
  wallet module's backups sub-scan failure is visible (N14);
  the MG comparer names identical inputs (N15).
- The OTA anonymous-statistics promise is removed (group C N1);
  the tool directory filter shares the badge's isUsable (N3);
  control-center layout and the plist workspace have empty
  states (N5/N6); W6 dead settings are delisted and the
  shortcut gates have a single store (N4); the Shortcuts page
  file gates are disabled and labelled reserved (M5 P7).
- Dialer errors and the badge-store sqlite failure lead with a
  translated reason (group D F5-1/F5-3); shortcut titles gained
  zh-Hans entries (F5-2); the home organizer's original restore
  verifies by read-back (F9-1).
- Kernel live proof: vetted rows are exact-match hints only,
  the two kstackptr failure shapes report separately with
  counts, the slide hint needs structural corroboration, the
  profile gate carries no upstream name, and known resolver
  stages have a localized display mapping.
"""
import json
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8")


APP_SOURCE = read("GestaltX/AppStore/AppSourceCenter.swift")
LIVE_LIBRARY = read("GestaltX/OTA/LiveLibraryView.swift")
SIDELOAD_VM = read("GestaltX/SideloadUpdateViewModel.swift")
MANAGER = read("GestaltX/GestaltManager.swift")
CENTER = read("GestaltX/Signing/SigningCenter.swift")
ESIM = read("GestaltX/ESIMWizard.swift")
STATUS_TOOL = read("GestaltX/Facet/App/StatusBarTool.swift")
WALLET = read("GestaltX/Facet/App/WalletCardTool.swift")
ICON_TOOL = read("GestaltX/Facet/App/IconThemeTool.swift")
BADGE_TOOL = read("GestaltX/Facet/App/BadgeTool.swift")
BATCH = read("GestaltX/Facet/App/IconBatchImport.swift")
BACKUPS_VIEW = read("GestaltX/Facet/App/FacetBackupsView.swift")
FACET_MODULE = read("GestaltX/Facet/App/FacetModule.swift")
SELECTED = read("GestaltX/SelectedFileViews.swift")
OTA_VIEW = read("GestaltX/OTA/OTAUpdateView.swift")
DIRECTORY = read("GestaltX/AuroraToolDirectory.swift")
SUPPORT = read("GestaltX/FeatureSupport.swift")
CC_LAYOUT = read("GestaltX/ControlCenterLayoutView.swift")
WORKSPACE = read("GestaltX/LocalPlistWorkspaceView.swift")
W6_VIEWS = read("GestaltX/W6FileOrganizationViews.swift")
SHORTCUTS_VIEW = read("GestaltX/Shortcuts/ShortcutsActionsView.swift")
DIALER = read("GestaltX/DialerSkin.swift")
BADGE_STORE = read("GestaltX/Facet/Core/BadgeStore.swift")
ORGANIZER = read("GestaltX/R2HomeOrganizer.swift")
DEMO = read("KernelChannel/Vendor/RemoteCall/demo_target.m")
GATE = read("KernelChannel/KernelProfileGate.swift")
PROOF_TEXT = read("KernelChannel/KernelLiveProof.swift")
CATALOG = json.loads(read("GestaltX/Localizable.xcstrings"))


class DiscoveryFixTests(unittest.TestCase):
    def test_install_preflights_signing_material(self):
        install = APP_SOURCE[APP_SOURCE.index("func install(app:"):]
        self.assertIn("signingMaterialBlockers.first", install)
        self.assertLess(install.index("signingMaterialBlockers.first"),
                        install.index("downloadPackage(app:"))

    def test_live_library_failures_are_per_operation(self):
        self.assertIn("导出主题方案失败", LIVE_LIBRARY)
        self.assertIn("删除失败：素材可能正在被使用", LIVE_LIBRARY)
        self.assertNotIn("操作失败，请检查文件格式", LIVE_LIBRARY)

    def test_sideload_uses_shared_issue_table(self):
        self.assertIn("SideloadIssue.message(for: error)", SIDELOAD_VM)

    def test_backup_export_splits_damage_from_legacy(self):
        self.assertIn("SandboxFailure.invalidBackup", MANAGER)
        self.assertIn("SandboxFailure.legacyConfirmationRequired", MANAGER)

    def test_export_next_step_by_error_kind(self):
        self.assertIn("static func exportNextStep(for error: Error)", CENTER)
        self.assertIn(".profileTeamMismatch, .profileDeviceMismatch, .profileDeviceUnknown",
                      CENTER)

    def test_esim_backup_must_succeed(self):
        self.assertIn("backupSucceeded = await model.backup()", ESIM)
        self.assertIn("model.snapshot != nil && backupSucceeded", ESIM)

    def test_status_bar_transfer_failures_surface(self):
        self.assertIn("预设保存失败：", STATUS_TOOL)
        self.assertIn("预设删除失败：", STATUS_TOOL)
        self.assertIn("导出失败：", STATUS_TOOL)

    def test_wallet_states_surface(self):
        self.assertIn("这张卡已不存在", WALLET)
        self.assertIn("导出失败：当前卡面图读取不到", WALLET)
        self.assertIn("选图失败：这张图片读取不到", WALLET)

    def test_icon_editor_failures_surface(self):
        self.assertIn("pickError", ICON_TOOL)
        self.assertIn("裁剪渲染失败", ICON_TOOL)

    def test_badge_empty_states(self):
        self.assertIn("还没有读到带角标的应用", BADGE_TOOL)
        self.assertIn("没有匹配这个搜索词的应用", BADGE_TOOL)

    def test_batch_import_scan_failure_is_not_not_installed(self):
        self.assertIn("读取主屏幕应用列表失败", BATCH)
        self.assertIn("没有可用的图标文件", BATCH)

    def test_backups_load_failed_state(self):
        self.assertIn("snapshotLoadFailed", BACKUPS_VIEW)
        self.assertIn("备份清单读取失败或超时", BACKUPS_VIEW)

    def test_wallet_backups_subscan_failure_visible(self):
        self.assertIn("备份列表读取失败或超时", FACET_MODULE)

    def test_compare_names_identical_inputs(self):
        self.assertIn("source.hash == target.hash", SELECTED)

    def test_statistics_promise_removed(self):
        self.assertNotIn("Anonymous Statistics", OTA_VIEW)
        self.assertIn("collects no update statistics", OTA_VIEW)

    def test_directory_filter_shares_is_usable(self):
        self.assertIn("var isUsable: Bool", SUPPORT)
        self.assertIn(".kernelChannel(let active): return active", SUPPORT)
        self.assertIn("support.state(for: $0.id).isUsable", DIRECTORY)

    def test_empty_states_added(self):
        self.assertIn("没有读到控制中心布局", CC_LAYOUT)
        self.assertIn("还没有导入任何副本", WORKSPACE)

    def test_w6_dead_settings_delisted_single_gate_store(self):
        self.assertNotIn("Show item counts", W6_VIEWS)
        self.assertNotIn("isOn: $settings.shortcutsReadEnabled", W6_VIEWS)
        self.assertIn("FileShortcutGate.readKey", W6_VIEWS)

    def test_shortcut_file_gates_disabled_reserved(self):
        self.assertIn(".disabled(true)", SHORTCUTS_VIEW)
        self.assertIn("尚未提供：文件类动作上线后开关才会生效。", SHORTCUTS_VIEW)

    def test_dialer_and_badge_errors_lead_with_reason(self):
        self.assertIn('LilaCopy.localized("打不开电话拨号盘目录。"', DIALER)
        self.assertIn("角标数据库读写失败。技术详情：", BADGE_STORE)

    def test_home_restore_reads_back(self):
        body = ORGANIZER[ORGANIZER.index("static func restoreOriginal()"):]
        body = body[:body.index("\n    }")]
        self.assertIn("readOptional(iconStatePath) == data", body)

    def test_shortcut_titles_have_zh_hans(self):
        for key in ("Open Network Hub", "Network Hub", "Set US Region",
                    "Bundle Identifier",
                    "Clear every app badge through the badge store, verified by read-back."):
            entry = CATALOG["strings"][key]
            self.assertIn("zh-Hans", entry["localizations"], key)


class KernelLiveProofTests(unittest.TestCase):
    def test_vetted_row_is_exact_and_minimal(self):
        self.assertIn('{ "iPhone18,4", "24A446", 0x150, 0x644 }', DEMO)
        self.assertIn("strcmp(uts.machine, RCVettedRows[i].machine) == 0", DEMO)
        self.assertIn('sysctlbyname("kern.osversion"', DEMO)

    def test_vetted_recheck_conditions(self):
        self.assertIn("counts[v] >= 1 || textCounts[v] >= 1", DEMO)
        self.assertIn("counts[s] > counts[v] || textCounts[s] > textCounts[v]", DEMO)

    def test_failure_shapes_split_with_counts(self):
        self.assertIn("found no blocked saved state", DEMO)
        self.assertIn("(0 candidates across %zu threads scanned)", DEMO)
        self.assertIn("(%u slots tied at %u confirmation(s)", DEMO)
        self.assertNotIn("live thread kstackptr frame proof was not unique\");\n    }", DEMO)

    def test_slide_hint_needs_structural_corroboration(self):
        self.assertIn("RCRead(layout->self_task + row->slideField", DEMO)
        self.assertIn("fieldCount != 0", DEMO)
        self.assertIn("(uint64_t)fieldSlide == expectedSlide", DEMO)
        # The failure split must count on the same scoreboard the
        # uniqueness verdict used, not a max of both boards.
        self.assertIn("const uint32_t *board = useText ? textCounts : counts", DEMO)

    def test_carrier_refresh_call_is_fully_parenthesized(self):
        carrier = read("GestaltX/Facet/Carrier5G/Carrier5GView.swift")
        self.assertIn("run({ log in Carrier5GStore.loadStatus(log: log) }, deadlineSeconds: 30)", carrier)
        self.assertNotIn("} deadlineSeconds:", carrier)

    def test_statusbar_import_balances_scoped_access(self):
        tool = read("GestaltX/Facet/App/StatusBarTool.swift")
        self.assertIn("defer { if started { url.stopAccessingSecurityScopedResource() } }", tool)

    def test_gate_has_no_upstream_name(self):
        self.assertNotIn("Cyanide", GATE)
        self.assertIn("该组合已有真机测试记录，但测试所用的内核核心与本通道不同", GATE)

    def test_reason_text_mapping_exists(self):
        self.assertIn("enum KernelLiveProofReasonText", PROOF_TEXT)
        self.assertIn("活证失败：扫描时没有线程处于阻塞的内核保存状态", PROOF_TEXT)


if __name__ == "__main__":
    unittest.main()
