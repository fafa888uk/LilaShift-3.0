# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the node/rule full-compatibility pass.

The Swift behaviour tests live in NetworkHubCore/Tests and need
Xcode; these checks run anywhere and pin the facts a merge could
silently drop: the unrecognizedParameter blanket refusal is gone,
the Korea-node root cause (Clash `udp: false`) maps to the sing-box
TCP-only network restriction, SSH reaches both the converter and
the core registry, rule import is decoupled from the selected node,
and the factory-default rules plus the bundled China GEOIP feed are
in the package.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def swift_sources():
    for base in (ROOT / "NetworkHubCore" / "Sources", ROOT / "GestaltX"):
        yield from base.rglob("*.swift")


class NodeRuleCompatTests(unittest.TestCase):
    def test_unrecognized_parameter_is_gone_everywhere(self):
        offenders = [str(p) for p in swift_sources()
                     if "unrecognizedParameter" in p.read_text(encoding="utf-8")]
        self.assertEqual(offenders, [])

    def test_named_refusals_are_the_only_protocol_refusals(self):
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        for marker in ['unsupportedProtocol("NaiveProxy")', 'unsupportedProtocol("SSR',
                       'unsupportedProtocol("Hysteria v1")', "unsupportedTransport",
                       "unsupportedEncryption"]:
            self.assertIn(marker, source)

    def test_korea_root_cause_udp_false_maps_to_tcp_only(self):
        source = read("NetworkHubCore/Sources/NetworkHubCore/TunnelImportedOutbounds.swift")
        self.assertIn('clashFlag("udp", fields: &fields) == false', source)
        self.assertIn('if udpDisabled { result["network"] = "tcp" }', source)

    def test_leftover_fields_no_longer_throw(self):
        # The old converter ended both paths by throwing on any field
        # it had not consumed. The tolerant converter's unknown-type
        # and unknown-field endpoints are named errors / warnings.
        imported = read("NetworkHubCore/Sources/NetworkHubCore/TunnelImportedOutbounds.swift")
        self.assertIn("default:\n            throw HubTunnelConfigurationError.unsupportedProtocol(type)",
                      imported)
        self.assertIn('case "naive":', imported)
        config = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn("conversionWarnings(for:)", config + read(
            "NetworkHubCore/Sources/NetworkHubCore/HubConversionWarnings.swift"))

    def test_conversion_warnings_exist_and_are_wired(self):
        warnings = read("NetworkHubCore/Sources/NetworkHubCore/HubConversionWarnings.swift")
        self.assertIn("conversionWarnings(for node: HubNode)", warnings)
        nodes_view = read("GestaltX/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn("conversionWarnings(for: node)", nodes_view)
        model = read("GestaltX/NetworkHub/NetworkHubModel.swift")
        self.assertIn("conversionWarnings(for: $0)", model)

    def test_ssh_reaches_converter_and_core(self):
        registry = read("NetworkHubTunnelCore/registry.go")
        self.assertIn("sing-box/protocol/ssh", registry)
        self.assertIn("ssh.RegisterOutbound(output)", registry)
        config = read("NetworkHubCore/Sources/NetworkHubCore/TunnelConfiguration.swift")
        self.assertIn('"ssh"', config)
        imported = read("NetworkHubCore/Sources/NetworkHubCore/TunnelImportedOutbounds.swift")
        self.assertIn('case "ssh":', imported)

    def test_rule_import_is_decoupled_from_selected_node(self):
        view = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        start = view.index("private func importRules(from text: String)")
        end = view.index("private func applyImport", start)
        body = view[start:end]
        self.assertIn("node: nil", body)
        self.assertNotIn("node: selectedNode", body)
        # The node's own issue is reported separately, after applying.
        apply_body = view[end:view.index("private func importSummary", end)]
        self.assertIn("conversionIssue(for: node, origin: model.library.origin(of: node))", apply_body)

    def test_rule_importer_covers_formats_and_types(self):
        importer = read("NetworkHubCore/Sources/NetworkHubCore/RuleConfigImport.swift")
        for marker in ["filter_local", "quantumultX", "singBoxJSON", "DOMAIN-WILDCARD",
                       "SRC-IP-CIDR", "DEST-PORT", "IP-PRIVATE", "skippedDetails",
                       "ignoredSections"]:
            self.assertIn(marker, importer)
        self.assertIn("IP-ASN", importer)
        feed = read("NetworkHubCore/Sources/NetworkHubCore/TunnelRuleFeed.swift")
        self.assertIn("init(name: String, payload data: Data)", feed)
        requests = read("GestaltX/NetworkHub/NetworkHubRequests.swift")
        self.assertIn("HubTunnelRuleFeed(name: name, payload: data)", requests)

    def test_bundled_default_rules_and_cn_feed(self):
        defaults = read("NetworkHubCore/Sources/NetworkHubCore/HubDefaultRules.swift")
        self.assertIn("GEOIP, cn, DIRECT", defaults)
        self.assertTrue(defaults.rstrip().endswith("}"))
        self.assertIn("ruleCount = 1651", defaults)
        rules_text = defaults.split('"""', 2)[1]
        lines = [line for line in rules_text.splitlines() if line.strip()]
        self.assertEqual(len(lines), 1651)
        self.assertEqual(lines[-1], "FINAL, PROXY")
        self.assertNotIn("IP-ASN", rules_text)
        feed = read("NetworkHubCore/Sources/NetworkHubCore/HubBundledCNFeed.swift")
        self.assertIn("HubBundledRuleFeeds", feed)
        self.assertIn("import Foundation", feed)
        self.assertIn('bundledName: "cn"', feed)
        view = read("GestaltX/NetworkHub/NetworkHubTunnelView.swift")
        self.assertIn("HubDefaultRules.rulesText", view)
        self.assertIn("HubBundledRuleFeeds.feed(named: name)", view)

    def test_conversion_report_is_filed(self):
        report = read("docs/default-rules-v4-conversion.md")
        self.assertIn("1666", report)
        self.assertIn("1651", report)
        self.assertIn("IP-ASN", report)


if __name__ == "__main__":
    unittest.main()
