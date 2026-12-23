// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class RuleConfigImportTests: XCTestCase {
    /// Every import result must be accepted by the tunnel engine
    /// parser and stay inside the real import limits (20,000 rules /
    /// 4 MiB of rule text). The generated configuration may exceed
    /// the 262,144-byte start-options inline limit; that is handled
    /// by shared-container delivery, not by shrinking the import.
    private func assertEngineAccepts(_ result: HubRuleConfigImportResult) throws {
        let parsed = try HubTunnelCustomRule.parse(result.rulesText)
        XCTAssertEqual(parsed.count, result.importedCount)
        XCTAssertLessThanOrEqual(result.importedCount, HubTunnelTransport.ruleLineLimit)
        XCTAssertLessThanOrEqual(result.rulesText.utf8.count, HubTunnelTransport.ruleTextByteLimit)
    }

    private func domainRules(_ count: Int, policy: String = "PROXY") -> String {
        (0..<count).map { "DOMAIN-SUFFIX,host\($0).example,\(policy)" }.joined(separator: "\n")
    }

    func testShadowrocketConfImportsOnlyRuleSection() throws {
        let config = """
        [General]
        bypass-system = true
        [Proxy Group]
        ProxyGroup = select,DIRECT
        [Rule]
        # comment
        DOMAIN-SUFFIX,google.com,PROXY
        DOMAIN-KEYWORD,youtube,Streaming
        IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
        GEOIP,CN,DIRECT
        PROCESS-NAME,Telegram,PROXY
        DOMAIN,ads.example.net,REJECT-TINYGIF
        FINAL,ProxyGroup
        DOMAIN-SUFFIX,unreachable.example,DIRECT
        [Host]
        example.com = 1.2.3.4
        """
        let result = HubRuleConfigImporter.parse(config)
        XCTAssertEqual(result.sourceFormat, .shadowrocketSurge)
        XCTAssertEqual(result.rulesText, """
        DOMAIN-SUFFIX, google.com, PROXY
        DOMAIN-KEYWORD, youtube, PROXY
        IP-CIDR, 192.168.0.0/16, DIRECT
        GEOIP, cn, DIRECT
        PROCESS-NAME, Telegram, PROXY
        DOMAIN, ads.example.net, REJECT
        FINAL, PROXY
        """)
        XCTAssertEqual(result.importedCount, 7)
        XCTAssertEqual(result.mappedPolicyCount, 3)
        XCTAssertEqual(result.mappedPolicies, ["Streaming", "REJECT-TINYGIF", "ProxyGroup"])
        XCTAssertEqual(result.unsupportedTypeCount, 0)
        XCTAssertEqual(result.invalidCount, 0)
        XCTAssertEqual(result.truncatedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.referenceCount, 1)
        XCTAssertEqual(result.ignoredSections, ["General", "Proxy Group", "Host"])
        try assertEngineAccepts(result)
    }

    func testSurgeModuleSkipsURLRuleSetAndKeepsFlagsOut() throws {
        let module = """
        #!name=Example
        #!desc=fixture
        [Rule]
        DOMAIN,example.com,DIRECT,extended-matching
        RULE-SET,https://example.net/rules.list,PROXY
        IP-CIDR6,fd00::/8,DIRECT
        FINAL,DIRECT,dns-failed
        [URL Rewrite]
        ^https://example.net https://example.org 302
        """
        let result = HubRuleConfigImporter.parse(module)
        XCTAssertEqual(result.sourceFormat, .shadowrocketSurge)
        XCTAssertEqual(result.rulesText, """
        DOMAIN, example.com, DIRECT
        IP-CIDR6, fd00::/8, DIRECT
        FINAL, DIRECT
        """)
        XCTAssertEqual(result.invalidCount, 1)
        XCTAssertEqual(result.mappedPolicyCount, 0)
        try assertEngineAccepts(result)
    }

    func testClashYAMLImportsRulesListOnly() throws {
        let config = """
        mixed-port: 7890
        proxies:
          - name: node-a
            type: ss
        proxy-groups:
          - name: PROXY
            type: select
            proxies:
              - node-a
        rule-providers:
          ads:
            type: http
            behavior: domain
        rules:
          - DOMAIN-SUFFIX,google.com,PROXY
          - 'DOMAIN-KEYWORD,ads,REJECT'
          - "GEOSITE,category-ads-all,REJECT-DROP"
          - RULE-SET,ads,REJECT
          - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
          - SRC-IP-CIDR,192.168.1.0/24,DIRECT
          - AND,((DOMAIN,example.com),(DST-PORT,443)),PROXY
          - GEOIP,CN,DIRECT # trailing comment
          - MATCH,DIRECT
        dns:
          enable: true
          nameserver:
            - 223.5.5.5
        """
        let result = HubRuleConfigImporter.parse(config)
        XCTAssertEqual(result.sourceFormat, .clashYAML)
        XCTAssertEqual(result.rulesText, """
        DOMAIN-SUFFIX, google.com, PROXY
        DOMAIN-KEYWORD, ads, REJECT
        GEOSITE, category-ads-all, REJECT
        RULE-SET, ads, REJECT
        IP-CIDR, 127.0.0.0/8, DIRECT
        SRC-IP-CIDR, 192.168.1.0/24, DIRECT
        AND, DOMAIN=example.com;DEST-PORT=443, PROXY
        GEOIP, cn, DIRECT
        FINAL, DIRECT
        """)
        XCTAssertEqual(result.unsupportedTypeCount, 0)
        XCTAssertEqual(result.mappedPolicies, ["REJECT-DROP"])
        XCTAssertEqual(result.referenceCount, 3)
        try assertEngineAccepts(result)
    }

    func testClashYAMLSequenceAtKeyIndentationAndFlowStyle() throws {
        let block = HubRuleConfigImporter.parse("""
        rules:
        - DOMAIN,example.com,DIRECT
        - MATCH,PROXY
        other: value
        """)
        XCTAssertEqual(block.sourceFormat, .clashYAML)
        XCTAssertEqual(block.rulesText, "DOMAIN, example.com, DIRECT\nFINAL, PROXY")

        let flow = HubRuleConfigImporter.parse("rules: ['DOMAIN,example.com,DIRECT', 'MATCH,PROXY']")
        XCTAssertEqual(flow.sourceFormat, .clashYAML)
        XCTAssertEqual(flow.importedCount, 2)
        try assertEngineAccepts(flow)
    }

    func testPlainTextNormalizesAndCountsInvalidAndDuplicates() throws {
        let text = """
        // pasted rules
        DOMAIN-SUFFIX, .Example.COM., direct
        DOMAIN,*.cdn.example.net,PROXY
        IP-CIDR,203.0.113.7,PROXY
        IP-CIDR,2001:db8::/32,DIRECT
        DOMAIN-SUFFIX,example.com,DIRECT
        DOMAIN-SUFFIX,example.com,DIRECT
        DOMAIN-SUFFIX,not a domain,PROXY
        IP-CIDR,999.0.0.0/8,DIRECT
        DOMAIN-KEYWORD,tracker,PASS
        DOMAIN-SUFFIX,missing-policy.example
        USER-AGENT,Telegram*,PROXY
        """
        let result = HubRuleConfigImporter.parse(text)
        XCTAssertEqual(result.sourceFormat, .plainText)
        XCTAssertEqual(result.rulesText, """
        DOMAIN-SUFFIX, example.com, DIRECT
        DOMAIN-SUFFIX, cdn.example.net, PROXY
        IP-CIDR, 203.0.113.7/32, PROXY
        IP-CIDR6, 2001:db8::/32, DIRECT
        """)
        XCTAssertEqual(result.duplicateCount, 2)
        XCTAssertEqual(result.invalidCount, 4)
        XCTAssertEqual(result.unsupportedTypeCount, 1)
        XCTAssertEqual(result.skippedCount, 7)
        try assertEngineAccepts(result)
    }

    func testLineLimitTruncatesAndReservesFinal() throws {
        let many = domainRules(20_100)
        let capped = HubRuleConfigImporter.parse(many)
        XCTAssertEqual(capped.importedCount, 20_000)
        XCTAssertEqual(capped.truncatedCount, 100)
        XCTAssertEqual(capped.truncatedCapacityCount, 100)
        XCTAssertEqual(capped.truncatedAfterFinalCount, 0)
        try assertEngineAccepts(capped)

        let withFinal = HubRuleConfigImporter.parse(many + "\nFINAL,DIRECT")
        XCTAssertEqual(withFinal.importedCount, 20_000)
        XCTAssertEqual(withFinal.truncatedCount, 101)
        XCTAssertEqual(withFinal.truncatedCapacityCount, 101)
        XCTAssertTrue(withFinal.rulesText.hasSuffix("FINAL, DIRECT"))
        try assertEngineAccepts(withFinal)

        // Rules after FINAL are dead under any capacity and are
        // reported separately from capacity truncation.
        let afterFinal = HubRuleConfigImporter.parse(
            "DOMAIN,example.com,DIRECT\nFINAL,PROXY\nDOMAIN,late.example,DIRECT\nDOMAIN,later.example,DIRECT")
        XCTAssertEqual(afterFinal.importedCount, 2)
        XCTAssertEqual(afterFinal.truncatedAfterFinalCount, 2)
        XCTAssertEqual(afterFinal.truncatedCapacityCount, 0)
    }

    /// End-to-end capacity at every scale: the generated
    /// configuration is measured, not guessed. Up to ~13,000 grouped
    /// domain rules fit the inline start-options limit; 14,000 and
    /// the full 20,000 need shared-container delivery and are usable
    /// only when that container exists.
    func testCapacityMatrixAcrossScales() throws {
        for count in [100, 1_000, 5_000, 10_000, 13_000] {
            let result = HubRuleConfigImporter.parse(domainRules(count))
            XCTAssertEqual(result.importedCount, count)
            XCTAssertEqual(result.truncatedCapacityCount, 0)
            let report = try HubTunnelConfiguration.capacityReport(
                customRules: result.rulesText, node: nil, sharedContainerAvailable: false)
            XCTAssertEqual(report.ruleCount, count)
            XCTAssertLessThanOrEqual(report.generatedBytes, HubTunnelTransport.inlineByteLimit,
                                     "\(count) rules should fit inline")
            XCTAssertEqual(report.delivery, .inline)
            XCTAssertTrue(report.isUsable)
            try assertEngineAccepts(result)
        }
        for count in [14_000, 20_000] {
            let result = HubRuleConfigImporter.parse(domainRules(count))
            XCTAssertEqual(result.importedCount, count)
            let shared = try HubTunnelConfiguration.capacityReport(
                customRules: result.rulesText, node: nil, sharedContainerAvailable: true)
            XCTAssertGreaterThan(shared.generatedBytes, HubTunnelTransport.inlineByteLimit,
                                 "\(count) rules exceed the inline limit")
            XCTAssertLessThanOrEqual(shared.generatedBytes, HubTunnelTransport.generatedByteLimit)
            XCTAssertEqual(shared.delivery, .sharedFile)
            XCTAssertTrue(shared.isUsable)

            // Without the App Group container the same import cannot
            // be started complete; the caller must keep the previous
            // rules instead of silently dropping the overflow.
            let stranded = try HubTunnelConfiguration.capacityReport(
                customRules: result.rulesText, node: nil, sharedContainerAvailable: false)
            XCTAssertEqual(stranded.delivery, .sharedContainerUnavailable)
            XCTAssertFalse(stranded.isUsable)
            try assertEngineAccepts(result)
        }
    }

    func testOverLimitImportReportsCapacityTruncation() throws {
        let result = HubRuleConfigImporter.parse(domainRules(20_001) + "\nFINAL,Streaming")
        XCTAssertEqual(result.importedCount, 20_000)
        XCTAssertGreaterThan(result.truncatedCapacityCount, 0)
        XCTAssertTrue(result.rulesText.hasSuffix("FINAL, PROXY"))
        XCTAssertEqual(result.mappedPolicies, ["Streaming"])
        // The kept 20,000 are themselves usable via shared delivery;
        // only the partial nature needs explicit user confirmation.
        let report = try HubTunnelConfiguration.capacityReport(
            customRules: result.rulesText, node: nil, sharedContainerAvailable: true)
        XCTAssertTrue(report.isUsable)
    }

    func testDuplicatesInvalidAndUnsupportedAtScale() throws {
        var lines = (0..<1_000).map { "DOMAIN-SUFFIX,host\($0).example,PROXY" }
        lines += (0..<500).map { "DOMAIN-SUFFIX,host\($0).example,PROXY" }
        lines += (0..<100).map { "DOMAIN-SUFFIX,not a domain \($0),PROXY" }
        lines += (0..<50).map { "PROCESS-NAME,app\($0),PROXY" }
        lines.append("FINAL,DIRECT")
        let result = HubRuleConfigImporter.parse(lines.joined(separator: "\n"))
        XCTAssertEqual(result.importedCount, 1_051)
        XCTAssertEqual(result.duplicateCount, 500)
        XCTAssertEqual(result.invalidCount, 100)
        XCTAssertEqual(result.unsupportedTypeCount, 0)
        XCTAssertEqual(result.truncatedCapacityCount, 0)
        try assertEngineAccepts(result)
    }

    func testReferenceRulesReportFeedNamesAndReserve() throws {
        let result = HubRuleConfigImporter.parse("""
        GEOIP,cn,DIRECT
        GEOSITE,category-ads,REJECT
        RULE-SET,cn,DIRECT
        FINAL,PROXY
        """)
        XCTAssertEqual(result.referenceCount, 3)
        XCTAssertEqual(result.referencedFeedNames, ["cn", "category-ads"])
        let report = try HubTunnelConfiguration.capacityReport(
            customRules: result.rulesText, node: nil,
            referenceFeedCount: result.referencedFeedNames.count,
            sharedContainerAvailable: true)
        XCTAssertEqual(report.feedReserveBytes, 2 * HubTunnelRuleFeed.byteLimit)
        XCTAssertTrue(report.isEstimate)
        XCTAssertTrue(report.isUsable)
    }

    func testEmptyAndRuleFreeInputImportsNothing() {
        for text in ["", "  \n# only a comment\n", "[General]\nbypass-system = true\n", "rules: []\n"] {
            let result = HubRuleConfigImporter.parse(text)
            XCTAssertEqual(result.importedCount, 0, text)
            XCTAssertEqual(result.rulesText, "", text)
        }
        XCTAssertEqual(HubRuleConfigImporter.parse("rules: []\n").sourceFormat, .clashYAML)
    }

    func testCRLFAndBOMInput() throws {
        let result = HubRuleConfigImporter.parse("\u{FEFF}[Rule]\r\nDOMAIN,example.com,DIRECT\r\nFINAL,PROXY\r\n")
        XCTAssertEqual(result.sourceFormat, .shadowrocketSurge)
        XCTAssertEqual(result.rulesText, "DOMAIN, example.com, DIRECT\nFINAL, PROXY")
        try assertEngineAccepts(result)
    }

    func testQuantumultXFilterLocalImportsWithTypeMapping() throws {
        let config = """
        [server_local]
        vless=example.test:443
        [filter_local]
        HOST,example.com,DIRECT
        HOST-SUFFIX,google.com,PROXY
        HOST-KEYWORD,ads,REJECT
        IP6-CIDR,fd00::/8,DIRECT
        IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
        FINAL,PROXY
        [filter_remote]
        https://example.net/rules.list, tag=remote, enabled=true
        """
        let result = HubRuleConfigImporter.parse(config)
        XCTAssertEqual(result.sourceFormat, .quantumultX)
        XCTAssertEqual(result.rulesText, """
        DOMAIN, example.com, DIRECT
        DOMAIN-SUFFIX, google.com, PROXY
        DOMAIN-KEYWORD, ads, REJECT
        IP-CIDR6, fd00::/8, DIRECT
        IP-CIDR, 192.168.0.0/16, DIRECT
        FINAL, PROXY
        """)
        XCTAssertEqual(result.ignoredSections, ["server_local", "filter_remote"])
        try assertEngineAccepts(result)
    }

    func testLoonRuleSectionSkipsIPASNWithReason() throws {
        let config = """
        [General]
        dns-server = system
        [Rule]
        DOMAIN-SUFFIX,example.com,DIRECT
        IP-ASN,13335,REJECT
        USER-AGENT,Telegram*,PROXY
        FINAL,PROXY
        [Proxy]
        """
        let result = HubRuleConfigImporter.parse(config)
        XCTAssertEqual(result.sourceFormat, .shadowrocketSurge)
        XCTAssertEqual(result.importedCount, 2)
        XCTAssertEqual(result.unsupportedTypeCount, 2)
        XCTAssertTrue(result.skippedDetails.contains { $0.contains("IP-ASN") && $0.contains("13335") })
        XCTAssertTrue(result.skippedDetails.contains { $0.contains("USER-AGENT") })
        XCTAssertEqual(result.ignoredSections, ["General", "Proxy"])
        try assertEngineAccepts(result)
    }

    func testNewRuleTypesConvert() throws {
        let result = HubRuleConfigImporter.parse("""
        DOMAIN-WILDCARD,*.ads.example.com,REJECT
        DOMAIN-REGEX,^tracker\\d+\\.example\\.net$,REJECT
        DST-PORT,53,853,DIRECT
        SRC-PORT,1000-2000,PROXY
        SRC-IP-CIDR,10.0.0.0/8,DIRECT
        PROTOCOL,QUIC,PROXY
        PROTOCOL,DOH,DIRECT
        URL-REGEX,^https?://ads\\.example\\.com/banner,REJECT
        URL-REGEX,^https?://([a-z]+\\.)?example\\.com/,PROXY
        FINAL,PROXY
        """)
        XCTAssertEqual(result.rulesText, """
        DOMAIN-REGEX, ^.*\\.ads\\.example\\.com$, REJECT
        DOMAIN-REGEX, ^tracker\\d+\\.example\\.net$, REJECT
        DEST-PORT, 53, DIRECT
        DEST-PORT, 853, DIRECT
        SRC-PORT, 1000:2000, PROXY
        SRC-IP-CIDR, 10.0.0.0/8, DIRECT
        PROTOCOL, quic, PROXY
        DOMAIN-REGEX, ^ads\\.example\\.com($|/.*), REJECT
        FINAL, PROXY
        """)
        // PROTOCOL,DOH and the grouped URL-REGEX cannot be expressed.
        XCTAssertEqual(result.unsupportedTypeCount, 2)
        try assertEngineAccepts(result)
    }

    func testSingBoxJSONRouteRulesConvert() throws {
        let json = """
        {"version": 1, "rules": [
          {"domain_suffix": ["google.com", "youtube.com"], "outbound": "PROXY"},
          {"domain": "example.com", "geoip": "cn", "outbound": "DIRECT"},
          {"ip_is_private": true, "outbound": "DIRECT"},
          {"port": [853, 784], "outbound": "PROXY"},
          {"type": "logical", "mode": "or", "outbound": "REJECT",
           "rules": [{"domain_keyword": "ads"}, {"domain_keyword": "track"}]},
          {"clash_mode": "Global", "outbound": "PROXY"}
        ]}
        """
        let result = HubRuleConfigImporter.parse(json)
        XCTAssertEqual(result.sourceFormat, .singBoxJSON)
        XCTAssertTrue(result.rulesText.contains("DOMAIN-SUFFIX, google.com, PROXY"))
        XCTAssertTrue(result.rulesText.contains("DOMAIN-SUFFIX, youtube.com, PROXY"))
        XCTAssertTrue(result.rulesText.contains("AND, DOMAIN=example.com;GEOIP=cn, DIRECT"))
        XCTAssertTrue(result.rulesText.contains("IP-CIDR, 10.0.0.0/8, DIRECT"))
        XCTAssertTrue(result.rulesText.contains("IP-CIDR6, fc00::/7, DIRECT"))
        XCTAssertTrue(result.rulesText.contains("DEST-PORT, 853, PROXY"))
        XCTAssertTrue(result.rulesText.contains("OR, DOMAIN-KEYWORD=ads;DOMAIN-KEYWORD=track, REJECT"))
        XCTAssertEqual(result.referenceCount, 1)
        XCTAssertEqual(result.referencedFeedNames, ["cn"])
        // clash_mode is reported, not silently dropped.
        XCTAssertEqual(result.unsupportedTypeCount, 1)
        XCTAssertTrue(result.skippedDetails.contains { $0.contains("clash_mode") })
        try assertEngineAccepts(result)
    }

    func testSingBoxJSONRuleSetEntriesAreExplainedNotImported() throws {
        // A bare rule-set document has no outbound per entry: entries
        // are skipped with an explanation instead of failing the file.
        let json = """
        {"version": 1, "rules": [
          {"domain_suffix": ["example.com", "example.net"]},
          {"ip_cidr": ["203.0.113.0/24"]}
        ]}
        """
        let result = HubRuleConfigImporter.parse(json)
        XCTAssertEqual(result.sourceFormat, .singBoxJSON)
        XCTAssertEqual(result.importedCount, 0)
        XCTAssertEqual(result.invalidCount, 2)
        XCTAssertTrue(result.skippedDetails.allSatisfy { $0.contains("RULE-SET") })
    }

    func testLogicalRulesWithReferenceSubrules() throws {
        let result = HubRuleConfigImporter.parse("""
        AND,((DOMAIN,cdn.example.net),(GEOIP,CN)),DIRECT
        NOT,((IP-CIDR,10.0.0.0/8)),PROXY
        FINAL,PROXY
        """)
        XCTAssertEqual(result.rulesText, """
        AND, DOMAIN=cdn.example.net;GEOIP=cn, DIRECT
        NOT, IP-CIDR=10.0.0.0/8, PROXY
        FINAL, PROXY
        """)
        XCTAssertEqual(result.referenceCount, 1)
        XCTAssertEqual(result.referencedFeedNames, ["cn"])
        try assertEngineAccepts(result)
    }

    func testRemotePayloadShapesConvertToFeeds() throws {
        let classical = try HubTunnelRuleFeed(name: "ads", payload: Data("""
        DOMAIN-SUFFIX,ads.example.com
        DOMAIN,exact.example.net
        IP-CIDR,203.0.113.0/24
        # a comment
        DOMAIN-KEYWORD,tracker
        """.utf8))
        XCTAssertTrue(classical.supports("GEOSITE") == false)
        XCTAssertFalse(classical.supports("GEOIP"))

        let yamlPayload = try HubTunnelRuleFeed(name: "cn", payload: Data("""
        payload:
          - '203.0.113.0/24'
          - '2001:db8::/32'
          - example.org
        """.utf8))
        XCTAssertFalse(yamlPayload.supports("GEOIP"))
        XCTAssertFalse(yamlPayload.supports("GEOSITE"))
        XCTAssertThrowsError(try HubTunnelRuleFeed(name: "bad", payload: Data("%%%".utf8)))
    }
}
