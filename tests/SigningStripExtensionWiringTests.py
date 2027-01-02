# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the strip-extension signing path.

When the saved profiles are a partner single-ID set, extensions
can never match and "choose a matching profile" is a dead end.
The second way out lets the user strip the unmatched extensions
and sign the main app only. Pins: the helper's open conditions
(main signable, only wrongIdentifier/wrongIdentifierAndCertificate/
missing extension blockers, tunnel never strippable), the
stripComponentIDs pass-through chain View -> Center -> Worker,
the worker's fail-closed strip step (after extract, before
signing, set assertion + verifyExecutables), the SignedAppRecord
field that makes renewal reproduce the strip set, the signedFile
full-set assertion staying intact, and the tunnel ban enforced
in both the helper/UI layer and the worker layer.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")
WORKER = (ROOT / "GestaltX/Signing/SigningWorker.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/Signing/SigningView.swift").read_text(encoding="utf-8")
MANAGEMENT = (ROOT / "GestaltX/Signing/SigningAppManagement.swift").read_text(encoding="utf-8")
STORAGE = (ROOT / "GestaltX/Signing/SigningStorage.swift").read_text(encoding="utf-8")


class HelperOpenConditionsTests(unittest.TestCase):
    def test_strippable_statuses_are_the_profile_fixable_ones(self):
        self.assertIn(
            "static let strippableStatuses: Set<Status> = "
            "[.wrongIdentifier, .wrongIdentifierAndCertificate, .missing]",
            CENTER)
        # Team / certificate / expiry blockers must not open the path.
        helper = CENTER.split("static func strippableComponents")[1].split("\n    }\n")[0]
        self.assertNotIn(".wrongTeam", helper)
        self.assertNotIn(".expired", helper)
        self.assertNotIn(".wrongCertificate", helper)

    def test_helper_requires_main_signable_and_no_update(self):
        self.assertIn("static func strippableComponents(checks: [Self], pending: PendingImport,",
                      CENTER)
        self.assertIn("guard !pending.isLilaShiftUpdate", CENTER)
        self.assertIn("main.status == .matched || main.status == .deviceUnknown", CENTER)
        # A blocking row that is not strippable closes the whole path.
        self.assertIn("guard strippableStatuses.contains(row.status),", CENTER)

    def test_helper_excludes_tunnel_extensions(self):
        self.assertIn('point?.contains("packet-tunnel") == true', CENTER)
        self.assertIn("!extensionPointIsTunnel(extensionPoints?[row.id]) else { return [] }",
                      CENTER)

    def test_impact_copy_maps_extension_points(self):
        for token in ["share-services", "widgetkit", "usernotifications.service",
                      "usernotifications.content", "watchkit", "packet-tunnel"]:
            self.assertIn(f'point.contains("{token}")', CENTER)
        self.assertIn("static func extensionImpact(for point: String?) -> String", CENTER)


