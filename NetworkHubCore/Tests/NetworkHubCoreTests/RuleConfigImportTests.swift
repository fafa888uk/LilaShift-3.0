// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class RuleConfigImportTests: XCTestCase {
    /// Every import result must be accepted by the tunnel engine parser.
    private func assertEngineAccepts(_ result: HubRuleConfigImportResult) throws {
        let parsed = try HubTunnelCustomRule.parse(result.rulesText)
        XCTAssertEqual(parsed.count, result.importedCount)
        XCTAssertLessThanOrEqual(result.rulesText.utf8.count, 64 * 1024)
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
        DOMAIN, ads.example.net, REJECT
        FINAL, PROXY
        """)
        XCTAssertEqual(result.importedCount, 6)
        XCTAssertEqual(result.mappedPolicyCount, 3)
        XCTAssertEqual(result.mappedPolicies, ["Streaming", "REJECT-TINYGIF", "ProxyGroup"])
        XCTAssertEqual(result.unsupportedTypeCount, 1)
        XCTAssertEqual(result.invalidCount, 0)
        XCTAssertEqual(result.truncatedCount, 1)
        XCTAssertEqual(result.skippedCount, 2)
        XCTAssertEqual(result.referenceCount, 1)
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
        GEOIP, cn, DIRECT
        FINAL, DIRECT
        """)
        XCTAssertEqual(result.unsupportedTypeCount, 2)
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
        let many = (0..<20_100).map { "DOMAIN-SUFFIX,host\($0).example,PROXY" }.joined(separator: "\n")
        let capped = HubRuleConfigImporter.parse(many)
        XCTAssertEqual(capped.importedCount, 20_000)
        XCTAssertEqual(capped.truncatedCount, 100)
        try assertEngineAccepts(capped)

        let withFinal = HubRuleConfigImporter.parse(many + "\nFINAL,DIRECT")
        XCTAssertEqual(withFinal.importedCount, 20_000)
        XCTAssertEqual(withFinal.truncatedCount, 101)
        XCTAssertTrue(withFinal.rulesText.hasSuffix("FINAL, DIRECT"))
        try assertEngineAccepts(withFinal)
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
}
