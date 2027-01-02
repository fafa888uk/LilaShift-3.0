# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for 6.4 cloud backup.

The behaviour tests live in tests/CloudBackupTests.swift and
need Xcode; these checks run anywhere and pin the invariants a
merge must not silently drop:

- the envelope contract is one format shared with the install
  site (format id + AES-256-GCM), sealed with CryptoKit AES-GCM
  and opened only through the key in the Keychain;
- the encryption key item is iCloud-Keychain synchronizable
  while the device token item is ThisDeviceOnly — the split is
  the feature's signing-shape honesty, not an accident;
- a failed decryption is a hard error before any local write:
  `restore` opens the envelope before `apply` runs;
- the payload collection is the local backup collection (store
  library files + preferences snapshot + identity backup),
  installed back through the store's verified-pair installer,
  never by writing the live cache;
- the automatic pass rides the foreground coordinator and only
  uploads on a content-digest change;
- the page carries the honest copy (key loss, signing shapes)
  and the Backups page links to it.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def function_body(source, signature):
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


CORE = read("GestaltX/CloudBackup.swift")
VIEW = read("GestaltX/CloudBackupView.swift")


class CloudBackupContractTests(unittest.TestCase):
    def test_envelope_format_matches_server_contract(self):
        self.assertIn('formatID = "lilashift.cloud-backup"', CORE)
        self.assertIn('"AES-256-GCM"', CORE)
        self.assertIn("AES.GCM.seal", CORE)
        self.assertIn("AES.GCM.open", CORE)
        self.assertIn("SymmetricKey(size: .bits256)", CORE)

    def test_server_endpoints_are_the_install_site_api(self):
        self.assertIn("https://install.fafa888.uk", CORE)
        for path in ("api/cloud-backup/bind", "api/cloud-backup/list",
                     "api/cloud-backup/upload", "api/cloud-backup/download",
                     "api/cloud-backup/revoke"):
            self.assertIn(path, CORE)

    def test_key_synchronizable_token_device_only(self):
        key_write = function_body(CORE, "static func importKey")
        self.assertIn("synchronizable: true", key_write)
        token_write = function_body(CORE, "static func storeToken")
        self.assertIn("synchronizable: false", token_write)
        self.assertIn("kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly",
                      token_write)

    def test_key_writes_are_read_back_verified(self):
        write = function_body(CORE, "private static func write")
        self.assertIn("read(account: account, synchronizable: synchronizable) == data",
                      write)

    def test_receipt_requires_exact_remote_readback(self):
        upload = function_body(CORE, "static func upload(envelope:")
        self.assertLess(upload.index("receipt.stage(in:"), upload.index("try await confirm(receipt"))
        self.assertNotIn("confirmedUploadKey", upload)
        check = function_body(CORE, "static func confirm(_ receipt:")
        self.assertIn("download(version: receipt.version, expectedToken: token)", check)
        self.assertIn("CloudBackupKeyStore.loadKey() == key", check)
        proof = function_body(CORE, "func confirm(_ downloaded:")
        self.assertLess(proof.index("intent.matches(downloaded, token:"), proof.index("confirmedUploadKey"))
        self.assertIn("BackupEngine.sha256Hex(of: downloaded) == envelopeDigest", CORE)
        auto = function_body(CORE, "static func uploadIfChanged()")
        self.assertLess(auto.index("CloudBackupService.confirm("), auto.index("CloudBackupService.upload("))
        # A failed confirmation now reports an explicit outcome to the backup page.
        check = auto[auto.index("CloudBackupService.confirm("):auto.index("CloudBackupService.upload(")]
        self.assertIn("lastFailureReason = CloudBackupError.failureReason(for: error)", check)
        self.assertLess(check.index("lastFailureReason = CloudBackupError.failureReason(for: error)"), check.index("buildPayload()"))
        self.assertNotIn("try? await CloudBackupService.confirm", auto)

    def test_lost_receipt_is_reconciled_without_an_extra_post(self):
        upload = function_body(CORE, "static func upload(envelope:")
        self.assertLess(upload.index("intent.stage(in:"), upload.index('send("api/cloud-backup/upload"'))
        self.assertIn("CloudUploadIntent.definitelyUnsent(error)", upload)
        self.assertIn("CloudUploadIntent.undoUnsent", upload)
        self.assertNotIn("set(Data()", upload)
        pending = function_body(CORE, "static func confirm(pending:")
        self.assertNotIn('method: "POST"', pending)
        self.assertNotIn("upload(envelope:", pending)
        self.assertIn("row.belongs(to: token)", pending)
        self.assertIn("budget -= row.size", pending)
        ordered = ["intent.belongs(to: token)", "try await list()",
                   "download(version: row.version, expectedToken: token)",
                   "intent.matches(downloaded, token: token)", "try prior.confirm(downloaded",
                   "recovering: pending", "CloudBackupKeyStore.loadToken()?.token == token &&"]
        self.assertEqual([pending.index(s) for s in ordered], sorted(pending.index(s) for s in ordered))
        self.assertIn("confirm(pending: data", function_body(CORE, "static func backUpNow("))
        self.assertIn("confirm(pending: pending", function_body(CORE, "static func uploadIfChanged()"))

    def test_both_receipt_paths_authenticate_the_current_readable_backup(self):
        check = function_body(CORE, "static func confirm(_ receipt:")
        self.assertLess(check.index("receipt.belongs(to: token)"), check.index("try await download("))
        self.assertIn("try receipt.confirm(remote, token: token, key: key", check)
        self.assertIn("CloudBackupKeyStore.loadToken()?.token == token &&", check)
        pending = function_body(CORE, "static func confirm(pending:")
        self.assertNotIn("prior.stage(", pending)
        self.assertIn("try prior.confirm(downloaded, token: token, key: key", pending)
        proof = function_body(CORE, "func confirm(_ downloaded:")
        ordered = ["belongs(to: token)", "intent.matches(downloaded, token: token)",
                   "original == pending", "decode(CloudUploadIntent.self", "decode(Self.self",
                   "CloudBackupCrypto.open(downloaded", "contentDigest(payload) == intent.contentDigest",
                   "isCurrent()", "pendingUploadKey) == pending", "defaults.set(contentDigest",
                   "confirmedUploadKey", "defaults.removeObject(forKey: CloudBackupAuto.pendingUploadKey)"]
        positions = [proof.index(s) for s in ordered]
        self.assertEqual(positions, sorted(positions))
        self.assertNotIn("CloudBackupPackage.apply(", proof)

    def test_clearing_upload_evidence_is_read_back(self):
        cleanup = function_body(CORE, "static func clearEvidence(")
        self.assertLess(cleanup.index("removeObject(forKey:"), cleanup.index("object(forKey:"))
        for fn in ("static func importKey(", "static func storeToken(", "static func clearToken("):
            self.assertIn("return CloudBackupAuto.clearEvidence()", function_body(CORE, fn))

    def test_key_changes_and_cleanup_are_conditional_and_verified(self):
        self.assertIn("CloudBackupKeyStore.clearToken(matching: token)", CORE)
        self.assertIn("== errSecItemNotFound", function_body(CORE, "func confirmedMissing("))
        self.assertIn("return confirmedMissing(", function_body(CORE, "private static func remove("))
        key_import = function_body(CORE, "static func importKey(")
        self.assertIn("expectedDigest == BackupEngine.sha256Hex(of: old)", key_import)
        self.assertIn("confirmedMissing(account: keyAccount", key_import)
        self.assertIn("read(account: keyAccount, synchronizable: true) == data", key_import)
        self.assertIn("replacing: data.previousDigest", VIEW)
        self.assertNotIn("dedicated ID): full support.", VIEW)

    def test_library_and_export_success_follow_readback(self):
        doc = read("GestaltX/GestaltDocument.swift")
        commit = function_body(doc, "func publishCloudLibraryFiles(")
        self.assertLess(commit.index("contentsOf: temp"), commit.index("try fm.moveItem"))
        self.assertIn("contentsOf: item.destination", commit)
        self.assertIn("added.reversed()", commit)
        export = function_body(VIEW, "func writeVerifiedExport(")
        self.assertIn("contentsOf: url", export)
        self.assertIn(".completeFileProtection", export)

    def test_stale_actions_never_follow_a_rebinding(self):
        for name in ("backUpNow", "revoke"):
            body = function_body(CORE, "static func " + name + "(expectedBindingID:")
            self.assertIn("confirmedToken(expectedBindingID, currentToken:", body)
            self.assertLess(body.index("uploadGate.begin()"), body.index("confirmedToken("))
            self.assertIn("CloudBackupService." + name + "(expectedBindingID: expected", VIEW)
        self.assertIn("presenting: pendingUnbind", VIEW)
        self.assertIn("presenting: pendingNewVersion", VIEW)
        refresh = function_body(VIEW, "private func refresh()")
        self.assertIn("pendingUnbind = nil; pendingNewVersion = nil", refresh)
        insert = function_body(CORE, "private static func write(account:")
        self.assertIn("SecItemAdd(", insert)
        self.assertNotIn("SecItemUpdate", insert)
        self.assertIn("canBindNewToken()", function_body(CORE, "static func bind(code:"))
        self.assertIn("confirmedMissing(account: tokenAccount", function_body(CORE, "static func storeToken"))

    def test_files_are_scoped_cancelable_and_decrypted_after_confirmation(self):
        reading = function_body(VIEW, "func read(")
        self.assertIn("stopAccessingSecurityScopedResource()", reading)
        self.assertIn("limit: CloudBackupPackage.maxPayloadBytes * 2", reading)
        self.assertNotIn("CloudBackupCrypto.open(", reading)
        self.assertIn("pendingFileRestore = envelope", VIEW)
        self.assertIn("fileTask?.cancel()", VIEW)
        local = function_body(CORE, "static func restoreLocal(")
        self.assertLess(local.index("uploadGate.begin()"), local.index("CloudBackupCrypto.open"))
        self.assertLess(local.index("CloudBackupKeyStore.loadKey() == key"), local.index("CloudBackupPackage.apply"))
        export = function_body(CORE, "static func localExport(")
        self.assertIn("CloudBackupKeyStore.loadToken()?.token == start", export)
        self.assertLess(export.index("CloudBackupCrypto.seal"), export.index("CloudBackupKeyStore.loadKey() == key"))
        self.assertIn("guard id == transferID, !Task.isCancelled", function_body(VIEW, "private func exportBackup()"))

    def test_restore_rechecks_the_selected_record_and_reports_the_result(self):
        body = function_body(CORE, "static func restore(version selected: RemoteVersion)")
        markers = ("selected.belongs(to: token)", "current.contains(selected)",
                   "download(version: selected.version, expectedToken: token)",
                   "envelope.count == selected.size", "CloudBackupCrypto.open",
                   "CloudBackupPackage.apply")
        positions = [body.index(item) for item in markers]
        self.assertEqual(positions, sorted(positions))
        root = (ROOT / "GestaltX/AuroraRootView.swift").read_text(encoding="utf-8")
        self.assertNotIn("try? await CloudBackupService.restore", root)
        self.assertIn("CloudBackupService.restore(version: candidate)", root)
        self.assertIn("CloudBackupView.restoreMessage(report)", root)
        self.assertIn("cloudRestoreResult = CloudBackupError.failureReason(for: error)", root)

    def test_restore_decrypts_before_applying(self):
        body = function_body(CORE, "static func restore(version selected:")
        self.assertLess(body.index("selected.belongs(to: token)"), body.index("await download("))
        self.assertIn("bindingID == CloudBackupService.identity(token)", CORE)
        self.assertLess(body.index("await download("), body.index("CloudBackupCrypto.open"))
        self.assertLess(body.index("CloudBackupCrypto.open"),
                        body.index("CloudBackupPackage.apply"))

    def test_wrong_key_is_a_named_failure(self):
        body = function_body(CORE, "static func open(_ envelopeData: Data, key: SymmetricKey)")
        self.assertIn("CloudBackupError.decryptionFailed", body)


