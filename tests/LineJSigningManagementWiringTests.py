# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for line J (signing & app management).

Pins, per GAP-A3 §4.2 item:
- 4-16: the App ID quota view is fed by a live Apple
  `listAppIds` query through the saved account, failures
  surface as errors and clear the reading, and no hard-coded
  count is presented as live data;
- 4-20: the activation set is a user state distinct from the
  renewal `suspension` reasons, toggled through the existing
  signed-app record path;
- 4-5: the per-app page reuses the cache-clean channel and
  the existing renewal entry, and never invents a last-used
  time;
- 4-4: clones are the existing renamed-install records
  grouped by their original identifier, creation goes through
  the existing rename-on-sign flow, and the ban-risk warning
  for multi-open apps is on the page;
- 4-18: pairing management is a unified entry over the
  existing DVT pairing store (import / status / forget),
  aligned with the BackupsViews wording, with no new pairing
  mechanism.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "SigningEngine" / "Sources" / "SigningEngine" / "AppleIDSigning.swift"
WORKER = ROOT / "GestaltX" / "Signing" / "SigningWorker.swift"
CENTER = ROOT / "GestaltX" / "Signing" / "SigningCenter.swift"
VIEW = ROOT / "GestaltX" / "Signing" / "SigningView.swift"
MGMT = ROOT / "GestaltX" / "Signing" / "SigningAppManagement.swift"
BACKUPS = ROOT / "GestaltX" / "BackupsViews.swift"


def read(path):
    return path.read_text(encoding="utf-8")


class AppIDQuotaWiringTests(unittest.TestCase):
    def test_engine_lists_app_ids_from_apple(self):
        engine = read(ENGINE)
        self.assertIn("func listAppIDs(teamID: String)", engine)
        self.assertIn('call("listAppIds", parameters: ["teamId": teamID])', engine)
        self.assertIn("struct AppleAppIDRecord", engine)
        self.assertIn("static func appIDQuota(", engine)
        # The quota query is read-only: it must not register
        # App IDs or request profiles.
        quota = engine.split("static func appIDQuota(")[1]
        self.assertNotIn("ensureAppID", quota)
        self.assertNotIn("addAppId", quota)
        self.assertNotIn("downloadProvisioningProfile", quota)

    def test_worker_quota_uses_saved_account(self):
        worker = read(WORKER)
        self.assertIn("func appIDQuota(", worker)
        self.assertIn("SigningStorage.loadAccount()", worker)
        self.assertIn("AppleIDProvisioner.appIDQuota(", worker)

    def test_center_failure_clears_reading(self):
        center = read(CENTER)
        self.assertIn("func refreshAppIDQuota()", center)
        block = center.split("func refreshAppIDQuota()")[1].split("func forgetAppleID()")[0]
        self.assertIn("appIDQuota = nil", block)
        self.assertIn("appIDQuotaError = signingDescription(error)", block)

    def test_quota_view_source_is_the_query(self):
        mgmt = read(MGMT)
        self.assertIn("struct AppIDQuotaView", mgmt)
        self.assertIn("center.appIDQuota", mgmt)
        self.assertIn("center.refreshAppIDQuota()", mgmt)
        self.assertIn("signing-appid-quota-refresh", mgmt)
        # Remainder is labelled as policy-computed, and only
        # for free teams.
        self.assertIn("AppIDQuotaPresentation.remaining", mgmt)
        self.assertIn("teamIsFree == true", mgmt)

    def test_quota_reachable_from_signing_home(self):
        view = read(VIEW)
        self.assertIn("AppIDQuotaView()", view)
        self.assertIn("signing-appid-quota", view)
        # The pre-existing hard-coded limits copy stays only as
        # the signed-out explanation in the Apple ID section.
        self.assertIn("免费账号限制：描述文件 7 天", view)


