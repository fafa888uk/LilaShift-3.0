// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class InstalledGroupPlanTests: XCTestCase {
    typealias Plan = InstalledGroupPlan

    private func signed(_ ids: [String], _ team: String = "TEAM") -> Plan.Grants {
        Plan.Grants(team: team, groups: ids)
    }

    func testFiveArbitraryGroupsResolveTheSameWayRegardlessOfOrderOrSigner() {
        for base in ["group.synthetic.alpha", "group.synthetic.beta"] {
            let rows = [4, 1, 2, 5, 3].map { base + "." + String($0) }
            let peers: [Plan.Peer: Plan.Grants] = [
                .share: signed(rows), .widget: signed(Array(rows.reversed())),
                .tunnel: signed(rows.sorted())
            ]
            let plan = Plan(host: signed(rows + ["group.onlyHost"]), peers: peers)
            for peer in Plan.Peer.allCases {
                XCTAssertEqual(plan.candidates(for: peer, effective: rows, excluding: nil), rows.sorted())
                XCTAssertEqual(plan.candidates(for: peer, effective: [], excluding: nil), [])
                XCTAssertEqual(plan.candidates(for: peer, effective: ["group.outside"], excluding: nil), [])
            }
        }
    }

    func testAllPartyIntersectionOutranksPairwiseMatches() {
        let plan = Plan(host: signed(["group.a", "group.b", "group.c", "group.z"]),
            peers: [.widget: signed(["group.a", "group.z"]),
                    .tunnel: signed(["group.b", "group.z"]),
                    .share: signed(["group.c", "group.z"])])
        for peer in Plan.Peer.allCases {
            XCTAssertEqual(plan.candidates(for: peer, effective: nil, excluding: nil).first, "group.z")
        }
        XCTAssertEqual(plan.candidates(for: .widget, effective: ["group.a"], excluding: nil), ["group.a"])
        XCTAssertEqual(plan.candidates(for: .tunnel, effective: nil, excluding: "group.z"), ["group.b"])
    }

    func testMissingWidgetDoesNotBreakFreeOrSplitGroups() {
        let plan = Plan(host: signed(["group.a", "group.b"]),
                        peers: [.tunnel: signed(["group.a"]), .share: signed(["group.b"])])
        XCTAssertEqual(plan.candidates(for: .widget, effective: nil, excluding: nil), [])
        XCTAssertEqual(plan.candidates(for: .tunnel, effective: nil, excluding: nil), ["group.a"])
        XCTAssertEqual(plan.candidates(for: .share, effective: nil, excluding: nil), ["group.b"])
        let free = Plan(host: plan.host, peers: [.share: signed(["group.b"])])
        XCTAssertEqual(free.candidates(for: .tunnel, effective: nil, excluding: nil), [])
        XCTAssertEqual(free.candidates(for: .share, effective: nil, excluding: nil), ["group.b"])
    }

    func testRejectsWildcardsUnrelatedGroupsAndForeignTeamsBeforeOpening() {
        let invalid = ["*", "group.", "group.*", "group.sub.*", "group../x",
                       "group.x/../y", "systemgroup.private", "", "group..empty", "group.x "]
        XCTAssertTrue(Plan.validGroups(invalid).isEmpty)
        let plan = Plan(host: signed(["group.a"] + invalid),
                        peers: [.share: signed(["group.a"], "OTHER"),
                                .widget: signed(["group.b"] + invalid), .tunnel: signed([])])
        for peer in Plan.Peer.allCases {
            XCTAssertTrue(plan.routes(for: peer, effective: nil, excluding: nil) { _ in
                XCTFail("never probe an unapproved group")
                return nil
            }.isEmpty)
        }
    }

    func testOnlyLocalAccessibleDistinctURLsAndNoNegativeCache() {
        let ids = ["group.d", "group.b", "group.a", "group.c", "group.b"]
        let plan = Plan(host: signed(ids), peers: [.share: signed(ids)])
        let base = URL(fileURLWithPath: "/fixture", isDirectory: true)
        let first = plan.routes(for: .share, effective: ids, excluding: "group.d") {
            $0 == "group.a" ? nil : base
        }
        XCTAssertEqual(first.map(\.id), ["group.b"])
        let again = plan.routes(for: .share, effective: nil, excluding: nil) {
            base.appendingPathComponent($0)
        }
        XCTAssertEqual(again.map(\.id), ["group.a", "group.b", "group.c", "group.d"])
    }
}
