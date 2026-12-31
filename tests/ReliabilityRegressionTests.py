# SPDX-License-Identifier: GPL-3.0-only
"""Portable contracts only; packet flow, signing and UI still need iOS tests."""
import re
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return (ROOT / name).read_text(encoding="utf-8")


APP = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
EXT = read("NetworkHubPacketTunnel/PacketTunnelProvider.swift")
CORE = "NetworkHubCore/Sources/NetworkHubCore/"


class ReliabilityTests(unittest.TestCase):
    def test_tunnel_limits_align_before_switch(self):
        transport = read(CORE + "TunnelTransport.swift")
        go = read("NetworkHubTunnelCore/core.go")
        for key, sources in [("generatedByteLimit", [transport, EXT]), ("maxConfigBytes", [go])]:
            for source in sources:
                self.assertRegex(source, key + r" = 4 \* 1024 \* 1024\b")
        inline = r"inlineByteLimit = ([0-9_]+)"
        self.assertEqual(re.search(inline, transport)[1], re.search(inline, EXT)[1])
        self.assertLess(APP.index("SharedTunnelConfiguration.publish("), APP.index("existing.connection.stopVPNTunnel()"))
        self.assertIn("let builder = Task.detached", APP)

    def test_watchdog_decisions_have_a_single_owner(self):
        self.assertIn("monitor.start(queue: control)", EXT)
        self.assertIn("control: self.lifecycle", EXT)
        self.assertIn("self.probeID == id", EXT)
        wake = EXT.split("func resumeFromWake()", 1)[1].split("func restartCore()", 1)[0]
        self.assertIn("schedulePathCheck()", wake)
        self.assertNotIn("networkChanged()", wake)
        self.assertIn("metrics.proxyDownload > lastProxyDownload", EXT)
        self.assertIn("TunnelRecovery.swift", read("GestaltX.xcodeproj/project.pbxproj"))
        self.assertNotIn("DispatchSemaphore", EXT)
        self.assertNotIn("NEVPNStatusDidChange", read("GestaltX/NetworkHub/NetworkHubView.swift"))

    def test_no_silent_rearm_after_a_stop(self):
        stop = APP.split("func stop() {", 1)[1].split("func readTraffic()", 1)[0]
        self.assertLess(stop.index("recordConnectionIntent(wanted: false)"), stop.index("await arming?.value"))
        self.assertLess(stop.index("await arming?.value"), stop.index("manager.connection.stopVPNTunnel()"))
        self.assertIn("let keepSharedFile = activeOrigin == .networkHub", stop)
        self.assertIn("if !keepSharedFile && !SharedTunnelConfiguration.clear()", stop)
        self.assertIn("self.loadConnectionIntent() == intent", APP)
        self.assertIn("Self.restoredProfileGeneration(from: manager) == generation", APP)

    def test_loopback_never_overwrites_a_daily_profile(self):
        location = read("GestaltX/DVTPort/UI/DVTLocationViewModel.swift")
        body = location.split("func startBuiltInLoopback()", 1)[1].split("func startPairing", 1)[0]
        self.assertLess(body.index("guard !proxies.contains"), body.index("saveToPreferences()"))
        self.assertIn("HubVPNProfiles.isLoopback($0)", body)
        self.assertIn("!isLoopback($0)", APP)
        self.assertIn("self.loopbackID == id", EXT)
        self.assertIn("self.loopbackID = nil", EXT)
        self.assertIn("await checkVPN()", body)

    def test_device_reader_coalesces_but_does_not_fake_refresh(self):
        model = read("GestaltX/DeviceDiagnostics.swift")
        view = read("GestaltX/DeviceDiagnosticsViews.swift")
        self.assertIn("if let pending { return await pending.value }", model)
        self.assertIn("recent.bounds == screen?.bounds", model)
        self.assertLess(view.index("recentReport(for: screen)"), view.index("await DeviceDiagnosticsReader.read(screen: screen)"))
        self.assertIn("guard !Task.isCancelled, id == refreshID", view)
        self.assertIn("systemUptime - started", view)
        self.assertIn("if let liveFactsJob", read("GestaltX/GestaltManager.swift"))

    def test_bulk_restore_requires_current_index_and_local_original_with_digest(self):
        view = read("GestaltX/OneClickRestore.swift")
        manager = read("GestaltX/GestaltManager.swift")
        original = manager.split("var deviceRestoreOriginal:", 1)[1].split("func restoreBlocker", 1)[0]
        self.assertIn("GestaltFileStore.vaultSource(in: backups, installation: installationID)", original)
        self.assertIn("record.sha256 != nil", original)
        scan = view.split("private func scan() async", 1)[1].split("private func runItem", 1)[0]
        self.assertLess(scan.index("mgRecord = nil"), scan.index("let indexReady = await manager.refreshBackupIndex()"))
        self.assertRegex(scan, r"if indexReady \{\s*mgRecord = manager.deviceRestoreOriginal")
        self.assertIn("if !indexReady", scan)
        self.assertIn("manager.restoreBlocker(record)", view)

    def test_wifi_permission_and_refresh_are_isolated_from_network_passwords(self):
        view = read("GestaltX/WiFiSharingView.swift")
        self.assertIn("import Combine", view)
        self.assertIn("NEHotspotNetwork.fetchCurrent", view)
        self.assertIn("if grant != false", view)
        self.assertIn("request == lookup", view)
        self.assertIn("draft.use(result, replacing: false)", view)
        self.assertIn("draft.payload?.utf8.elementsEqual(value.utf8)", view)
        self.assertNotIn("UserDefaults", view)
        self.assertNotIn("UIPasteboard", view)

    def test_import_keeps_errors_and_validates_structure(self):
        archive = read("GestaltX/Signing/SigningArchive.swift")
        worker = read("GestaltX/Signing/SigningWorker.swift")
        self.assertIn("try IPAAuditMachOParser.validateForImport", archive)
        self.assertIn("error is IPAAuditError", worker)
        self.assertIn("case let issue as IPAAuditError:", read("GestaltX/Signing/SigningCenter.swift"))
        self.assertNotIn("Array(ids.prefix(", worker)
        self.assertIn("overview.renewalIDs.map", worker)
        self.assertIn("OTAPackageVariant.installed(componentIDs: components)", worker)

    def test_rule_preview_and_undo_do_not_overwrite_stale_edits(self):
        self.assertIn("guard pending.original == rules", APP)
        self.assertIn("guard ruleJobID == job, !Task.isCancelled", APP)
        self.assertRegex(APP, r"if rules != value \{\s+previousRules = nil\s+rules = value")
        self.assertIn("HubRuleFilePicker", read("GestaltX/NetworkHub/NetworkHubImportView.swift"))

    def test_nodes_import_the_exact_bytes_from_one_bounded_read(self):
        view = read("GestaltX/NetworkHub/NetworkHubImportView.swift")
        inspect = view.split("private func inspectFile(", 1)[1].split("private func readPhoto", 1)[0]
        self.assertEqual(inspect.count("NetworkHubVault.read("), 1)
        self.assertNotIn("try? NetworkHubVault", inspect)
        self.assertIn("HubRuleConfigImporter.decodeFile(raw)", inspect)
        self.assertIn("importFile(url, inspected: data)", inspect)
        self.assertIn("fileInspection == token", inspect)
        model = read("GestaltX/NetworkHub/NetworkHubModel.swift")
        self.assertIn("try await Self.parseSubscription { inspected }", model)

    def test_cloud_restoration_checks_before_mutation(self):
        cloud = read("GestaltX/CloudBackup.swift")
        apply = cloud.split("static func apply(_ zipData: Data)", 1)[1]
        for validation in ("try verifiedManifest(in: files)", "shared.preview(data)", "decode(R2IdentityBackup.self"):
            self.assertLess(apply.index(validation), apply.index("installCloudBackupLibraryFiles"))
        self.assertIn("files[entry.path] == nil", cloud)
        self.assertIn("remaining -= chunk.count", cloud)
        self.assertIn("guard existing.isEmpty else { throw CloudBackupError.keyUnavailable }", cloud)
        revoke = cloud.split("static func revoke(expectedBindingID:", 1)[1].split("static func backUpNow(", 1)[0]
        self.assertLess(revoke.index("confirmedToken(expectedBindingID, currentToken:"),
                        revoke.index("CloudBackupKeyStore.clearToken(matching: token)"))
        clear = cloud.split("static func clearToken(matching expected:", 1)[1].split("\n    }", 1)[0]
        checks = ["lock.lock()", "read(account: tokenAccount", "record.token == expected",
                  "remove(account: tokenAccount", "CloudBackupAuto.clearEvidence()"]
        offsets = [clear.index(s) for s in checks]
        self.assertEqual(offsets, sorted(offsets))
        self.assertIn("throw CloudBackupError.unbindPending", cloud)

    def test_partial_results_are_not_success(self):
        env = read("GestaltX/NetworkEnvironmentCheck.swift")
        self.assertIn('report.isComplete ? "\\(report.riskScore)" : "—"', env)
        # The in-app Siri model endpoint check was removed by
        # product decision (2027-01-01): its view and catalog entry
        # stay gone, so a stale surface cannot report a partial
        # relay check as a success ever again.
        self.assertFalse((ROOT / "GestaltX/SiriLLMView.swift").exists())
        self.assertNotIn("page.siriLLM", read("GestaltX/FeatureCatalog.swift"))