class ActivationSetWiringTests(unittest.TestCase):
    def test_deactivation_is_distinct_from_suspension(self):
        worker = read(WORKER)
        self.assertIn("var deactivatedAt: Date?", worker)
        self.assertIn("var slotActive: Bool { deactivatedAt == nil }", worker)
        # A deactivated record leaves automatic renewal; a
        # suspended one was already excluded for its own reason.
        self.assertIn("suspension == nil && autoRenewEnabled != false && deactivatedAt == nil",
                      worker)

    def test_toggle_goes_through_record_store(self):
        worker = read(WORKER)
        self.assertIn("func setSignedAppActive(_ bundleID: String, active: Bool)", worker)
        block = worker.split("func setSignedAppActive")[1].split("func resumeSignedApp")[0]
        self.assertIn("updateRecord(bundleID)", block)
        self.assertIn("$0.deactivatedAt = active ? nil : Date()", block)
        # The toggle never touches suspension state.
        self.assertNotIn("suspension", block)
        center = read(CENTER)
        self.assertIn("func setSignedAppActive(_ app: SignedAppRecord, active: Bool)", center)
        self.assertIn("worker.setSignedAppActive(app.bundleID, active: active)", center)

    def test_activation_page_and_entry(self):
        mgmt = read(MGMT)
        self.assertIn("struct SignedAppActivationView", mgmt)
        self.assertIn("ActivationSetPresentation.activeCount", mgmt)
        self.assertIn("center.setSignedAppActive(app, active: value)", mgmt)
        self.assertIn("signingSuspensionDescription(suspension)", mgmt)
        view = read(VIEW)
        self.assertIn("SignedAppActivationView()", view)
        self.assertIn("signing-activation", view)


class PerAppPageWiringTests(unittest.TestCase):
    def test_detail_page_aggregates_one_record(self):
        mgmt = read(MGMT)
        self.assertIn("struct SignedAppDetailView", mgmt)
        self.assertIn("SignedAppDetailView(bundleID: item.bundleID)", mgmt)
        view = read(VIEW)
        self.assertIn("SignedAppDetailView(bundleID: app.bundleID)", view)
        self.assertIn("signing-app-detail", view)

    def test_storage_goes_through_cache_clean_channel(self):
        mgmt = read(MGMT)
        self.assertIn("CacheCleanEngine.measureAppCache(containerRoot:", mgmt)
        self.assertIn("CacheCleanEngine.cleanAppCache(containerRoot:", mgmt)
        self.assertIn("ContainerInventory.containers(for: bundleID)", mgmt)
        self.assertIn("result.freedBytes", mgmt)

    def test_no_invented_last_used_and_renewal_entry(self):
        mgmt = read(MGMT)
        self.assertIn("系统未提供其他应用的最近打开时间", mgmt)
        self.assertIn("center.renewSignedApp(record)", mgmt)


class CloneContainerWiringTests(unittest.TestCase):
    def test_groups_are_renamed_records_by_origin(self):
        mgmt = read(MGMT)
        self.assertIn("struct DataContainerManagementView", mgmt)
        self.assertIn("record.renamedFrom ?? record.bundleID", mgmt)
        self.assertIn("CloneGroupPresentation.groups(center.overview.signedApps)", mgmt)

    def test_create_clone_uses_existing_rename_flow(self):
        mgmt = read(MGMT)
        self.assertIn("center.importIPA(url)", mgmt)
        self.assertIn("center.overview.pendingRenameCandidates.first", mgmt)
        self.assertIn("center.installPending(pending, renameTarget: target)", mgmt)

    def test_switch_and_delete_use_record_paths(self):
        mgmt = read(MGMT)
        self.assertIn("center.setSignedAppActive(sibling, active: false)", mgmt)
        self.assertIn("center.setSignedAppActive(record, active: true)", mgmt)
        self.assertIn("center.removeSignedApp(clone, clearCache: true)", mgmt)

    def test_ban_risk_warning_present(self):
        mgmt = read(MGMT)
        self.assertIn("signing-clone-ban-warning", mgmt)
        self.assertIn("封号风险", mgmt)
        self.assertIn("不承诺防封", mgmt)
        view = read(VIEW)
        self.assertIn("DataContainerManagementView()", view)


