// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

/// Offline tests for the network environment check's honesty
/// rules (LS-AUDIT-0005/0006/0007): a reverse-DNS timeout is
/// not "no record", a partial blocklist answer is not an
/// all-clear, and a stale run can never publish over a newer
/// one or leave the screen stuck in `running`. All probes are
/// mocked; no network is touched.
final class NetworkEnvironmentCheckTests: XCTestCase {

    // MARK: - Reverse DNS outcome (LS-AUDIT-0005)

    func testResolverRecordsNeedACompleteUnambiguousAddress() {
        let record = Array("192.0.2.3".utf8)
        let encoded = Data([UInt8(record.count)] + record)
        XCTAssertEqual(NetworkEnvironmentCheck.resolverAddress(in: encoded), "192.0.2.3")
        XCTAssertNil(NetworkEnvironmentCheck.resolverAddress(in: encoded.dropLast()))
        XCTAssertNil(NetworkEnvironmentCheck.resolverAddress(in: encoded + Data([3, 1])))
        XCTAssertNil(NetworkEnvironmentCheck.resolverAddress(in: Data("192.0.2.3".utf8)))
        XCTAssertNil(NetworkEnvironmentCheck.resolverAddress(in: encoded + Data([9] + Array("192.0.2.4".utf8))))
    }

    func testDNSBLRejectsSentinelPolicyAndHijackedAnswers() throws {
        let query = "3.2.0.192.bl.spamcop.net"
        func classify(_ value: String?, status: Int = 0, truncated: Bool = false) throws -> NetEnvBlocklistSourceState {
            var reply: [String: Any] = ["Status": status, "TC": truncated,
                                        "Question": [["name": query + ".", "type": 1]]]
            if let value { reply["Answer"] = [["type": 1, "name": query, "data": value]] }
            let data = try JSONSerialization.data(withJSONObject: reply)
            return NetworkEnvironmentCheck.blocklistResponse(data, query: query)
        }
        XCTAssertEqual(NetworkEnvironmentCheck.blocklistZones, ["bl.spamcop.net"])
        XCTAssertEqual(try classify("127.0.0.2"), .listed)
        XCTAssertEqual(try classify(nil, status: 3), .notListed)
        XCTAssertEqual(try classify(nil), .noAnswer)
        XCTAssertEqual(try classify("127.0.0.2", truncated: true), .noAnswer)
        for value in ["127.255.255.254", "127.255.255.255", "127.0.0.10", "127.0.0.11", "192.0.2.3"] {
            XCTAssertEqual(try classify(value), .noAnswer)
        }
    }

    func testMissingRegionOrTimezoneIsNotEvidenceOfMismatch() {
        XCTAssertNil(NetworkEnvironmentCheck.compareRegions(nil, "CN"))
        XCTAssertNil(NetworkEnvironmentCheck.compareRegions(" ", "CN"))
        XCTAssertNil(NetworkEnvironmentCheck.compareRegions("ZZ", "CN"))
        XCTAssertEqual(NetworkEnvironmentCheck.compareRegions("jp", "JP"), true)
        XCTAssertEqual(NetworkEnvironmentCheck.compareRegions("jp", "CN"), false)
        XCTAssertNil(NetworkEnvironmentCheck.compareOffsets("Unknown/Zone", "UTC"))
        XCTAssertEqual(NetworkEnvironmentCheck.compareOffsets("Asia/Shanghai", "Asia/Singapore",
                                                              at: Date(timeIntervalSince1970: 1_700_000_000)), true)
    }

    func testSTUNResponseChecksLengthCookieAndTransaction() {
        let token = Array(repeating: UInt8(5), count: 12)
        let header: [UInt8] = [1, 1, 0, 12, 0x21, 0x12, 0xa4, 0x42]
        let address: [UInt8] = [0, 1, 0, 8, 0, 1, 0, 80, 192, 0, 2, 7]
        let good = Data(header + token + address)
        XCTAssertEqual(NetworkEnvironmentCheck.parseSTUN(good, transactionID: token), "192.0.2.7")
        var wrong = good
        wrong[4] = 0
        XCTAssertNil(NetworkEnvironmentCheck.parseSTUN(wrong, transactionID: token))
        XCTAssertNil(NetworkEnvironmentCheck.parseSTUN(good, transactionID: []))
        XCTAssertNil(NetworkEnvironmentCheck.parseSTUN(good.dropLast(), transactionID: token))
    }

