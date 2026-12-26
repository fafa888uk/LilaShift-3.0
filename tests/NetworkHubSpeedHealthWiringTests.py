# SPDX-License-Identifier: GPL-3.0-only
"""Wiring pins for roadmap batch 3 items 24 and 25.

Item 24 (batch speed test + smart pick + node health record): the
batch probe, per-node sample persistence and the stability summary
already existed; this batch names unsupported protocols instead of
measuring them, and adds the recommendation (median latency with a
success-rate floor) plus a one-tap switch that reuses the existing
tunnel controller through `replacingNode`.
Item 25 (subscription usage display): the Subscription-Userinfo
header parse already existed; this batch adds the panel-JSON second
source, the shared alert thresholds (expiry <= 7 days, usage >=
90%), and the card states — including the honest "no usage
information" line when the provider sent nothing.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class NetworkHubSpeedHealthWiringTests(unittest.TestCase):
    def test_unsupported_protocol_is_a_named_probe_failure(self):
        core = read("NetworkHubCore/Sources/NetworkHubCore/HubData.swift")
        self.assertIn('case unsupportedProtocol = "unsupported_protocol"', core)
        model = read("GestaltX/NetworkHub/NetworkHubModel.swift")
        # The batch probe diverts unconvertible nodes before any TCP
        # work and records the named failure through the same
        # persistence entry as real samples.
        self.assertIn("HubTunnelConfiguration.conversionIssue(for: $0, origin: library.origin(of: $0))", model)
        self.assertIn("HubProbeSample(milliseconds: nil, failure: .unsupportedProtocol)", model)
        self.assertIn("try await self.saveProbes(unsupported, total: nil)", model)
        diagnostics = read("GestaltX/NetworkHub/NetworkHubDiagnosticsView.swift")
        self.assertIn('case .unsupportedProtocol: hubText("协议不支持", "Protocol not supported")', diagnostics)

    def test_health_record_exposes_last_test_and_failure(self):
        core = read("NetworkHubCore/Sources/NetworkHubCore/HubData.swift")
        self.assertIn("public let lastTestedAt: Date?", core)
        self.assertIn("public let lastFailure: HubProbeFailure?", core)
        nodes = read("GestaltX/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn('LabeledContent(hubText("最后测速", "Last measured")', nodes)

    def test_recommendation_uses_median_and_success_floor(self):
        core = read("NetworkHubCore/Sources/NetworkHubCore/HubNodeRecommendation.swift")
        self.assertIn("public static func recommend(nodes: [HubNode]) -> Self?", core)
        self.assertIn("public static let preferredSuccessRate = 0.5", core)
        self.assertIn("stability.median", core)
        self.assertIn("node.currentTCPLatency", core)

    def test_recommendation_card_switches_through_existing_tunnel(self):
        nodes = read("GestaltX/NetworkHub/NetworkHubNodesView.swift")
        self.assertIn("HubNodeRecommendation.recommend(nodes: model.nodes)", nodes)
        self.assertIn("base.replacingNode(recommendation.node.id)", nodes)
        self.assertIn("await tunnel.start(settings: settings, node: node, automaticNodes: []", nodes)
        self.assertIn("model.library.presetFreeSubscriptionNodeIDs", nodes)
        self.assertIn('hubText("切换到推荐节点并重新连接"', nodes)
        protection = read("GestaltX/NetworkHub/NetworkHubProtectionView.swift")
        self.assertIn("NetworkHubNodesView(model: model, tunnel: tunnel)", protection)

    def test_quota_alerts_thresholds_and_honest_empty_state(self):
        insights = read("NetworkHubCore/Sources/NetworkHubCore/HubQuotaInsights.swift")
        self.assertIn("public static let expiryWarningDays = 7", insights)
        self.assertIn("public static let dataWarningFraction = 0.9", insights)
        self.assertIn("public var hasAnyData: Bool", insights)
        self.assertIn("public func alerts(at now: Date) -> [HubQuotaAlert]", insights)
        view = read("GestaltX/NetworkHub/NetworkHubSubscriptionsView.swift")
        self.assertIn("subscription.quota.hasAnyData", view)
        self.assertIn("quota.alerts(at: Date())", view)
        self.assertIn('hubText("订阅未提供流量信息"', view)
        self.assertIn('hubText("已用流量", "Used")', view)

    def test_quota_json_second_source_is_guarded(self):
        insights = read("NetworkHubCore/Sources/NetworkHubCore/HubQuotaInsights.swift")
        self.assertIn("public init?(jsonData: Data)", insights)
        # Only a total or an expiry qualifies; node-list JSON must
        # never be mistaken for usage data.
        self.assertIn("guard parsedTotal != nil || parsedExpiry != nil else { return nil }", insights)
        requests = read("GestaltX/NetworkHub/NetworkHubRequests.swift")
        self.assertIn("quota?.hasAnyData == true ? quota : (quota ?? HubQuota(jsonData: data))", requests)


if __name__ == "__main__":
    unittest.main()
