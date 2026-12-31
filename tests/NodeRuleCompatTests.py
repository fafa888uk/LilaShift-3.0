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
    for base in (ROOT / "NetworkHubCore" / "Sources", ROOT / "GestaltX", ROOT / "LilaShift"):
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
        self.assertIn("ruleCount = 1667", defaults)
        rules_text = defaults.split('"""', 2)[1]
        lines = [line for line in rules_text.splitlines() if line.strip()]
        self.assertEqual(len(lines), 1667)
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
        self.assertIn("1680", report)
        self.assertIn("1667", report)
        self.assertIn("IP-ASN", report)

    def test_siri_coexistence_rules_precede_apple_catchalls(self):
        # The China Siri voice gateway must go DIRECT with a real IP
        # and the PCC relay set PROXY, all BEFORE the apple.com /
        # icloud.com suffix catch-alls — otherwise the gateway is
        # proxied and Siri fails on device while every other app
        # works (customer report 2026-12-24). In the source config
        # this protection lived in [General] skip-proxy /
        # always-real-ip, which the conversion does not bundle, so
        # the rule-form equivalents must be present here.
        defaults = read("NetworkHubCore/Sources/NetworkHubCore/HubDefaultRules.swift")
        rules_text = defaults.split('"""', 2)[1]
        for line in [
            "DOMAIN-SUFFIX, guzzoni.apple.com, DIRECT",
            "DOMAIN-SUFFIX, siri.apple.com, DIRECT",
            "DOMAIN, dejavu.apple.com, DIRECT",
            "DOMAIN, sequoia.apple.com, DIRECT",
            "DOMAIN-SUFFIX, smoot.apple.com, DIRECT",
            "DOMAIN, gspe1-ssl.ls.apple.com, PROXY",
            "DOMAIN-SUFFIX, issuer.apple.com, PROXY",
            "DOMAIN-SUFFIX, ropes.apple.com, PROXY",
            "DOMAIN, mask-api.icloud.com, PROXY",
            "DOMAIN, mask.icloud.com, PROXY",
            "DOMAIN, mask-h2.icloud.com, PROXY",
            "DOMAIN-SUFFIX, app.apple.com, PROXY",
            "DOMAIN-SUFFIX, apple-relay.apple.com, PROXY",
            "DOMAIN-SUFFIX, apple-relay.akamaized.net, PROXY",
        ]:
            self.assertIn(line, rules_text)
        gateway = rules_text.index("DOMAIN-SUFFIX, guzzoni.apple.com, DIRECT")
        catchall = rules_text.index("DOMAIN-SUFFIX, apple.com, PROXY")
        self.assertLess(gateway, catchall,
                        "guzzoni must be pinned DIRECT before the apple.com catch-all")

    def test_singbox_json_logical_lines_reach_the_pipeline(self):
        # Codemagic build #29 (first real XCTest run) failed
        # testSingBoxJSONRouteRulesConvert: the sing-box JSON
        # extractor emits logical rules in the stored token form
        # (`AND, TYPE=value;…, POLICY`), but convertLogical only
        # accepted the parenthesized user-config form, so extracted
        # AND/OR lines were dropped as invalid and their GEOIP feed
        # references were lost. The converter now accepts both
        # shapes and validates tokens through the same sub-rule path.
        importer = read("NetworkHubCore/Sources/NetworkHubCore/RuleConfigImport.swift")
        self.assertIn("convertLogicalTokenForm", importer)
        self.assertIn("jsonLogicalLines", importer)
        self.assertIn("referenceNames: references", importer)

    def test_share_link_export_keeps_base64_padding_raw(self):
        # The same run failed testShareLinkExport: URLComponents'
        # queryItems setter percent-encodes "=" in values, so an
        # exported Reality link carried `pbk=…%3D` instead of the
        # standard raw `pbk=…=`. HubShareLink now builds the query
        # with percentEncodedQuery and "=" kept raw.
        share = read("NetworkHubCore/Sources/NetworkHubCore/HubShareLink.swift")
        self.assertIn("components.percentEncodedQuery", share)
        self.assertNotIn("components.queryItems = query.map", share)

    def test_udp_false_and_unknown_fields_are_not_errors(self):
        # The same run failed
        # testMihomoRealityVisionPreservesConnectionFields, whose
        # last two assertions still expected the pre-compatibility
        # throws for `udp: false` and an unknown leftover field.
        # Both are 定版 tolerance cases (udp:false -> network "tcp";
        # leftovers surface via conversion warnings), so the Swift
        # test now asserts the converted results instead.
        tests = read("NetworkHubCore/Tests/NetworkHubCoreTests/TunnelConfigurationTests.swift")
        self.assertNotIn("XCTAssertThrowsError(try configuration(yaml.replacingOccurrences(of: \"udp: true\", with: \"udp: false\")", tests)
        self.assertNotIn("XCTAssertThrowsError(try configuration(yaml.replacingOccurrences(of: \"udp: true\", with: \"unsupported: true\")", tests)
        self.assertIn('udpFalse["network"] as? String, "tcp"', tests)
        self.assertIn("unknownField", tests)


if __name__ == "__main__":
    unittest.main()