    func testDeadlineFailureAndCallerCancellationNeverProduceAValue() async {
        do {
            _ = try await AsyncWorkDeadline.run(seconds: 0.02) {
                try? await Task.sleep(for: .seconds(5))
                return 5
            }
            XCTFail("Late success after timeout")
        } catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
        let task = Task {
            try await AsyncWorkDeadline.run(seconds: 10) {
                try await Task.sleep(for: .seconds(2))
                return 42
            }
        }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled operation returned a value") }
        catch { XCTAssertTrue(error is CancellationError) }
    }

    func testReverseDNSResolvedName() async {
        let outcome = await NetworkEnvironmentCheck.reverseDNSOutcome(timeout: 2) {
            .name("host.example.net")
        }
        XCTAssertEqual(outcome, .resolved("host.example.net"))
        XCTAssertTrue(outcome.isConclusive)
    }

    func testReverseDNSNoRecord() async {
        let outcome = await NetworkEnvironmentCheck.reverseDNSOutcome(timeout: 2) {
            .noRecord
        }
        XCTAssertEqual(outcome, .noRecord)
        XCTAssertTrue(outcome.isConclusive)
    }

    func testReverseDNSTimeoutIsNotNoRecord() async {
        let outcome = await NetworkEnvironmentCheck.reverseDNSOutcome(timeout: 0.05) {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            return .name("late.example.net")
        }
        XCTAssertEqual(outcome, .timedOut)
        XCTAssertNotEqual(outcome, .noRecord)
        XCTAssertFalse(outcome.isConclusive)
        // A timeout must not move the score in either direction.
        let score = NetworkEnvironmentCheck.reverseDNSFactor(outcome)
        XCTAssertEqual(score.points, 0)
        XCTAssertTrue(score.incomplete)
    }

    func testReverseDNSLookupFailure() async {
        let outcome = await NetworkEnvironmentCheck.reverseDNSOutcome(timeout: 2) {
            .failed
        }
        XCTAssertEqual(outcome, .networkError)
        let score = NetworkEnvironmentCheck.reverseDNSFactor(outcome)
        XCTAssertEqual(score.points, 0)
        XCTAssertTrue(score.incomplete)
    }

    func testReverseDNSTemporaryFailureIsServiceUnavailable() async {
        let outcome = await NetworkEnvironmentCheck.reverseDNSOutcome(timeout: 2) {
            .temporaryFailure
        }
        XCTAssertEqual(outcome, .serviceUnavailable)
        XCTAssertFalse(outcome.isConclusive)
    }

