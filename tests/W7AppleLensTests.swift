// SPDX-License-Identifier: GPL-3.0-only
// W7 AppleLens tests (LilaShift 5.0.0, Wave 2) — pure tests for
// the ReportLens decoder, the structured fault translator
// (including UAF progress parsing), the cdn-cgi/trace parser,
// the TLS MitM hint list and the W7 registration metadata.
//
// No test touches the network: the QUIC handshake and TLS probes
// need live endpoints, so they are verified on a real device, not
// here — the same rule W5NetworkProbeTests follows for ping and
// traceroute. The catalog-count updates for the three new pages
// live in FeatureCatalogTests / DashboardV3NavigationTests /
// WiringTests, not here.
import Foundation
import XCTest
@testable import GestaltX

final class W7AppleLensTests: XCTestCase {

    func testSupersededProbeCannotFinishOrPublishAnotherRun() {
        var ping = ProbeRunTicket()
        var tls = ProbeRunTicket()
        let old = ping.begin()
        let tlsRun = tls.begin()
        ping.cancel()

        let current = ping.begin()
        XCTAssertFalse(ping.accepts(old))
        XCTAssertFalse(ping.finish(old))
        XCTAssertTrue(ping.isRunning)
        XCTAssertTrue(ping.accepts(current))
        XCTAssertTrue(tls.accepts(tlsRun))
        XCTAssertTrue(ping.finish(current))
        XCTAssertFalse(ping.isRunning)
        XCTAssertTrue(tls.finish(tlsRun))
    }

