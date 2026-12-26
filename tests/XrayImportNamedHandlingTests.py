# SPDX-License-Identifier: GPL-3.0-only
"""Wiring checks for the Xray/Conf import named-handling fixes
(audit 2026-12-26 items 1, 5, 6).

Three silent drops in the Xray outbound importer are pinned here:
VMess alterId dropped before normalisation, sockopt.dialerProxy
chained proxies silently becoming direct connections, and
tlsSettings allowInsecure/alpn vanishing. Each fix routes the field
through the node URI into the existing named conversion behaviour
(alter_id mapping, chainedProxy refusal, unsafeTLS refusal, sing-box
tls.alpn), so these checks assert both halves of every route: the
importer emits the field and the converter consumes it by name.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "NetworkHubCore" / "Sources" / "NetworkHubCore"


def read(name):
    return (CORE / name).read_text(encoding="utf-8")


def xray_section(source, start, end):
    return source[source.index(start):source.index(end)]


class XrayAlterIdTests(unittest.TestCase):
    def test_xray_vmess_alter_id_is_mapped_into_uri(self):
        source = read("SubscriptionXrayFormats.swift")
        self.assertIn('add("alterId", scalarText(user["alterId"]) ?? scalarText(user["aid"]))',
                      source)

    def test_uri_converter_consumes_alter_id_into_alter_id_field(self):
        source = read("TunnelConfiguration.swift")
        self.assertIn('options.removeValue(forKey: "alterid")', source)
        self.assertIn('result["alter_id"] = value', source)

    def test_conf_vmess_alter_id_is_mapped(self):
        source = read("SubscriptionConfFormats.swift")
        self.assertIn('addQuery("alterId", value(["alterid", "alter-id", "aid"]))', source)

    def test_vmess_json_and_clash_paths_still_map_alter_id(self):
        imported = read("TunnelImportedOutbounds.swift")
        self.assertIn('"alter_id": alter', imported)
        self.assertIn('clashString("alterId", fields: &fields)', imported)


class XrayChainedProxyTests(unittest.TestCase):
    def test_xray_importer_reads_sockopt_dialer_proxy(self):
        source = read("SubscriptionXrayFormats.swift")
        self.assertIn('stream["sockopt"]', source)
        self.assertIn('scalarText(sockopt?["dialerProxy"])', source)

    def test_xray_importer_reads_proxy_settings_tag(self):
        source = read("SubscriptionXrayFormats.swift")
        self.assertIn('record["proxySettings"]', source)
        self.assertIn('scalarText(proxySettings?["tag"])', source)

    def test_chained_marker_is_carried_into_node_uri(self):
        source = read("SubscriptionXrayFormats.swift")
        self.assertIn('add("dialerProxy", chainedVia)', source)

    def test_uri_converter_refuses_dialer_proxy_by_name(self):
        source = read("TunnelConfiguration.swift")
        section = xray_section(source, "func uriOutbound", "func wireguardEndpoint")
        self.assertIn('"dialerproxy", "dialer-proxy"', section)
        self.assertIn("throw HubTunnelConfigurationError.chainedProxy", section)

    def test_chained_marker_is_a_known_consumed_field(self):
        source = read("HubConversionWarnings.swift")
        self.assertIn('"dialerproxy", "dialer-proxy"', source)

    def test_other_paths_keep_their_chained_refusals(self):
        imported = read("TunnelImportedOutbounds.swift")
        self.assertIn('fields["dialer-proxy"] != nil { throw HubTunnelConfigurationError.chainedProxy }',
                      imported)
        tunnel = read("TunnelConfiguration.swift")
        self.assertIn('if result["detour"] != nil { throw HubTunnelConfigurationError.chainedProxy }',
                      tunnel)


class XrayTLSSettingsTests(unittest.TestCase):
    def test_allow_insecure_is_carried_into_uri_for_named_refusal(self):
        source = read("SubscriptionXrayFormats.swift")
        self.assertIn('if truthy(tls["allowInsecure"]) { add("allowInsecure", "1") }', source)

    def test_uri_converter_refuses_allow_insecure_as_unsafe_tls(self):
        source = read("TunnelConfiguration.swift")
        section = xray_section(source, "func uriOutbound", "func wireguardEndpoint")
        self.assertIn('"allowinsecure", "allow_insecure", "insecure"', section)
        self.assertIn("throw HubTunnelConfigurationError.unsafeTLS", section)

    def test_vmess_json_path_keeps_unsafe_tls_refusal(self):
        imported = read("TunnelImportedOutbounds.swift")
        self.assertIn('vmessField("allowInsecure", in: values)', imported)
        self.assertIn("throw HubTunnelConfigurationError.unsafeTLS", imported)

    def test_alpn_is_mapped_from_tls_settings(self):
        source = read("SubscriptionXrayFormats.swift")
        self.assertIn('add("alpn", alpnText(tls["alpn"]))', source)

    def test_uri_converter_maps_alpn_onto_sing_box_tls(self):
        source = read("TunnelConfiguration.swift")
        self.assertIn('if let alpn = options.removeValue(forKey: "alpn") { value["alpn"] =',
                      source)

    def test_tls_settings_still_take_server_name_and_fingerprint(self):
        section = xray_section(read("SubscriptionXrayFormats.swift"),
                               'if let tls = stream["tlsSettings"]',
                               'if let reality = stream["realitySettings"]')
        self.assertIn('add("sni", tls["serverName"] as? String)', section)
        self.assertIn('add("fp", tls["fingerprint"] as? String)', section)


class NamedRefusalPolicyTests(unittest.TestCase):
    def test_named_refusals_stay_named_in_chinese(self):
        source = read("TunnelConfiguration.swift")
        self.assertIn("节点配置了链式代理（前置代理）", source)
        self.assertIn("节点试图关闭证书校验", source)

    def test_core_unsupported_list_still_refused_by_name(self):
        tunnel = read("TunnelConfiguration.swift")
        for marker in ['unsupportedTransport("XHTTP")', "unsupportedEncryption",
                       'unsupportedProtocol("NaiveProxy")', 'unsupportedProtocol("SSR（ShadowsocksR）")',
                       'unsupportedProtocol("Hysteria v1")', "mlkem768x25519plus"]:
            self.assertIn(marker, tunnel)


if __name__ == "__main__":
    unittest.main()