class CloudBackupPayloadTests(unittest.TestCase):
    def test_payload_uses_the_local_backup_collection(self):
        body = function_body(CORE, "static func buildPayload()")
        self.assertIn("cloudBackupLibraryFiles()", body)
        self.assertIn("LilaPreferenceStore.shared", body)
        self.assertIn("R2IdentityBackupStore.load()", body)

    def test_apply_lands_in_library_not_live_cache(self):
        body = function_body(CORE, "static func apply(_ zipData: Data)")
        self.assertIn("installCloudBackupLibraryFiles", body)
        self.assertIn("LilaPreferenceStore.shared.restore", body)
        self.assertIn("recoverMirrorIfNeeded", body)

    def test_store_installer_verifies_pairs_and_gates_originals(self):
        store = read("GestaltX/GestaltDocument.swift")
        body = function_body(store, "func installCloudBackupLibraryFiles")
        self.assertIn("backupDigest(payload)", body)
        self.assertIn("GestaltDocument(data: payload)", body)
        self.assertIn('plist["deviceID"] as? String == deviceID', body)
        collect = function_body(store, "func cloudBackupLibraryFiles()")
        self.assertIn("backupData(record)", collect)

    def test_identity_restore_never_overwrites(self):
        body = function_body(CORE, "static func apply(_ zipData: Data)")
        self.assertIn("case .missing = R2IdentityBackupStore.status()", body)
        self.assertIn("DeviceAnchor.preserveOrInsertMirror(record)", body)
        self.assertNotIn("DeviceAnchor.mirrorIdentityBackup(record)", body)
        self.assertIn("R2IdentityBackupStore.load() == record", body)
        anchor = read("GestaltX/DeviceAnchor.swift")
        self.assertIn("if current.identityBackup == nil", anchor)
        self.assertIn("case .unavailable: return false", anchor)
        self.assertIn("return lookupUnlocked() == .absent", anchor)

    def test_partial_restore_and_manifest_failure_are_reported(self):
        body = function_body(CORE, "static func apply(_ zipData: Data)")
        page = read("GestaltX/CloudBackupView.swift")
        for field in ("preferenceRestoreIncomplete", "identityUnconfirmed", "recognitionUnconfirmed"):
            self.assertIn("report." + field, body)
            self.assertIn("if report." + field, page)
        self.assertIn("DeviceAnchor.backupManifest()", body)
        self.assertIn("!report.preferenceRestoreIncomplete", body)