class ManualInstallGuardTests(unittest.TestCase):
    def test_confirmation_is_snapshot_not_live_form(self):
        view = read(VIEW)
        dialog = view.split("presenting: installConfirmation)", 1)[1].split(".confirmationDialog(", 1)[0]
        for required in ("request.pending", "request.renameTarget", "request.enhancements",
                         "request.pluginIDs", "request.pluginWeakDowngrade", "Text(request.summary)"):
            self.assertIn(required, dialog)
        self.assertNotIn("center.overview.pendingImport", dialog)
        self.assertIn("onChange(of: center.overview.pendingImport)", view)
        self.assertIn("blocker != nil || needsPairing", view)

    def test_manual_preflight_runs_before_worker_and_batch_never_picks_an_id(self):
        center = read(VIEW.with_name("SigningCenter.swift"))
        manual = center.split("func installPending(", 1)[1].split("func pendingInfoPlist", 1)[0]
        self.assertLess(manual.index("overviewStale"), manual.index("manualInstallBlocker"))
        self.assertLess(manual.index("manualInstallBlocker"), manual.index("await perform("))
        batch = center.split("func installBatch(", 1)[1].split("func install(renewSelf:", 1)[0]
        self.assertNotIn("pendingRenameCandidates.first", batch)
        self.assertIn("pendingRenameCandidates.isEmpty", batch)
        self.assertIn("seenIDs.insert(", batch)
        self.assertIn("presenting: cloneConfirmation", read(MGMT))

    def test_device_and_identity_checks_do_not_trust_container_metadata(self):
        view = read(VIEW)
        self.assertNotIn("deviceField.edit(udid)", view)
        refill = view.split("private func refillDeviceIfNeeded()", 1)[1].split("private func validateIdentity", 1)[0]
        self.assertLess(refill.index("store.hasPairingFile()"), refill.index("store.loadPeerDevice()"))
        self.assertIn("SigningPolicy.coversDevice(", view)
        worker = read(VIEW.with_name("SigningWorker.swift"))
        self.assertIn("existing?.identity().certificate", worker)
        self.assertNotIn("existing?.archive == archive", worker)
        self.assertIn("result.installPairingRecordPresent = try? DVTPairingStore().hasPairingFile()", worker)
        self.assertNotIn("result.installChannelPaired = true", worker)

    def test_self_update_is_rechecked_and_separate_from_other_app_renewals(self):
        worker = read(VIEW.with_name("SigningWorker.swift"))
        self.assertIn("updateSHA256: handoff?.sha256", worker)
        install = worker.split("func signAndInstall(", 1)[1]
        self.assertLess(install.index("OTASHA256.fileDigest(snapshot)"), install.index("BundleSigner.signWithOutcome"))
        self.assertLess(install.index("try verifyUpdateMaterial("), install.index("BundleSigner.signWithOutcome"))
        self.assertIn("if !renewSelf && !isUpdate", install)
        self.assertIn("renameTarget == nil, enhancements.isEmpty, pluginIDs.isEmpty", install)
        self.assertIn("signedApps().filter { $0.bundleID != SigningPolicy.aurora }", worker)

    def test_unreadable_material_is_not_treated_as_missing(self):
        worker = read(VIEW.with_name("SigningWorker.swift"))
        storage = read(VIEW.with_name("SigningStorage.swift"))
        self.assertIn("let existing = try SigningStorage.loadIfPresent()", worker)
        self.assertIn("let prior = try SigningStorage.loadIfPresent()", worker)
        self.assertNotIn("let prior = try? Data(contentsOf: file)", storage)
        self.assertIn("error.code == .fileReadNoSuchFile", storage)

    def test_renewal_does_not_treat_the_earliest_expiry_as_the_last(self):
        center = read(VIEW.with_name("SigningCenter.swift"))
        material = center.split("var signingMaterialBlockers:", 1)[1].split("var autoRenewalBlockers:", 1)[0]
        self.assertIn("overview.latestProfileExpiry", material)
        self.assertNotIn("overview.earliestProfileExpiry", material)
        self.assertIn(".disabled(center.selfInstallBlocker != nil)", read(VIEW))
        self.assertIn("gaps ? .actionNeeded : .checkSucceeded", center)

    def test_pairing_writes_and_deletes_verify_the_physical_keychain_result(self):
        store = read(VIEW.parent.parent / "DVTPort" / "Core" / "DVTPairingStore.swift")
        write = store.split("private func save(", 1)[1].split("static func verifyReadback", 1)[0]
        self.assertNotIn("if addStatus == errSecSuccess { return }", write)
        self.assertLess(write.index("SecItemUpdate("), write.index("verifyReadback(expected: data)"))
        delete = store.split("private func delete(account:", 1)[1]
        self.assertLess(delete.index("SecItemDelete("), delete.index("verifyReadback(expected: nil)"))
        self.assertIn("try load(account: account)", delete)
        self.assertNotIn("return result as? Data", store)

    def test_account_snapshot_does_not_mistake_lock_for_absence(self):
        storage = read(VIEW.with_name("SigningStorage.swift"))
        strict = storage.split("func loadAccountIfPresent()", 1)[1].split("func removeMaterial(", 1)[0]
        self.assertIn("status == errSecItemNotFound", strict)
        self.assertIn("throw SigningLocalError.keychain(status)", strict)
        self.assertIn("throw SigningLocalError.readback", strict)
        self.assertIn("let prior = try loadAccountIfPresent()", storage)
        self.assertNotIn("priorAccount: SigningStorage.loadAccount() ??", read(VIEW.with_name("SigningWorker.swift")))

    def test_pairing_is_bounded_and_parsed_before_storage(self):
        block = read(MGMT).split("private func importPairing(", 1)[1].split("private func forget()", 1)[0]
        self.assertIn("SigningArchive.read(url, limit:", block)
        self.assertNotIn("Data(contentsOf:", block)
        self.assertLess(block.index("DVTFFIPairingFile.fromBytes"), block.index("savePairingFile(bytes)"))
        self.assertIn("defer { bytes.wipe() }", block)