    func testReverseDNSCancelled() async {
        let task = Task {
            await NetworkEnvironmentCheck.reverseDNSOutcome(timeout: 5) {
                try? await Task.sleep(nanoseconds: 300_000_000)
                return .name("x.example.net")
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome, .cancelled)
    }

    func testReverseDNSFactorNoRecordScores() {
        let score = NetworkEnvironmentCheck.reverseDNSFactor(.noRecord)
        XCTAssertEqual(score.points, 5)
        XCTAssertNotNil(score.factor)
        XCTAssertFalse(score.incomplete)
    }

    func testReverseDNSFactorDynamicNameEarnsCredit() {
        let score = NetworkEnvironmentCheck.reverseDNSFactor(
            .resolved("pool-1.dsl.example.net"))
        XCTAssertEqual(score.points, -5)
        XCTAssertFalse(score.incomplete)
    }

    func testReverseDNSFactorStaticNameIsNeutral() {
        let score = NetworkEnvironmentCheck.reverseDNSFactor(
            .resolved("mail.example.net"))
        XCTAssertEqual(score.points, 0)
        XCTAssertNil(score.factor)
        XCTAssertFalse(score.incomplete)
    }

    // MARK: - Blocklist summary (LS-AUDIT-0006)

    private func source(_ zone: String, _ state: NetEnvBlocklistSourceState,
                        duration: TimeInterval = 0.1) -> NetEnvBlocklistSourceResult {
        NetEnvBlocklistSourceResult(zone: zone, state: state, duration: duration)
    }

    func testBlocklistAllAnsweredNoHitsIsAllClear() {
        let summary = NetEnvBlocklistSummary(sources: [
            source("zen.spamhaus.org", .notListed),
            source("bl.spamcop.net", .notListed),
            source("dnsbl.sorbs.net", .notListed),
        ])
        XCTAssertEqual(summary.completeness, .complete)
        XCTAssertEqual(summary.answeredCount, 3)
        XCTAssertTrue(summary.listedZones.isEmpty)
        let score = NetworkEnvironmentCheck.blocklistFactor(summary)
        XCTAssertEqual(score.points, 0)
        XCTAssertNotNil(score.factor)
        XCTAssertFalse(score.incomplete)
    }

    func testBlocklistPartialNoHitsIsNotAllClear() {
        let allClear = NetworkEnvironmentCheck.blocklistFactor(
            NetEnvBlocklistSummary(sources: [
                source("zen.spamhaus.org", .notListed),
                source("bl.spamcop.net", .notListed),
                source("dnsbl.sorbs.net", .notListed),
            ])).factor
        let summary = NetEnvBlocklistSummary(sources: [
            source("zen.spamhaus.org", .notListed),
            source("bl.spamcop.net", .timedOut),
            source("dnsbl.sorbs.net", .noAnswer),
        ])
        XCTAssertEqual(summary.completeness, .partial(answered: 1, total: 3))
        XCTAssertEqual(summary.answeredCount, 1)
        let score = NetworkEnvironmentCheck.blocklistFactor(summary)
        XCTAssertEqual(score.points, 0)
        XCTAssertTrue(score.incomplete)
        // The partial label must spell out the denominator and
        // must not reuse the all-clear wording.
        XCTAssertNotNil(score.factor)
        XCTAssertTrue(score.factor?.label.contains("1/3") ?? false)
        XCTAssertNotEqual(score.factor?.label, allClear?.label)
    }

    func testBlocklistSingleSourceFailureIsPartial() {
        let summary = NetEnvBlocklistSummary(sources: [
            source("zen.spamhaus.org", .notListed),
            source("bl.spamcop.net", .notListed),
            source("dnsbl.sorbs.net", .noAnswer),
        ])
        XCTAssertEqual(summary.completeness, .partial(answered: 2, total: 3))
        let score = NetworkEnvironmentCheck.blocklistFactor(summary)
        XCTAssertTrue(score.incomplete)
        XCTAssertEqual(score.points, 0)
    }

    func testBlocklistAllSourcesFailIsUnavailable() {
        let summary = NetEnvBlocklistSummary(sources: [
            source("zen.spamhaus.org", .timedOut),
            source("bl.spamcop.net", .noAnswer),
            source("dnsbl.sorbs.net", .timedOut),
        ])
        XCTAssertEqual(summary.completeness, .unavailable)
        XCTAssertEqual(summary.answeredCount, 0)
        let score = NetworkEnvironmentCheck.blocklistFactor(summary)
        XCTAssertNil(score.factor)
        XCTAssertEqual(score.points, 0)
        XCTAssertTrue(score.incomplete)
    }

    func testBlocklistHitScoresFromAnsweredZones() {
        let summary = NetEnvBlocklistSummary(sources: [
            source("zen.spamhaus.org", .listed),
            source("bl.spamcop.net", .notListed),
            source("dnsbl.sorbs.net", .notListed),
        ])
        XCTAssertEqual(summary.completeness, .complete)
        XCTAssertEqual(summary.listedZones, ["zen.spamhaus.org"])
        let score = NetworkEnvironmentCheck.blocklistFactor(summary)
        XCTAssertEqual(score.points, 25)
        XCTAssertFalse(score.incomplete)
    }

    func testBlocklistPartialHitScoresAndFlagsIncomplete() {
        let summary = NetEnvBlocklistSummary(sources: [
            source("zen.spamhaus.org", .listed),
            source("bl.spamcop.net", .notListed),
            source("dnsbl.sorbs.net", .timedOut),
        ])
        XCTAssertEqual(summary.completeness, .partial(answered: 2, total: 3))
        let score = NetworkEnvironmentCheck.blocklistFactor(summary)
        XCTAssertEqual(score.points, 25)
        XCTAssertTrue(score.incomplete)
    }

    func testBlocklistSourceResultKeepsStateAndDuration() {
        let result = source("zen.spamhaus.org", .timedOut, duration: 5.02)
        XCTAssertEqual(result.zone, "zen.spamhaus.org")
        XCTAssertEqual(result.state, .timedOut)
        XCTAssertEqual(result.duration, 5.02, accuracy: 0.001)
        XCTAssertFalse(result.state.answered)
    }

    // MARK: - Run lifecycle (LS-AUDIT-0007)

    func testIncompleteAndInterruptedNetworkChecksCannotShowAnOldGrade() {
        let timestamp = Date(timeIntervalSince1970: 50)
        func report(_ missing: [String]) -> NetEnvReport {
            NetEnvReport(ip: "192.0.2.2", country: nil, countryCode: nil, region: nil, city: nil,
                         isp: nil, org: nil, asn: nil, asnHolder: nil, reverseDNS: nil,
                         reverseDNSOutcome: .noRecord, ipType: .residential, isNative: true,
                         riskScore: 8, factors: [], leaks: [], incompleteChecks: missing, checkedAt: timestamp)
        }
        XCTAssertNil(report(["DNS"]).displayedScore)
        var state = NetEnvPresentation.measured(report([]))
        XCTAssertEqual(state.result?.displayedScore, 8)
        let late = [NetEnvLeakRow(title: "DNS", detail: "test", status: .unknown)]
        state.publishLeaks(late, measuredAt: timestamp.addingTimeInterval(-1))
        XCTAssertEqual(state.result?.leaks.count, 0)
        state.publishLeaks(late, measuredAt: timestamp)
        XCTAssertEqual(state.result?.leaks.count, 1)
        for next in [NetEnvPresentation.checking, .failed("offline"), .interrupted, .pathChanged] {
            state = next
            state.publishLeaks(late, measuredAt: timestamp)
            XCTAssertNil(state.result)
        }
    }

    func testRunGuardRejectsConcurrentBegin() {
        let guard_ = NetEnvRunGuard()
        let first = guard_.begin()
        XCTAssertNotNil(first)
        // A second tap while the core run is in flight is ignored.
        XCTAssertNil(guard_.begin())
    }

    func testRunGuardStaleRunCannotPublish() {
        let guard_ = NetEnvRunGuard()
        let first = guard_.begin()!
        guard_.coreFinished(first)
        let second = guard_.begin()!
        XCTAssertNotEqual(first, second)
        // The first run finishing late finds itself stale; only
        // the newer run may publish.
        XCTAssertFalse(guard_.isLatest(first))
        XCTAssertTrue(guard_.isLatest(second))
    }

    func testRunGuardStaleFinishDoesNotClearCurrentRun() {
        let guard_ = NetEnvRunGuard()
        let first = guard_.begin()!
        guard_.coreFinished(first)
        let second = guard_.begin()!
        // The stale run's error/finish path must not clear the
        // newer run's in-flight slot.
        guard_.coreFinished(first)
        XCTAssertNil(guard_.begin())
        XCTAssertTrue(guard_.isLatest(second))
    }

    func testRunGuardInvalidateAllowsReentry() {
        let guard_ = NetEnvRunGuard()
        let first = guard_.begin()!
        // Leaving the screen invalidates the run…
        guard_.invalidate()
        XCTAssertFalse(guard_.isLatest(first))
        // …and coming back can start over instead of being stuck.
        let second = guard_.begin()
        XCTAssertNotNil(second)
        XCTAssertTrue(guard_.isLatest(second!))
    }

    func testRunGuardFailThenRetry() {
        let guard_ = NetEnvRunGuard()
        let first = guard_.begin()!
        // First run fails: its finish frees the slot, and a retry
        // becomes the latest generation whose results apply.
        guard_.coreFinished(first)
        let second = guard_.begin()
        XCTAssertNotNil(second)
        XCTAssertTrue(guard_.isLatest(second!))
        XCTAssertFalse(guard_.isLatest(first))
    }
}