class CloudBackupAutoTests(unittest.TestCase):
    def test_auto_backup_rides_foreground_coordinator(self):
        coordinator = read("GestaltX/ForegroundChecksCoordinator.swift")
        self.assertIn("CloudBackupAuto.uploadIfChanged()", coordinator)

    def test_new_binding_requires_opt_in_and_unseen_versions_pause_automatic_upload(self):
        bind = function_body(CORE, "static func bind(code:")
        self.assertLess(bind.index("CloudBackupAuto.isEnabled = false"), bind.index("CloudBackupKeyStore.storeToken("))
        auto = function_body(CORE, "static func uploadIfChanged()")
        review = auto[auto.index("if needsCloudReview"):auto.index("let payload =")]
        self.assertIn("guard existing.isEmpty else { return .reviewRemote }", review)
        self.assertNotIn("local.isEmpty", review)
        self.assertIn("scope == CloudBackupScope.current()", auto)
        self.assertIn("await CloudBackupAuto.uploadIfChanged()", read("GestaltX/BackupsViews.swift"))

    def test_existing_binding_keeps_legacy_setting_and_digest_gate(self):
        self.assertIn('as? Bool ?? true', CORE)
        body = function_body(CORE, "static func uploadIfChanged()")
        self.assertIn("contentDigest", body)
        self.assertIn("guard isEnabled, !Task.isCancelled else { return .localOnly }", body)
        self.assertIn("guard let binding = CloudBackupKeyStore.loadToken() else { return .localOnly }", body)
        self.assertIn("CloudBackupKeyStore.loadKey()", body)
        self.assertIn("uploadGate.begin()", body)
        self.assertIn("defer { uploadGate.end() }", body)
        self.assertIn("existing.isEmpty", body)
        recheck = "CloudBackupKeyStore.loadToken()?.token == binding.token"
        upload = body.index("await CloudBackupService.upload")
        self.assertLess(body.index(recheck), upload)
        # The post-upload check now gates the common readback receipt, not
        # a second optimistic write by the foreground coordinator.
        self.assertNotIn("set(digest", body)
        confirm = function_body(CORE, "static func confirm(_ receipt:")
        self.assertGreater(confirm.index("CloudBackupKeyStore.loadToken()?.token == token &&"),
                           confirm.index("try await download("))
        persist = function_body(CORE, "func confirm(_ downloaded:")
        self.assertLess(persist.index("isCurrent()"), persist.index("defaults.set(contentDigest"))

    def test_changes_of_binding_or_key_abort_manual_transfers(self):
        upload = function_body(CORE, "static func backUpNow(")
        network = upload.index("await upload(")
        self.assertLess(upload.index("confirmedToken(expectedBindingID"), upload.index("buildPayload()"))
        self.assertGreater(upload.index("try verifyBinding(expectedBindingID"), upload.index("buildPayload()"))
        self.assertLess(upload.index("try verifyBinding(expectedBindingID"), network)
        self.assertLess(upload.index("CloudBackupKeyStore.loadKey() == key"), network)
        restore = function_body(CORE, "static func restore(version selected:")
        mutation = restore.index("await CloudBackupPackage.apply(")
        self.assertLess(restore.index("let token = CloudBackupKeyStore.loadToken()?.token"), restore.index("await download("))
        for check in ("CloudBackupKeyStore.loadToken()?.token == token", "CloudBackupKeyStore.loadKey() == key"):
            self.assertGreater(restore.index(check), restore.index("await download("))
            self.assertLess(restore.index(check), mutation)

    def test_key_export_never_silently_creates_a_new_identity(self):
        export = function_body(VIEW, "private func exportKey()")
        self.assertNotIn("ensureKey()", export)
        self.assertIn("CloudBackupFileIO.writeVerifiedExport(", export)
        self.assertIn(".completeFileProtection", function_body(VIEW, "func writeVerifiedExport("))
        self.assertIn("UUID().uuidString", export)
        self.assertIn("onDisappear { discardExports() }", VIEW)

    def test_confirmed_binding_is_rechecked_before_requests_and_on_reply(self):
        request = function_body(CORE, "private static func send(url:")
        wire = request.index("await URLSession.shared.data")
        self.assertLess(request.index("try verifyBinding("), wire)
        self.assertGreater(request.rindex("try verifyBinding("), wire)
        self.assertIn(".scoped(to: token)", function_body(CORE, "private static func listOnce()"))
        self.assertIn("copy.bindingID = CloudBackupService.identity(token)", function_body(CORE, "func scoped(to token:"))
        self.assertIn("CloudBackupService.restore(version: version)", VIEW)
        self.assertIn("CloudBackupService.restore(version: candidate)", read("GestaltX/AuroraRootView.swift"))
        self.assertIn("presenting: pendingUnbind", VIEW)
        self.assertLess(VIEW.index("presenting: pendingUnbind"), VIEW.index("CloudBackupService.revoke("))
        self.assertIn("expectedBindingID: expected", VIEW)
        self.assertIn("version.bindingID != bindingID", VIEW)

    def test_cloud_transfer_files_are_removed_even_after_dismissal(self):
        export = function_body(VIEW, "private func exportBackup()")
        self.assertLess(export.index("guard id == transferID"), export.index("exportBackupURL = url"))
        self.assertIn("FileManager.default.removeItem(at: url)", export)
        self.assertIn("fileTask?.cancel()", function_body(VIEW, "private func discardExports()"))
        self.assertIn("try Task.checkCancellation()", function_body(VIEW, "static func export()"))
        self.assertIn("try writeVerifiedExport(envelope, to: url)", function_body(VIEW, "static func export()"))
        self.assertIn(".completeFileProtection", function_body(VIEW, "static func writeVerifiedExport("))
        self.assertIn("CloudBackupFileIO.read(file)", VIEW)
        self.assertIn("presenting: pendingFileRestore", VIEW)
        self.assertIn("CloudBackupPackage.maxPayloadBytes * 2", VIEW)

    def test_reinstall_restore_offer_requires_empty_library(self):
        body = function_body(CORE, "static func availableRestore()")
        self.assertIn("records.isEmpty", body)
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn("CloudBackupAuto.availableRestore()", root)