class PairingManagementWiringTests(unittest.TestCase):
    def test_device_mismatch_offers_reselection_and_udid_copy(self):
        view = read(VIEW)
        material = view.split("var material:")[1].split("var deviceIDRow:")[0]
        self.assertIn("profileDeviceMismatch", material)
        self.assertIn("deviceIDRow", material)
        self.assertIn("pick(.profiles)", material)
        guidance = read(CENTER).split("case .profileDeviceMismatch:")[1].split("case .profileDeviceUnknown:")[0]
        self.assertIn(".mobileprovision", guidance)

    def test_unified_entry_over_existing_store(self):
        mgmt = read(MGMT)
        self.assertIn("struct PairingManagementView", mgmt)
        self.assertIn("let store = DVTPairingStore()", mgmt)
        self.assertIn("store.hasPairingFile()", mgmt)
        self.assertIn("store.loadPeerDevice()", mgmt)
        self.assertIn("DVTPairingStore().savePairingFile(bytes)", mgmt)
        self.assertIn("DVTPairingStore().deleteAll()", mgmt)
        view = read(VIEW)
        self.assertIn("PairingManagementView()", view)
        self.assertIn("signing-pairing", view)

    def test_wording_aligned_with_backups_coverage(self):
        backups = read(BACKUPS)
        self.assertIn("DVT pairing (kept in the Keychain", backups)
        mgmt = read(MGMT)
        self.assertIn("不随备份恢复", mgmt)
        self.assertIn("本机钥匙串", mgmt)

    def test_no_new_pairing_mechanism(self):
        mgmt = read(MGMT)
        block = mgmt.split("struct PairingManagementView")[1]
        # Only the store's existing save/load/delete surface
        # is used; no pairing handshake is reimplemented here.
        self.assertNotIn("DVTPairableHost", block)
        self.assertNotIn("DVTSession", block)
        self.assertNotIn("verifyPairing", block)


class ComponentSelectionWiringTests(unittest.TestCase):
    def test_one_inventory_and_no_false_component_success(self):
        worker = read(WORKER)
        engine = read(ENGINE.parent / "SigningEngine.swift")
        self.assertIn("try BundleSigner.componentIdentifiers(in: app)", worker)
        self.assertIn("componentIDs: inventory", worker)
        self.assertIn("let all = try inventory(app)", engine)
        self.assertIn("overview.renewalIDs.map", worker)
        self.assertIn("SigningPolicy.variant(componentIDs: result.installedIDs)", worker)
        self.assertIn("let pending = result.pendingImport", worker)
        self.assertIn("profile.grantsIncreasedMemory", worker)
        self.assertNotIn("pendingGrantsIncreasedMemory", worker)

    def test_component_mismatch_blocks_confirmation_without_removing_extensions(self):
        center = read(CENTER)
        view = read(VIEW)
        rules = center.split("struct SigningComponentCheck:", 1)[1].split(
            "extension SigningOverview", 1)[0]
        self.assertIn("SigningPolicy.renamePlan", rules)
        self.assertIn("SigningPolicy.diagnoseProfile", rules)
        self.assertIn("team != mainTeam", rules)
        self.assertIn("case .deviceUnknown:", rules)
        self.assertIn("active.deviceCovered", rules)
        self.assertIn("requiresIncreasedMemory: enhancements.increasedMemory", center)
        self.assertIn("requiresIncreasedMemory: enhanceDraft.increasedMemory", view)
        self.assertIn("componentChecklist(pending)", view)
        self.assertNotIn("removeItem", rules)
        self.assertNotIn("SecItem", rules)


if __name__ == "__main__":
    unittest.main()
