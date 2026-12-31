// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import GestaltX

final class W7IntelligenceReportTests: XCTestCase {
    func testCountZeroDoesNotMeanMissing() throws {
        let summary = try W7IntelligenceReport.decode(Data(#"{"privateCloudComputeRequests":[]}"#.utf8))
        XCTAssertEqual(summary.privateCloudComputeRequests, 0)
        XCTAssertNil(summary.modelRequests)
    }

    func testOnlyCountsRecognizedTopLevelSections() throws {
        let data = Data(#"{"modelRequests":[{},{"nested":{"privateCloudComputeRequests":[{}]}}],"privateCloudComputeRequests":[{}]}"#.utf8)
        let summary = try W7IntelligenceReport.decode(data)
        XCTAssertEqual(summary.privateCloudComputeRequests, 1)
        XCTAssertEqual(summary.modelRequests, 2)
    }

    func testRejectsWrongShapeInsteadOfShowingSuccess() {
        XCTAssertThrowsError(try W7IntelligenceReport.decode(Data(#"{"privateCloudComputeRequests":[1]}"#.utf8))) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .invalidRequestList)
        }
        XCTAssertThrowsError(try W7IntelligenceReport.decode(Data(#"{"unrelated":[]}"#.utf8))) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .unrecognized)
        }
        XCTAssertThrowsError(try W7IntelligenceReport.decode(Data("{".utf8))) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .malformedJSON)
        }
    }

    func testExplicitModelLocationAndMetadataCorrelationDoNotDoubleCount() throws {
        let input = Data(#"""
        {
          "privateCloudComputeRequests": [
            {"modelRequestIdentifier":"match","attestations":["sample"]},
            {"parentRequestId":"conflict"}
          ],
          "modelRequests": [
            {"identifier":"match"},
            {"executionEnvironment":"PrivateCloudCompute"},
            {"executionEnvironment":"OnDevice"},
            {"identifier":"conflict","executionEnvironment":"OnDevice"},
            {"pipelineKind":"not-pcc-verified"}, {}
          ],
          "requests":[{},{}], "events":[{}]
        }
        """#.utf8)
        let report = try W7IntelligenceReport.decode(input)
        XCTAssertEqual(report.modelRequests, 6)
        XCTAssertEqual(report.privateCloudComputeRequests, 2)
        XCTAssertEqual(report.details.onDeviceCount, 1)
        XCTAssertEqual(report.details.pccCount, 2)
        XCTAssertEqual(report.details.unknownCount, 3)
        XCTAssertTrue(report.details.preview.first?.isPCC == true)
        XCTAssertFalse(report.details.compatibility)
    }

    func testCountsExportCannotExposeSourceDataOrMasqueradeAsSystemReport() throws {
        let data = Data(#"{"modelRequests":[{"identifier":"private-id","prompt":"private-question","useCase":"private-case","timestamp":1700000000}],"countryCode":"JP"}"#.utf8)
        let summary = try W7IntelligenceReport.decode(data)
        let export = try summary.exportedCounts()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: export) as? [String: Any])
        XCTAssertEqual(Set(object.keys), Set(["format", "compatibilityInput", "modelRecords", "modelCloud", "modelLocal", "modelUnknown"]))
        XCTAssertEqual(object["modelUnknown"] as? Int, 1)
        XCTAssertNil(object["cloudMetadataRecords"])
        let output = String(decoding: export, as: UTF8.self)
        for token in ["private-id", "private-question", "private-case", "1700000000", "JP"] {
            XCTAssertFalse(output.contains(token))
        }
        XCTAssertThrowsError(try W7IntelligenceReport.decode(export)) {
            XCTAssertEqual($0 as? W7IntelligenceReport.Failure, .summaryOnly)
        }
    }

    func testReportCompatibilityNeedsEvidenceAndLimitsLocalPreview() throws {
        let records = Array(repeating: ["executionEnvironment": "OnDevice"], count: 21)
        for source in [try JSONSerialization.data(withJSONObject: ["requests": records]),
                       try JSONSerialization.data(withJSONObject: records)] {
            let report = try W7IntelligenceReport.decode(source)
            XCTAssertTrue(report.details.compatibility)
            XCTAssertEqual(report.details.onDeviceCount, 21)
            XCTAssertEqual(report.details.preview.count, 20)
        }
        XCTAssertThrowsError(try W7IntelligenceReport.decode(Data(#"{"events":[{}]}"#.utf8)))
        XCTAssertThrowsError(try W7IntelligenceReport.decode(Data(#"{"modelRequests":null}"#.utf8)))
    }

    func testLargeAttestationFileUsesDedicatedReaderNotGenericTreeWalk() throws {
        let payload = String(repeating: "x", count: W7ReportLens.maximumBytes)
        let data = try JSONSerialization.data(withJSONObject: ["privateCloudComputeRequests":[["attestations":[payload]]]])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        XCTAssertEqual(try W7IntelligenceReport.read(url).privateCloudComputeRequests, 1)
        XCTAssertThrowsError(try W7ReportLens.read(url)) {
            XCTAssertEqual($0 as? W7IntelligenceReport.Failure, .tooLarge)
        }
    }

    func testReadRejectsLargeFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 32, count: W7IntelligenceReport.maximumBytes + 1).write(to: url)
        XCTAssertThrowsError(try W7IntelligenceReport.read(url)) { error in
            XCTAssertEqual(error as? W7IntelligenceReport.Failure, .tooLarge)
        }
    }
}