class CloudBackupSigningScopeTests(unittest.TestCase):
    """The scope gate must recognise both house signing lines.

    The direct-install line grants the team group only; the
    partner line grants five per-certificate random groups that
    can only be matched by shape. Pin both, plus the two call
    sites that consume the verdict (page + automatic upload).
    """

    KEY = read("GestaltX/CloudBackupDeviceKey.swift")

    def test_scope_set_covers_both_named_groups(self):
        self.assertIn('"group.com.fafa.lilashift.aurora"', self.KEY)
        self.assertIn('"group.com.yifansun.aurora"', self.KEY)
        self.assertIn("static let ownGroups", self.KEY)

    def test_scope_matches_partner_shape_not_names(self):
        self.assertIn("matchesPartnerGroupShape", self.KEY)
        body = function_body(self.KEY, "static var isOurs")
        self.assertIn("isOurs(signedGroups:", body)

    def test_measured_partner_family_is_pinned(self):
        for slot in range(1, 6):
            self.assertIn(f'"group.3f16bf4124bff8d5.{slot}"', self.KEY)
        self.assertIn("static let measuredPartnerFamily", self.KEY)
        # The family classifier the permission overview shares.
        self.assertIn("partnerFamilyPrefix(signedGroups:", self.KEY)

    def test_both_consumers_use_the_same_scope(self):
        self.assertIn("CloudBackupSigningScope.isOurs", CORE)
        self.assertIn("CloudBackupSigningScope.isOurs", VIEW)


