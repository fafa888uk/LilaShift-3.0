#!/usr/bin/env python3
"""6.4.13 full-audit round, cloud backup + OTA handoff (round 2).

Pins:
1. Every user-facing cloud failure slot goes through
   CloudBackupError.failureReason (the timeout-aware mapping):
   the auto-bind slot, the root restore alert and the backup
   page's file export/read catches.
2. Cancellation is never folded into uploadUnverified: the
   upload POST catch and the receipt-confirm list catch pass
   CancellationError / URLError.cancelled through untouched.
3. The version list gets a 30-second timeout (send() takes a
   timeout parameter; only listOnce uses the shorter value),
   so the single retry resolves inside about a minute.
4. A cancelled automatic pass writes no lastFailureReason.
5. On the OTA handoff path (no strip source), a protected
   extension is reported as "cannot be imported through the
   update channel", not with the plain-import strip next step.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLOUD = (ROOT / "GestaltX/CloudBackup.swift").read_text(encoding="utf-8")
VIEW = (ROOT / "GestaltX/CloudBackupView.swift").read_text(encoding="utf-8")
ROOTVIEW = (ROOT / "GestaltX/AuroraRootView.swift").read_text(encoding="utf-8")
CENTER = (ROOT / "GestaltX/Signing/SigningCenter.swift").read_text(encoding="utf-8")


def body_of(source: str, start_marker: str, end_marker: str) -> str:
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class FailureReasonCoverageTests(unittest.TestCase):
    def test_auto_bind_slot_uses_failure_reason(self):
        body = body_of(CLOUD, "try await CloudBackupService.autoBind",
                       "guard let binding = CloudBackupKeyStore.loadToken()")
        self.assertIn("lastAutoBindError = CloudBackupError.failureReason(for: error)", body)

    def test_root_restore_alert_uses_failure_reason(self):
        self.assertIn("cloudRestoreResult = CloudBackupError.failureReason(for: error)", ROOTVIEW)

    def test_backup_page_catches_use_failure_reason(self):
        self.assertGreaterEqual(
            VIEW.count("message = CloudBackupError.failureReason(for: error)"), 3)


class CancellationPassthroughTests(unittest.TestCase):
    def test_upload_post_catch_passes_cancellation(self):
        body = body_of(CLOUD, "static func upload(envelope:", "guard UserDefaults")
        self.assertIn("if error is CancellationError { throw error }", body)
        self.assertIn("transport.code == .cancelled { throw error }", body)
        self.assertLess(body.index("if error is CancellationError"),
                        body.index("throw CloudBackupError.uploadUnverified"))

    def test_confirm_list_catch_passes_cancellation(self):
        body = body_of(CLOUD, "versions = try await list()",
                       "guard !versions.contains")
        self.assertIn("if error is CancellationError { throw error }", body)


class ListTimeoutTests(unittest.TestCase):
    def test_send_takes_timeout_and_list_uses_30(self):
        self.assertIn("timeout: TimeInterval = 60", CLOUD)
        self.assertIn("request.timeoutInterval = timeout", CLOUD)
        body = body_of(CLOUD, "private static func listOnce",
                       "static func upload(envelope:")
        self.assertIn('send("api/cloud-backup/list", method: "GET", expectedToken: token, timeout: 30)', body)


class CancelledPassTests(unittest.TestCase):
    def test_no_failure_reason_written_when_cancelled(self):
        self.assertEqual(CLOUD.count("if !Task.isCancelled {\n"), 2)
        self.assertEqual(
            CLOUD.count("lastFailureReason = CloudBackupError.failureReason(for: error)"), 2)


class HandoffProtectedCopyTests(unittest.TestCase):
    def test_ota_path_names_channel_limit(self):
        body = body_of(CENTER, "private func runImport", "func renewSignedApp")
        self.assertIn("protectedStripSource == nil", body)
        self.assertIn("更新包包含受保护扩展，无法通过更新通道导入", body)


if __name__ == "__main__":
    unittest.main()