    func testAlreadyCancelledQUICDoesNotStartAHandshake() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await W7EgressProbe.probeQUIC(host: "cancelled.example.test")
        }
        let result = await task.value
        XCTAssertEqual(result.outcome, .cancelled)
        XCTAssertNil(result.elapsed)
    }

    // MARK: - ReportLens

    func testReportLensCountsBothSections() throws {
        let data = Data(#"{"privateCloudComputeRequests":[{},{"nested":{}}],"modelRequests":[{},{},{}],"otherSection":{"a":1,"b":2}}"#.utf8)
        let summary = try W7ReportLens.decode(data)
        XCTAssertEqual(summary.privateCloudComputeRequests, 2)
        XCTAssertEqual(summary.modelRequests, 3)
        XCTAssertEqual(summary.sections.map(\.name), ["modelRequests", "otherSection", "privateCloudComputeRequests"])
        XCTAssertEqual(summary.sections.first(where: { $0.name == "otherSection" })?.entryCount, 2)
        XCTAssertTrue(summary.recognizedFunctions.isEmpty)
    }

    func testReportLensSectionCensusForNonArraySections() throws {
        let data = Data(#"{"privateCloudComputeRequests":[],"scalarSection":"hello","numberSection":7}"#.utf8)
        let summary = try W7ReportLens.decode(data)
        XCTAssertEqual(summary.sections.first(where: { $0.name == "scalarSection" })?.entryCount, nil)
        XCTAssertEqual(summary.sections.first(where: { $0.name == "numberSection" })?.entryCount, nil)
    }

    func testReportLensEntryCount() {
        XCTAssertEqual(W7ReportLens.entryCount(of: [1, 2, 3]), 3)
        XCTAssertEqual(W7ReportLens.entryCount(of: ["a": 1, "b": 2]), 2)
        XCTAssertNil(W7ReportLens.entryCount(of: "text"))
        XCTAssertNil(W7ReportLens.entryCount(of: 42))
    }

    func testReportLensRecognizesPhotosCleanUpIdentifier() throws {
        let identifier = W7ReportLensSummary.photosCleanUpIdentifier
        let data = Data(#"{"privateCloudComputeRequests":[],"modelRequests":[{"nested":{"task":"VisualGeneration.PhotosEdit.Infill.1p"}}]}"#.utf8)
        let found = try W7ReportLens.decode(data)
        XCTAssertEqual(found.recognizedFunctions, [identifier])
        let absent = try W7ReportLens.decode(Data(#"{"privateCloudComputeRequests":[],"modelRequests":[{"task":"SomethingElse.1p"}]}"#.utf8))
        XCTAssertTrue(absent.recognizedFunctions.isEmpty)
    }

    func testReportLensRejectsUnrecognizedAndMalformed() {
        XCTAssertThrowsError(try W7ReportLens.decode(Data(#"{"unrelated":[]}"#.utf8))) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .unrecognized)
        }
        XCTAssertThrowsError(try W7ReportLens.decode(Data("{".utf8))) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .malformedJSON)
        }
        XCTAssertThrowsError(try W7ReportLens.decode(Data(#"{"privateCloudComputeRequests":[1]}"#.utf8))) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .invalidRequestList)
        }
    }

    func testReportLensReadRejectsLargeFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 32, count: W7IntelligenceReport.maximumBytes + 1).write(to: url)
        XCTAssertThrowsError(try W7ReportLens.read(url)) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .tooLarge)
        }
    }

    // MARK: - Fault translator

    func testTranslatorMatches32033() {
        let found = W7FaultTranslator.translate("privatecloudcomputed: request failed Code=32033 issuer.apple.com 403")
        XCTAssertEqual(found.map(\.code), [.pcc32033])
        XCTAssertEqual(found.first?.severity, .warning)
        XCTAssertFalse(found.first?.title.isEmpty ?? true)
        XCTAssertFalse(found.first?.detail.isEmpty ?? true)
        XCTAssertFalse(found.first?.evidence.isEmpty ?? true)
        XCTAssertNil(found.first?.uafProgress)
    }

    func testTranslatorDistinguishes1009Variants() {
        let cooldown = W7FaultTranslator.translate("privatecloudcomputed Code=1009 retry-after: 3600")
        XCTAssertEqual(cooldown.map(\.code), [.pcc1009Cooldown])
        XCTAssertEqual(cooldown.first?.severity, .info)
        let quota = W7FaultTranslator.translate("privatecloudcomputed Code=1009 token quota exceeded")
        XCTAssertEqual(quota.map(\.code), [.pcc1009Quota])
        XCTAssertEqual(quota.first?.severity, .warning)
    }

    func testTranslatorMatchesQUICBlocked() {
        let found = W7FaultTranslator.translate("QUIC-BLOCK: apple-relay UDP 443 timed out")
        XCTAssertEqual(found.map(\.code), [.pccQUICBlocked])
        let relayTimeout = W7FaultTranslator.translate("apple-relay UDP timeout, no response")
        XCTAssertEqual(relayTimeout.map(\.code), [.pccQUICBlocked])
    }

    func testTranslatorMatchesGuzzoniMisroute() {
        let found = W7FaultTranslator.translate("siri: guzzoni.apple.com resolved to 198.18.0.5 via proxy")
        XCTAssertEqual(found.map(\.code), [.siriGuzzoniMisroute])
        let direct = W7FaultTranslator.translate("siri: guzzoni.apple.com resolved directly")
        XCTAssertTrue(direct.isEmpty, "A direct guzzoni route is not a misroute")
    }

    func testTranslatorMatchesCHPolicyLock() {
        let found = W7FaultTranslator.translate("no CN region policy on a CH region code device")
        XCTAssertEqual(found.map(\.code), [.ios273CHPolicyLock])
        XCTAssertEqual(found.first?.severity, .error)
    }

    func testTranslatorMatchesSlot266() {
        let found = W7FaultTranslator.translate("ModelCatalog: Personal Translator #266 abort, 0ms")
        XCTAssertEqual(found.map(\.code), [.gestaltSlot266])
    }

    func testTranslatorMatchesUAFProgress() {
        let text = "UnifiedAssetFramework: progressFraction=0.42 ASR ready, NLRouter pending"
        let found = W7FaultTranslator.translate(text)
        XCTAssertEqual(found.map(\.code), [.uafModelAsset])
        XCTAssertEqual(found.first?.severity, .info)
        let progress = found.first?.uafProgress
        XCTAssertNotNil(progress)
        XCTAssertEqual(progress?.progressFraction ?? -1, 0.42, accuracy: 0.001)
        XCTAssertEqual(progress?.components, ["ASR", "NLRouter"])
        XCTAssertFalse(progress?.matchedLines.isEmpty ?? true)
    }

    func testTranslatorUAFProgressClampsFractionAndAllowsMissing() {
        let clamped = W7FaultTranslator.parseUAFProgress("ADAssetManager progressFraction=1.5 done")
        XCTAssertEqual(clamped?.progressFraction ?? -1, 1.0, accuracy: 0.001)
        let missing = W7FaultTranslator.parseUAFProgress("UnifiedAssetFramework: IntelligenceFlow pending")
        XCTAssertNil(missing?.progressFraction)
        XCTAssertEqual(missing?.components, ["IntelligenceFlow"])
        XCTAssertNil(W7FaultTranslator.parseUAFProgress("nothing relevant here"))
    }

    func testTranslatorReturnsEmptyForUnrelatedText() {
        XCTAssertTrue(W7FaultTranslator.translate("all systems nominal, no errors today").isEmpty)
        XCTAssertTrue(W7FaultTranslator.translate("").isEmpty)
    }

    func testTranslatorSampleLogTriggersSixRules() {
        let found = W7FaultTranslator.translate(W7FaultTranslator.sampleLog)
        XCTAssertEqual(
            Set(found.map(\.code)),
            [.pcc32033, .pccQUICBlocked, .siriGuzzoniMisroute, .gestaltSlot266, .uafModelAsset, .ios273CHPolicyLock])
        XCTAssertEqual(found.count, 6, "The sample must trigger exactly six rules")
    }

    // MARK: - cdn-cgi/trace parsing

    func testTraceParseExtractsIPAndCountry() {
        let parsed = W7EgressProbe.parseTrace("fl=1f\nip=1.2.3.4\nloc=US\ntls=TLSv1.3\n")
        XCTAssertEqual(parsed.ip, "1.2.3.4")
        XCTAssertEqual(parsed.country, "US")
    }

    func testTraceParseRejectsInvalidIP() {
        let parsed = W7EgressProbe.parseTrace("ip=999.1.1.1\nloc=US\n")
        XCTAssertNil(parsed.ip)
        XCTAssertEqual(parsed.country, "US")
        let empty = W7EgressProbe.parseTrace("no equals here\n")
        XCTAssertNil(empty.ip)
        XCTAssertNil(empty.country)
    }

    func testTraceHostsAndQUICHostsAreDocumented() {
        XCTAssertEqual(W7EgressProbe.traceHosts, ["www.cloudflare.com", "one.one.one.one"])
        XCTAssertEqual(W7EgressProbe.quicHosts, ["cp4.cloudflare.com", "apple-relay.fastly-edge.com"])
        XCTAssertEqual(W7EgressProbe.tlsHosts.count, 9)
        XCTAssertTrue(W7EgressProbe.tlsHosts.contains("guzzoni.apple.com"))
    }

    // MARK: - TLS MitM hints

    func testTLSMitMHintDetection() {
        XCTAssertTrue(W7EgressProbe.possibleMitM(subjects: ["Charles Proxy CA (TEST)"]))
        XCTAssertTrue(W7EgressProbe.possibleMitM(subjects: ["Some Leaf", "Proxyman Root CA"]))
        XCTAssertTrue(W7EgressProbe.possibleMitM(subjects: ["Clash MitM Root"]))
        XCTAssertFalse(W7EgressProbe.possibleMitM(subjects: ["guzzoni.apple.com", "Apple Public EV Server ECC CA 1 - G1"]))
        XCTAssertFalse(W7EgressProbe.possibleMitM(subjects: []))
    }

    // MARK: - Registration and catalog wiring

    func testRegistrationHasThreeItems() {
        XCTAssertEqual(W7AppleLensRegistration.viewType, "W7AppleLensCard")
        XCTAssertEqual(W7AppleLensRegistration.items.map(\.id), ["w7.reportLens", "w7.faultTranslator", "w7.egressProbe"])
        XCTAssertEqual(W7AppleLensRegistration.allIDs.count, 3)
        for item in W7AppleLensRegistration.items {
            XCTAssertEqual(item.category, .deviceDiagnostics)
            XCTAssertEqual(item.viewType, "W7AppleLensCard")
            XCTAssertFalse(item.chineseTitle.isEmpty)
            XCTAssertFalse(item.englishTitle.isEmpty)
            XCTAssertFalse(item.description.isEmpty)
        }
    }

    func testCatalogHasThreeNewPages() {
        for id in ["page.reportLens", "page.faultTranslator", "page.egressProbe"] {
            guard let item = FeatureCatalog.pageItems.first(where: { $0.id == id }) else {
                XCTFail("Missing catalog page \(id)")
                continue
            }
            XCTAssertEqual(item.kind, .page)
            XCTAssertEqual(item.category, .deviceDiagnostics)
            XCTAssertEqual(item.destination, .diagnostics)
            XCTAssertFalse(item.chineseName.isEmpty)
            XCTAssertFalse(item.chineseDescription.isEmpty)
            XCTAssertFalse(item.symbol.isEmpty)
            XCTAssertNil(item.riskLevel)
        }
        // The merged offline report counter is a different feature:
        // it must still exist exactly once, not duplicated here.
        XCTAssertEqual(
            FeatureCatalog.pageItems.filter { $0.id == "page.intelligenceReport" }.count, 1)
    }
}