class CloudBackupPageTests(unittest.TestCase):
    def test_backups_page_links_cloud_backup(self):
        backups = read("GestaltX/BackupsViews.swift")
        self.assertIn("CloudBackupView()", backups)
        self.assertIn('L("Cloud Backup")', backups)

    def test_honest_copy_is_on_the_page(self):
        for key in (
            "If the key is lost, cloud backups cannot be decrypted",
            "Reinstalling with a different signing identity or Keychain group",
            "Key missing on this device",
            "store it like a password",
        ):
            self.assertIn(key, VIEW)

    def test_page_offers_bind_backup_restore_and_file_route(self):
        for key in ("Bind this device", "Back up now", "Restore",
                    "Export encrypted backup file", "Import backup file",
                    "Export key file", "Import key file", "Automatic backup"):
            self.assertIn(key, VIEW)


class CloudBackupPendingRecoveryTests(unittest.TestCase):
    """The 6.4.10 wedge: a pending intent the server never received must
    not block every later backup. These checks pin the escape route:
    a distinct error, a pending-only clear, both callers continuing to
    a fresh upload, pre-send local failures rolling the intent back,
    and an explicit page action for the stuck state."""

    def test_pending_not_on_server_is_a_distinct_error_with_own_copy(self):
        self.assertIn("case pendingNotOnServer", CORE)
        self.assertIn("case .pendingNotOnServer:", CORE)
        self.assertIn("上次上传没有到达云端，已清除待核实记录，请重新备份。", CORE)
        # The readback-mismatch copy stays reserved for real mismatches.
        self.assertIn("云端备份尚未回读核实。请先保留本机备份，本次未记为成功。", CORE)

    def test_confirm_pending_throws_pending_not_on_server_after_trying_matches(self):
        pending = function_body(CORE, "static func confirm(pending:")
        self.assertIn("throw CloudBackupError.pendingNotOnServer", pending)
        self.assertGreater(pending.index("throw CloudBackupError.pendingNotOnServer"),
                           pending.index("intent.matches(downloaded, token: token)"))
        # Corrupt or foreign pending data still fails as unverified,
        # before the server-list verdict is reached.
        self.assertLess(pending.index("throw CloudBackupError.uploadUnverified"),
                        pending.index("throw CloudBackupError.pendingNotOnServer"))

    def test_clear_pending_removes_only_the_pending_record(self):
        clear = function_body(CORE, "static func clearPending(")
        self.assertIn("removeObject(forKey: pendingUploadKey)", clear)
        self.assertIn("defaults.object(forKey: pendingUploadKey) == nil", clear)
        for marker in ("digestDefaultsKey", "confirmedUploadKey", "confirmedVersionKey"):
            self.assertNotIn(marker, clear)

    def test_back_up_now_clears_pending_not_on_server_and_continues(self):
        body = function_body(CORE, "static func backUpNow(")
        gate = body[body.index("confirm(pending: data"):body.index("await upload(")]
        self.assertIn("catch CloudBackupError.pendingNotOnServer", gate)
        self.assertIn("CloudBackupAuto.clearPending()", gate)
        self.assertLess(gate.index("catch CloudBackupError.pendingNotOnServer"),
                        gate.index("CloudBackupAuto.clearPending()"))

    def test_auto_upload_clears_pending_not_on_server_and_continues(self):
        body = function_body(CORE, "static func uploadIfChanged()")
        gate = body[body.index("confirm(pending: pending"):body.index("await CloudBackupService.upload(")]
        self.assertIn("catch CloudBackupError.pendingNotOnServer", gate)
        self.assertIn("CloudBackupAuto.clearPending()", gate)
        # Clearing falls through to the normal payload/upload flow.
        self.assertIn("buildPayload()", gate)
        self.assertIn("lastFailureReason = CloudBackupError.failureReason(for: error)", gate)

    def test_preflight_local_errors_count_as_definitely_unsent(self):
        unsent = function_body(CORE, "static func definitelyUnsent(")
        self.assertIn("error as? CloudBackupError", unsent)
        for case in (".keyUnavailable", ".bindingChanged", ".notBound", ".invalidPackage"):
            self.assertIn(case, unsent)
        upload = function_body(CORE, "static func upload(envelope:")
        self.assertIn("CloudUploadIntent.definitelyUnsent(error)", upload)
        self.assertIn("CloudUploadIntent.undoUnsent(pending, previous: previous, in: .standard)", upload)

    def test_page_offers_discard_pending_and_back_up_again(self):
        self.assertIn("核对待核实记录", VIEW)
        self.assertIn("presenting: pendingDiscard", VIEW)
        self.assertIn("先核对云端状态", VIEW)
        self.assertIn("discardPendingAndBackUp(expected)", VIEW)
        action = function_body(VIEW, "private func discardPendingAndBackUp(")
        self.assertIn("CloudBackupService.discardPendingAfterServerCheck(", action)