class TunnelBanTwoLayersTests(unittest.TestCase):
    def test_ui_layer_marks_tunnel_and_blocks(self):
        self.assertIn("signing-strip-tunnel-blocked", VIEW)
        self.assertIn("网络隧道扩展不可剥离", VIEW)
        self.assertIn("SigningComponentCheck.extensionPointIsTunnel(", VIEW)

    def test_worker_layer_rechecks_points_from_package(self):
        strip = WORKER.split("func stripComponents(")[1].split("\n    }\n")[0]
        self.assertIn("Self.componentExtensionPoints(in: app)", strip)
        self.assertIn("SigningComponentCheck.extensionPointIsTunnel(points[id])", strip)
        # The tunnel refusal has its own error, not the generic
        # stale-task one: the stale copy ("list changed, refresh
        # and re-select") sends the user down a path that can
        # never fix a tunnel ban.
        tunnel = strip.split("extensionPointIsTunnel(points[id])")[1].split("}")[0]
        self.assertIn("throw SigningLocalError.stripTunnelForbidden", tunnel)
        self.assertNotIn("staleTask", tunnel)

    def test_tunnel_forbidden_error_has_matching_copy_in_both_layers(self):
        # Storage declares the case; the centre's description and
        # the view's blocked row carry the same tunnel wording.
        self.assertIn("case stripTunnelForbidden", STORAGE)
        self.assertIn("case .stripTunnelForbidden:", CENTER)
        centre_copy = CENTER.split("case .stripTunnelForbidden:")[1].split("\n")[0]
        for token in ("网络隧道扩展不可剥离", "VPN", "未执行剥离，也未签名安装",
                      "匹配全部组件的描述文件"):
            self.assertIn(token, centre_copy, token)
        self.assertIn("网络隧道扩展不可剥离", VIEW)
        self.assertIn("剥离后应用将失去 VPN 功能", VIEW)

    def test_legacy_import_without_extension_points_warns_unknown_types(self):
        # A nil extension-point table must be shown as "types
        # unknown, rechecked at execution", never silently read
        # as "no tunnel present".
        self.assertIn("if pending.componentExtensionPoints == nil", VIEW)
        self.assertIn("组件类型未知", VIEW)
        self.assertIn("剥离将在执行时逐项复核", VIEW)
        self.assertIn("signing-strip-unknown-component-types", VIEW)


class StripExecutionTests(unittest.TestCase):
    def test_strip_function_is_fail_closed(self):
        strip = WORKER.split("func stripComponents(")[1].split("\n    }\n")[0]
        # Main-app NSExtension host check refuses instead of editing.
        self.assertIn('mainInfo["NSExtension"] == nil else { throw SigningLocalError.mainAppHostsExtension }',
                      strip)
        self.assertIn("case mainAppHostsExtension", STORAGE)
        self.assertIn("case .mainAppHostsExtension:", CENTER)
        # Post-strip set must equal original minus strip set.
        self.assertIn("Set(after) == Set(before).subtracting(strip)", strip)
        # The post-strip re-check runs through the gate form:
        # verifyExecutables now returns the named protected
        # list, and the gate is what still throws on any
        # protected component left behind.
        self.assertIn("try SigningArchive.verifyNoProtectedComponents(in: app)", strip)
        # Extensions located by their own Info.plist ID, not file name.
        self.assertIn('info["CFBundleIdentifier"] as? String', strip)
        self.assertIn("try fm.removeItem(at: path)", strip)

    def test_strip_runs_after_extract_before_plugin_injection(self):
        body = WORKER.split("func signAndInstall(")[1]
        # The extract carries the import-time protected strip
        # set recorded on the pending import.
        extract_at = body.index("SigningArchive.extract(snapshot, in: staging,")
        self.assertIn("strippingProtectedExtensions: importStripSet", body)
        strip_at = body.index("try stripComponents(effectiveStripIDs, from: app, mainID: id,")
        inject_at = body.index("PluginInjector.inject(")
        self.assertLess(extract_at, strip_at)
        self.assertLess(strip_at, inject_at)

    def test_hard_gate_for_update_and_self_renewal(self):
        self.assertIn("guard case .manual = task, !isUpdate, !renewSelf else {", WORKER)
        # Renewal takes its strip set from the record, not a caller.
        self.assertIn("case .renewApp(let record): return record.strippedComponentIDs ?? []",
                      WORKER)

    def test_manual_expected_ids_come_from_pending(self):
        self.assertIn("if case .manual(let pending) = task { return pending.componentIDs }",
                      WORKER)


class PassThroughChainTests(unittest.TestCase):
    def test_worker_signature_and_record_persist(self):
        self.assertIn("stripComponentIDs: [String] = [],", WORKER)
        self.assertIn("var strippedComponentIDs: [String]?", WORKER)
        self.assertIn("strippedComponentIDs: strippedIDs)", WORKER)
        self.assertIn("strippedComponentIDs\n                ?? previous?.strippedComponentIDs",
                      WORKER)

    def test_center_passes_through_and_unblocks(self):
        self.assertIn("stripComponentIDs: [String] = []) async -> Bool", CENTER)
        self.assertIn("stripComponentIDs: stripComponentIDs,", CENTER)
        self.assertIn("stripComponentIDs: [String] = [], now: Date = Date())", CENTER)
        # The blocker is lifted only for exactly the eligible set.
        self.assertIn("Set(stripComponentIDs) == Set(SigningComponentCheck.strippableComponents(",
                      CENTER)

    def test_view_passes_selection_through_confirmation(self):
        self.assertIn("let stripComponentIDs: [String]", VIEW)
        self.assertIn("stripComponentIDs: request.stripComponentIDs)", VIEW)
        self.assertIn("prepareInstall(request.pending, stripComponentIDs: request.componentIDs)",
                      VIEW)


