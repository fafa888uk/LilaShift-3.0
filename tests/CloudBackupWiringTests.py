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

    def test_restore_decrypts_before_applying(self):
        body = function_body(CORE, "static func restore(version:")
        self.assertLess(body.index("try verifyBinding("), body.index("await download("))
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


class CloudBackupAutoTests(unittest.TestCase):
    def test_auto_backup_rides_foreground_coordinator(self):
        coordinator = read("GestaltX/ForegroundChecksCoordinator.swift")
        self.assertIn("CloudBackupAuto.uploadIfChanged()", coordinator)

    def test_auto_backup_defaults_on_and_digest_gated(self):
        self.assertIn('as? Bool ?? true', CORE)
        body = function_body(CORE, "static func uploadIfChanged()")
        self.assertIn("contentDigest", body)
        self.assertIn("guard isEnabled, !Task.isCancelled, let binding = CloudBackupKeyStore.loadToken()", body)
        self.assertIn("CloudBackupKeyStore.loadKey()", body)
        self.assertIn("uploadGate.begin()", body)
        self.assertIn("defer { uploadGate.end() }", body)
        self.assertIn("existing.isEmpty", body)
        recheck = "CloudBackupKeyStore.loadToken()?.token == binding.token"
        upload = body.index("await CloudBackupService.upload")
        self.assertLess(body.index(recheck), upload)
        self.assertGreater(body.rindex(recheck), upload)
        self.assertGreater(body.index("set(digest"), body.rindex(recheck))

    def test_changes_of_binding_or_key_abort_manual_transfers(self):
        for name, step in [("backUpNow(", "await upload("), ("restore(version:", "await CloudBackupPackage.apply(")]:
            body = function_body(CORE, "static func " + name)
            self.assertLess(body.index("let binding = CloudBackupKeyStore.loadToken()"), body.index(step))
            self.assertLess(body.index("CloudBackupKeyStore.loadToken()?.token == binding.token"), body.index(step))
            self.assertLess(body.index("CloudBackupKeyStore.loadKey() == key"), body.index(step))

    def test_key_export_never_silently_creates_a_new_identity(self):
        export = function_body(VIEW, "private func exportKey()")
        self.assertNotIn("ensureKey()", export)
        self.assertIn("completeFileProtection", export)
        self.assertIn("UUID().uuidString", export)
        self.assertIn("onDisappear { discardExports() }", VIEW)

    def test_confirmed_binding_is_rechecked_before_requests_and_on_reply(self):
        request = function_body(CORE, "private static func send(url:")
        wire = request.index("await URLSession.shared.data")
        self.assertLess(request.index("try verifyBinding("), wire)
        self.assertGreater(request.rindex("try verifyBinding("), wire)
        self.assertIn("scoped.bindingID = requested", function_body(CORE, "static func list()"))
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
        self.assertIn(".completeFileProtection", function_body(VIEW, "static func export()"))
        self.assertIn("CloudBackupFileIO.read(file)", VIEW)
        self.assertIn("presenting: pendingFileRestore", VIEW)
        self.assertIn("CloudBackupPackage.maxPayloadBytes * 2", VIEW)

    def test_reinstall_restore_offer_requires_empty_library(self):
        body = function_body(CORE, "static func availableRestore()")
        self.assertIn("records.isEmpty", body)
        root = read("GestaltX/AuroraRootView.swift")
        self.assertIn("CloudBackupAuto.availableRestore()", root)


class CloudBackupPageTests(unittest.TestCase):
    def test_backups_page_links_cloud_backup(self):
        backups = read("GestaltX/BackupsViews.swift")
        self.assertIn("CloudBackupView()", backups)
        self.assertIn('L("Cloud Backup")', backups)

    def test_honest_copy_is_on_the_page(self):
        for key in (
            "If the key is lost, cloud backups cannot be decrypted",
            "Official install (dedicated ID): full support.",
            "Key missing on this device",
            "store it like a password",
        ):
            self.assertIn(key, VIEW)

    def test_page_offers_bind_backup_restore_and_file_route(self):
        for key in ("Bind this device", "Back up now", "Restore",
                    "Export encrypted backup file", "Import backup file",
                    "Export key file", "Import key file", "Automatic backup"):
            self.assertIn(key, VIEW)


if __name__ == "__main__":
    unittest.main()