class CloudBackupPendingDiscardHonestyTests(unittest.TestCase):
    """AUDIT-6411 P1-1: the page's manual discard path used to assert
    "not in the cloud" before any server check and cleared the
    pending record outside the upload gate. Pin the repair: server
    check first, clearing only on a proven-absent verdict and only
    inside the gate, and no un-checked absence claim in the dialog."""

    def test_discard_path_checks_the_server_before_clearing(self):
        body = function_body(CORE, "static func discardPendingAfterServerCheck(")
        ordered = ["uploadGate.begin()", "confirm(pending: pending",
                   "catch CloudBackupError.pendingNotOnServer",
                   "CloudBackupAuto.clearPending()",
                   "await upload(envelope:"]
        positions = [body.index(s) for s in ordered]
        self.assertEqual(positions, sorted(positions))
        # A record proven present returns as verified, before any clear.
        self.assertLess(body.index("return .verifiedOnServer(version: prior.version)"),
                        body.index("CloudBackupAuto.clearPending()"))
        self.assertIn("return .discardedAndBackedUp(version: version)", body)

    def test_clearing_rides_the_same_gate_as_back_up_now(self):
        body = function_body(CORE, "static func discardPendingAfterServerCheck(")
        self.assertIn("guard CloudBackupAuto.uploadGate.begin() else { throw CloudBackupError.transferBusy }", body)
        self.assertIn("defer { CloudBackupAuto.uploadGate.end() }", body)
        manual = function_body(CORE, "static func backUpNow(")
        self.assertIn("CloudBackupAuto.uploadGate.begin()", manual)
        # The view no longer clears anything itself, on any path.
        self.assertNotIn("clearPending()", VIEW)

    def test_dialog_never_asserts_absence_before_the_check(self):
        self.assertNotIn("对应的备份在云端不存在", VIEW)
        self.assertNotIn("放弃它不会删除任何云端版本", VIEW)
        self.assertNotIn("does not exist in the cloud. Discarding it", VIEW)
        self.assertIn("云端确实没有这条备份时，才清除待核实记录并重新备份", VIEW)
        self.assertIn("已在云端时只完成核实，不会重复上传", VIEW)
        # Post-check copy is split by the actual outcome.
        self.assertIn("这条备份已在云端，版本", VIEW)
        self.assertIn("未清除记录、未重复上传", VIEW)
        self.assertIn("云端确实没有这条备份，已清除待核实记录并重新备份", VIEW)