class ViewSelectionTests(unittest.TestCase):
    def test_per_item_toggles_default_off(self):
        self.assertIn("@State private var stripSelection: Set<String> = []", VIEW)
        self.assertIn("signing-strip-toggle-", VIEW)
        # Empty selection keeps Continue disabled (full-set condition below).
        self.assertIn(".disabled(center.busy || stripSelection != Set(strippable))", VIEW)
        # A new import resets the selection.
        self.assertIn("stripSelection = []", VIEW)

    def test_continue_enabled_only_for_full_strippable_set(self):
        # Stripping is all-or-nothing: the centre lifts its blocker
        # only when the strip set equals the strippable set, so the
        # Continue button must bind its enabled state to that same
        # equality instead of "any non-empty selection".
        self.assertIn(".disabled(center.busy || stripSelection != Set(strippable))", VIEW)
        self.assertNotIn(".disabled(center.busy || stripSelection.isEmpty)", VIEW)

    def test_partial_selection_shows_select_all_hint_in_place(self):
        # A non-empty but partial selection explains itself right in
        # the strip section instead of dying later on the centre's
        # generic blocker copy.
        self.assertIn("if !stripSelection.isEmpty && stripSelection != Set(strippable)", VIEW)
        self.assertIn("须勾选全部可剥离的扩展才能继续，未勾选的扩展仍会阻止安装。", VIEW)
        self.assertIn("signing-strip-requires-all", VIEW)
        # The confirmation dialog repeats the requirement as a fallback.
        dialog = VIEW.split('signCopy("剥离所选扩展，只签主程序"')[1]
        self.assertIn("须勾选全部可剥离的扩展才能继续，未勾选的扩展仍会阻止安装。", dialog)

    def test_impact_confirmation_names_each_extension(self):
        self.assertIn("剥离所选扩展，只签主程序", VIEW)
        self.assertIn("被剥离的扩展不会安装，相关功能不可用；主程序其余功能不受影响。"
                      "原安装包不会被修改，下次签名仍可重新选择。", VIEW)
        self.assertIn("signing-strip-continue", VIEW)


class RecordDisplayTests(unittest.TestCase):
    def test_pending_records_extension_points_at_import(self):
        self.assertIn("var componentExtensionPoints: [String: String]? = nil", WORKER)
        self.assertIn("componentExtensionPoints: Self.componentExtensionPoints(in: app)",
                      WORKER)
        self.assertIn("static func componentExtensionPoints(in app: URL) -> [String: String]",
                      WORKER)

    def test_record_detail_lists_stripped_components(self):
        self.assertIn("record.strippedComponentIDs", MANAGEMENT)
        self.assertIn("已剥离扩展", MANAGEMENT)

    def test_center_result_text_reports_strip(self):
        self.assertIn("已按你的确认剥离", CENTER)
        self.assertIn("record.strippedComponentIDs ?? []", CENTER)


class SignedFileStaysFullSetTests(unittest.TestCase):
    def test_signed_file_keeps_full_set_assertion(self):
        body = WORKER.split("func signedFile(for snapshot: PendingImport)")[1].split("\n    }\n")[0]
        self.assertIn("Set(receipt.identifiers.keys) == Set(ids)", body)
        self.assertIn("File export does not support stripping in this phase", body)
        # No strip parameter on the export path in this phase.
        self.assertNotIn("stripComponentIDs", body)


if __name__ == "__main__":
    unittest.main()
