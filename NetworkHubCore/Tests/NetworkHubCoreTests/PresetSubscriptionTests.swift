// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class PresetSubscriptionTests: XCTestCase {
    private func feedLine(_ authority: String, name: String) -> String {
        authority + "#" + (name.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? name)
    }

    /// A miniature feed with the same shapes the built-in subscription
    /// serves: flagged region names with marketing segments, tariff
    /// multipliers, and information lines instead of regions. All
    /// hosts, credentials and names are fixtures.
    private func fixtureParsed() throws -> HubParsedSubscription {
        let reality = "security=reality&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
            + "&sid=0123abcd&sni=cdn.example.test&flow=xtls-rprx-vision&type=tcp"
        let lines = [
            feedLine("vless://11111111-2222-3333-4444-555555555555@node1.example.test:443?\(reality)",
                     name: "🇫🇮芬兰·赫尔辛基|专线-HK1"),
            feedLine("vless://11111111-2222-3333-4444-555555555555@node2.example.test:443?\(reality)",
                     name: "🇰🇷韩SK·家宽|2倍率-3"),
            feedLine("hysteria2://fixture-password@node3.example.test:20601?sni=cdn.example.test",
                     name: "剩余流量：99 GB"),
            feedLine("hysteria2://fixture-password@node4.example.test:20601?sni=cdn.example.test",
                     name: "🇯🇵日本·东京"),
            feedLine("hysteria2://fixture-password@node5.example.test:20601?sni=cdn.example.test",
                     name: "🇯🇵日本·东京"),
        ]
        return try HubSubscriptionParser.parse(Data(lines.joined(separator: "\n").utf8))
    }

    private let fixtureDisplayNames = [
        "紫序免费 · 芬兰 赫尔辛基 HK1",
        "紫序免费 · 韩国 家宽 3",
        "紫序免费 · 信息提示",
        "紫序免费 · 日本 东京",
        "紫序免费 · 日本 东京 02",
    ]

    // MARK: - Seeding

    func testEnsureSeedsPresetExactlyOnce() {
        var library = HubLibrary()
        XCTAssertTrue(library.ensurePresetFreeSubscription())
        XCTAssertFalse(library.ensurePresetFreeSubscription())
        XCTAssertEqual(library.subscriptions.count, 1)
        let preset = library.subscriptions[0]
        XCTAssertEqual(preset.name, HubPresetSubscription.name)
        XCTAssertEqual(preset.source, HubPresetSubscription.source)
        XCTAssertTrue(preset.enabled)
        XCTAssertTrue(preset.nodes.isEmpty)
    }

    func testSeededLibraryPassesValidation() throws {
        var library = HubLibrary()
        library.ensurePresetFreeSubscription()
        XCTAssertNoThrow(try library.validated())
    }

    func testSeededPresetIsImmediatelyDueForRefresh() {
        var library = HubLibrary()
        library.ensurePresetFreeSubscription()
        XCTAssertTrue(library.subscriptions[0].isDue(at: Date()))
    }

    func testEnsureLeavesExistingSubscriptionsUntouched() throws {
        let parsed = try fixtureParsed()
        var existing = HubSubscription(name: "我的订阅", source: URL(string: "https://feed.example.test/sub"),
                                       nodes: Array(parsed.nodes.prefix(2)))
        existing.nodes[0].customName = "首选节点"
        var library = HubLibrary()
        library.subscriptions = [existing]
        XCTAssertTrue(library.ensurePresetFreeSubscription())
        XCTAssertEqual(library.subscriptions.count, 2)
        XCTAssertEqual(library.subscriptions[0].name, existing.name)
        XCTAssertEqual(library.subscriptions[0].source, existing.source)
        XCTAssertEqual(library.subscriptions[0].nodes.map(\.id), existing.nodes.map(\.id))
        XCTAssertEqual(library.subscriptions[0].nodes[0].customName, "首选节点")
        XCTAssertEqual(library.subscriptions[1].source, HubPresetSubscription.source)
    }

    func testEnsureAcceptsUserAddedEntryWithSameSource() {
        var mine = HubSubscription(name: "我自己加的", source: HubPresetSubscription.source, nodes: [])
        mine.autoRefreshHours = nil
        var library = HubLibrary()
        library.subscriptions = [mine]
        XCTAssertFalse(library.ensurePresetFreeSubscription())
        XCTAssertEqual(library.subscriptions.count, 1)
        XCTAssertEqual(library.subscriptions[0].name, "我自己加的")
    }

    // MARK: - Naming

    func testDisplayNamesCleanProviderNames() throws {
        let parsed = try fixtureParsed()
        XCTAssertEqual(HubPresetSubscription.displayNames(forRawNames: parsed.nodes.map(\.name)),
                       fixtureDisplayNames)
    }

    func testDisplayNamesAreIdempotent() throws {
        let parsed = try fixtureParsed()
        let once = HubPresetSubscription.displayNames(forRawNames: parsed.nodes.map(\.name))
        XCTAssertEqual(HubPresetSubscription.displayNames(forRawNames: once), once)
    }

    func testCleanedCoreNameFallsBackForSymbolOnlyNames() {
        XCTAssertEqual(HubPresetSubscription.cleanedCoreName(forRawName: "🎉🎉"), "节点")
        XCTAssertEqual(HubPresetSubscription.cleanedCoreName(forRawName: ""), "节点")
    }

    // MARK: - Apply wiring

    func testApplyRenamesPresetNodesOnly() throws {
        let parsed = try fixtureParsed()
        var preset = HubPresetSubscription.makeSubscription()
        preset.apply(parsed, quota: HubQuota(header: nil), at: Date())
        XCTAssertEqual(preset.nodes.map(\.name), fixtureDisplayNames)

        var other = HubSubscription(name: "外部订阅", source: URL(string: "https://feed.example.test/sub"), nodes: [])
        other.apply(parsed, quota: HubQuota(header: nil), at: Date())
        XCTAssertEqual(other.nodes.map(\.name), parsed.nodes.map(\.name))
    }

    func testApplyKeepsConnectionParametersAndIDs() throws {
        let parsed = try fixtureParsed()
        var preset = HubPresetSubscription.makeSubscription()
        preset.apply(parsed, quota: HubQuota(header: nil), at: Date())
        for (before, after) in zip(parsed.nodes, preset.nodes) {
            XCTAssertEqual(after.configuration, before.configuration)
            XCTAssertEqual(after.host, before.host)
            XCTAssertEqual(after.port, before.port)
            XCTAssertEqual(after.scheme, before.scheme)
        }
        let ids = preset.nodes.map(\.id)
        preset.apply(parsed, quota: HubQuota(header: nil), at: Date())
        XCTAssertEqual(preset.nodes.map(\.id), ids)
    }

    func testRefreshKeepsUserCustomName() throws {
        let parsed = try fixtureParsed()
        var library = HubLibrary()
        library.ensurePresetFreeSubscription()
        let first = try XCTUnwrap(HubRefreshInput(library.subscriptions[0]))
        library.applyRefresh(first, at: Date(), response: HubSubscriptionResponse(
            parsed: parsed, quota: nil, validators: nil))
        XCTAssertEqual(library.subscriptions[0].nodes.map(\.name), fixtureDisplayNames)

        library.subscriptions[0].nodes[1].customName = "我的首选"
        let second = try XCTUnwrap(HubRefreshInput(library.subscriptions[0]))
        library.applyRefresh(second, at: Date(), response: HubSubscriptionResponse(
            parsed: parsed, quota: nil, validators: nil))
        let node = library.subscriptions[0].nodes[1]
        XCTAssertEqual(node.customName, "我的首选")
        XCTAssertEqual(node.displayName, "我的首选")
        XCTAssertEqual(node.name, fixtureDisplayNames[1])
    }
}