class CloudBackupAutoFailureReasonTests(unittest.TestCase):
    """P2-7: the foreground automatic pass used to fold every real
    error into .unconfirmed with no reason attached, so a failed
    automatic backup told the user nothing. Pin the repair: both
    catch sites in uploadIfChanged record the reason in a
    persistent slot modelled on lastAutoBindError, a successful or
    unchanged pass clears it, and the page shows it under the
    automatic-backup row in the same style as the auto-bind error."""

    REASON = "lastFailureReason = CloudBackupError.failureReason(for: error)"

    def test_failure_reason_is_persisted_like_the_auto_bind_error(self):
        self.assertIn("static var lastFailureReason: String?", CORE)
        self.assertIn('UserDefaults.standard.string(forKey: "cloudBackup.lastFailureReason")', CORE)
        self.assertIn('UserDefaults.standard.set(newValue, forKey: "cloudBackup.lastFailureReason")', CORE)
        # Same storage shape as the established auto-bind slot.
        self.assertIn('UserDefaults.standard.string(forKey: "cloudBackup.lastAutoBindError")', CORE)

    def test_both_catches_record_the_failure_reason(self):
        body = function_body(CORE, "static func uploadIfChanged()")
        self.assertEqual(body.count(self.REASON), 2)
        # Non-timeout errors keep the established description: the
        # fallback lives inside the shared mapper, not at the
        # call sites.
        mapper = function_body(CORE, "static func failureReason(for error:")
        self.assertIn("?? error.localizedDescription", mapper)
        # The pending-confirmation catch records before the pass
        # reaches the payload build; the final catch records after
        # the upload attempt. Both still return .unconfirmed.
        pending = body[body.index("CloudBackupService.confirm("):body.index("buildPayload()")]
        self.assertIn(self.REASON, pending)
        self.assertIn("return .unconfirmed", pending)
        final = body[body.index("await CloudBackupService.upload("):]
        self.assertIn(self.REASON, final)
        self.assertIn("return .unconfirmed", final)
        # The pendingNotOnServer escape hatch is not a failure and
        # must not record a reason: it still just clears and falls
        # through.
        escape = body[body.index("catch CloudBackupError.pendingNotOnServer"):body.index("buildPayload()")]
        self.assertNotIn("lastFailureReason", escape.split("} catch {")[0])

    def test_success_and_unchanged_clear_the_failure_reason(self):
        body = function_body(CORE, "static func uploadIfChanged()")
        unchanged = body[body.index("guard digest !="):body.index("return .unchanged")]
        self.assertIn("lastFailureReason = nil", unchanged)
        uploaded = body[body.index("await CloudBackupService.upload("):body.index("return .uploaded(version)")]
        self.assertIn("lastFailureReason = nil", uploaded)

    def test_page_shows_the_failure_reason_under_automatic_backup(self):
        self.assertIn("if let failureReason = CloudBackupAuto.lastFailureReason", VIEW)
        shown = VIEW[VIEW.index("if let failureReason = CloudBackupAuto.lastFailureReason"):]
        shown = shown[:shown.index("}")]
        self.assertIn('Label(failureReason, systemImage: "exclamationmark.triangle")', shown)
        self.assertIn("LilaColors.warning", shown)
        # The display sits below the automatic-backup toggle, in
        # the bound-device section that owns that row.
        self.assertLess(VIEW.index('Toggle(L("Automatic backup")'),
                        VIEW.index("if let failureReason = CloudBackupAuto.lastFailureReason"))


