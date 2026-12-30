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


class PairingManagementWiringTests(unittest.TestCase):
    def test_install_preflight_precedes_staging_and_keeps_live_verification(self):
        install = read(WORKER).split("func signAndInstall(")[1]
        before_staging, after_staging = install.split("let staging = try workDirectory()", 1)
        self.assertIn("try Self.requireInstallPairing(store)", before_staging)
        self.assertIn("try await transport.verifyPairing()", after_staging)

    def test_install_offers_pairing_before_confirmation(self):
        view = read(VIEW)
        section = view.split("var otherAppsSection:")[1].split("ForEach(center.overview.signedApps)")[0]
        batch = read(VIEW.with_name("SigningEnhanceView.swift")).split("struct SigningBatchView:")[1]
        for entry in (section, batch):
            self.assertIn("SigningInstallPairingHint", entry)
            self.assertIn("installChannelPaired != true", entry)
        self.assertIn("refreshInstallPairing()", section.split("confirmInstall = true")[0])
        hint = view.split("struct SigningInstallPairingHint:")[1].split("struct SigningView:")[0]
        self.assertIn("DVTLocationPage()", hint)
        self.assertIn("PairingManagementView()", hint)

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


if __name__ == "__main__":
    unittest.main()
