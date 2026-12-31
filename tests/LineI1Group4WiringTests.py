# SPDX-License-Identifier: GPL-3.0-only
"""Line I1 group 4 (T-09/T-07/2-33/T-10/2-43/2-46/2-42) wiring."""

import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
GX = ROOT / "LilaShift"


def read(name):
    return (GX / name).read_text(encoding="utf-8")


class LineI1Group4WiringTests(unittest.TestCase):
    def test_t09_four_formats_and_shared_domain_tables(self):
        src = read("ProxyRuleGenerator.swift")
        for token in ["case quantumultX", "case loonPlugin",
                      "buildQuantumultXContent", "buildLoonPluginContent",
                      "static let directDomains", "static let policyDomains",
                      "LilaShift-AppleIntelligence-CN.conf",
                      "LilaShift-AppleIntelligence-CN.plugin"]:
            self.assertIn(token, src)

    def test_t09_inject_has_backup_write_readback(self):
        src = read("ProxyRuleInjector.swift")
        for token in ["subpaths(for:", "inject(content: String, format: ProxyRuleFormat",
                      ".bak", "Read-back verification of the injected file failed"]:
            self.assertIn(token, src)

    def test_t07_three_channels_and_honest_unknowns(self):
        src = read("AITriChannelDiagnostics.swift")
        for token in ["AITriChannelID", "case baseline, network, runtime",
                      "primaryBlocker",
                      "case pass, warn, fail, unknown", "AITriChannelDiagnosticsView",
                      "probeTLS"]:
            self.assertIn(token, src)

    def test_233_report_parser(self):
        src = read("AIReportImport.swift")
        for token in ["modelRequests", "privateCloudComputeRequests",
                      "reportedCountryCode", "isPCC", "32 * 1024 * 1024"]:
            self.assertIn(token, src)

    def test_t10_dedup_by_inode_and_flat_names(self):
        src = read("VoiceMemoDedupExport.swift")
        for token in ["st_dev", "st_ino", "flatFileName", "duplicatesSkipped",
                      "VoiceMemoExport-"]:
            self.assertIn(token, src)

    def test_243_model_check_reuses_probe(self):
        src = read("VoiceMemoAICheck.swift")
        for token in ["ModelCacheProbe.probe()", "personalTranslator",
                      "audioIntelligence", "VoiceMemoAICheckView"]:
            self.assertIn(token, src)

    def test_246_three_sources(self):
        src = read("MGThreeSourceProbe.swift")
        for token in ["factoryValue", "currentValue", "liveValue",
                      "LayoutResolver.resolve", "MGThreeSourceProbeView",
                      "freeRow"]:
            self.assertIn(token, src)

    def test_242_hub_aggregates_existing_parts(self):
        src = read("AppGroupHub.swift")
        for token in ["AppGroupDiscovery.scanSharedGroups()",
                      "ProxyRulesView()", "AppGroupBrowserView()",
                      "SafariBookmarks.read", "SafariBookmarksExport.html"]:
            self.assertIn(token, src)

    def test_entries_wired_in_content_view_and_memo_page(self):
        content = read("ContentView.swift")
        self.assertIn("AITriChannelDiagnosticsView()", content)
        self.assertIn("MGThreeSourceProbeView()", content)
        self.assertIn("AppGroupHubView()", content)
        memo = read("LowPortViews.swift")
        self.assertIn("VoiceMemoAICheckView()", memo)
        self.assertIn("VoiceMemoDedupExport.exportAll", memo)


if __name__ == "__main__":
    unittest.main()