class CloudBackupReceiptPendingRecoveryTests(unittest.TestCase):
    """ROUND1 B1: a pending *receipt* whose version has vanished from
    the server wedged all three backup entrances, because
    confirm(_ receipt:) folded every failure into uploadUnverified
    and never produced the pendingNotOnServer verdict the clearing
    paths wait for. Pin the repair: on a failed readback the receipt
    path consults the server list first, throws pendingNotOnServer
    only when no listed row matches the receipt, and keeps
    uploadUnverified whenever the list check itself cannot prove
    absence."""

    def test_receipt_readback_failure_checks_the_list_before_the_verdict(self):
        check = function_body(CORE, "static func confirm(_ receipt:")
        ordered = ["try await download(version: receipt.version, expectedToken: token)",
                   "versions = try await list()",
                   "receipt.matchesListedVersion($0, token: token)",
                   "throw CloudBackupError.pendingNotOnServer"]
        positions = [check.index(s) for s in ordered]
        self.assertEqual(positions, sorted(positions))
        # A listed match keeps the unverified verdict, and that guard
        # is decided before the not-on-server throw.
        guard = check.index("guard !versions.contains(where:")
        self.assertLess(guard, check.index("throw CloudBackupError.pendingNotOnServer"))
        self.assertIn("throw CloudBackupError.uploadUnverified",
                      check[guard:check.index("throw CloudBackupError.pendingNotOnServer")])

    def test_failed_list_check_is_never_treated_as_absence(self):
        check = function_body(CORE, "static func confirm(_ receipt:")
        failed = check[check.index("versions = try await list()"):
                       check.index("guard !versions.contains(where:")]
        self.assertIn("throw CloudBackupError.uploadUnverified", failed)
        self.assertNotIn("pendingNotOnServer", failed)

    def test_downloaded_but_mismatched_receipt_stays_unverified(self):
        check = function_body(CORE, "static func confirm(_ receipt:")
        proof = check[check.index("try receipt.confirm(remote, token: token, key: key"):]
        self.assertIn("throw CloudBackupError.uploadUnverified", proof)
        self.assertNotIn("pendingNotOnServer", proof)

    def test_listed_match_uses_the_intent_match_fields(self):
        listed = function_body(CORE, "func matchesListedVersion(")
        for field in ("row.version == version", "row.size == intent.size",
                      "row.belongs(to: token)", "row.sha256",
                      "intent.envelopeDigest"):
            self.assertIn(field, listed)

    def test_pending_entry_still_routes_receipts_through_the_repaired_path(self):
        pending = function_body(CORE, "static func confirm(pending:")
        self.assertLess(pending.index("decode(CloudUploadReceipt.self, from: pending)"),
                        pending.index("decode(CloudUploadIntent.self, from: pending)"))
        self.assertIn("try await confirm(prior, token: token, key: key)", pending)


class CloudBackupListTimeoutRetryTests(unittest.TestCase):
    """A stalled pre-flight list must not kill a backup: the list
    GET is idempotent, so one transport timeout earns exactly one
    retry inside the shared list() entry — never at call sites,
    and never for the upload POST, which stays readback-confirmed.
    A timeout that still surfaces is presented as an unconfirmed
    result in the feature's own copy, not as a lost backup."""

    def test_list_retries_once_on_timeout_inside_the_shared_entry(self):
        body = function_body(CORE, "static func list()")
        self.assertIn("catch let transport as URLError where transport.code == .timedOut", body)
        # Exactly two attempts: the first try and the single retry.
        self.assertEqual(body.count("try await listOnce()"), 2)
        # The retry waits briefly instead of hammering the stalled path.
        first = body.index("try await listOnce()")
        second = body.index("try await listOnce()", first + 1)
        self.assertIn("Task.sleep", body[first:second])
        # The real request still lives in the single-attempt helper.
        once = function_body(CORE, "private static func listOnce()")
        self.assertIn('send("api/cloud-backup/list", method: "GET"', once)
        self.assertNotIn("timedOut", once)

    def test_no_list_call_site_grows_its_own_retry(self):
        # Callers keep calling plain list(); the retry is not
        # scattered across the manual flow, the automatic pass or
        # the confirmation paths.
        for signature in ("static func backUpNow(", "static func uploadIfChanged()",
                          "static func confirm(pending:", "static func confirm(_ receipt:"):
            self.assertNotIn("listOnce", function_body(CORE, signature))

    def test_upload_post_is_never_retried(self):
        upload = function_body(CORE, "static func upload(envelope:")
        self.assertEqual(upload.count('send("api/cloud-backup/upload"'), 1)
        self.assertNotIn("timedOut", upload)
        self.assertNotIn("Task.sleep", upload)
        # The transport itself sends once per call, for every method.
        send = function_body(CORE, "private static func send(url:")
        self.assertEqual(send.count("URLSession.shared.data(for:"), 1)
        self.assertNotIn("Task.sleep", send)

    def test_timeout_maps_to_unconfirmed_copy_not_raw_url_error(self):
        mapper = function_body(CORE, "static func failureReason(for error:")
        self.assertIn("error as? URLError", mapper)
        self.assertIn("transport.code == .timedOut", mapper)
        self.assertIn("网络响应慢，本次结果未确认，请稍后刷新查看。", mapper)
        self.assertIn("this result is unconfirmed", mapper)
        # Real failures keep their own descriptions via the fallback.
        self.assertIn("(error as? LocalizedError)?.errorDescription ?? error.localizedDescription",
                      mapper)

    def test_page_and_auto_pass_present_the_mapped_reason(self):
        run = function_body(VIEW, "private func run(")
        self.assertIn("message = CloudBackupError.failureReason(for: error)", run)
        auto = function_body(CORE, "static func uploadIfChanged()")
        self.assertEqual(auto.count("lastFailureReason = CloudBackupError.failureReason(for: error)"), 2)
        # The raw two-step expression no longer writes the slot.
        self.assertNotIn("lastFailureReason = (error as? LocalizedError)?.errorDescription", CORE)


if __name__ == "__main__":
    unittest.main()
