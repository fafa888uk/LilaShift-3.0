import Foundation
import XCTest
@testable import GestaltX

/// Offline tests for the supervision audit (A6, Erosion-CN
/// ConfigView): the fake-supervision detector must recognise a
/// residue file (only IsSupervised + OrganizationName) and must
/// never classify a genuine MDM enrollment as fake. No device is
/// needed: the pure `isGenuineMDMCloudConfiguration` predicate is
/// tested directly.
final class SupervisionAuditTests: XCTestCase {
    private func dict(_ pairs: [String: Any]) -> NSDictionary {
        NSDictionary(dictionary: pairs)
    }

    func testFakeResidueIsNotGenuineMDM() {
        XCTAssertFalse(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "OrganizationName": "Test Org",
        ])))
    }

    func testEmptyConfigurationIsNotGenuineMDM() {
        XCTAssertFalse(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([:])))
    }

    func testSupervisedOnlyIsNotGenuineMDM() {
        XCTAssertFalse(SupervisionAudit.isGenuineMDMCloudConfiguration(dict(["IsSupervised": true])))
    }

    func testConfigurationURLMakesItGenuineMDM() {
        XCTAssertTrue(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "OrganizationName": "Test Org",
            "ConfigurationURL": "https://mdm.example.com/enroll",
        ])))
    }

    func testAnchorCertificatesMakeItGenuineMDM() {
        XCTAssertTrue(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "AnchorCertificates": [Data([1, 2, 3])],
        ])))
    }

    func testAnyExtraKeyMakesItGenuineMDM() {
        // Fail-closed: an unknown key means the file is not the
        // known fake residue shape, so it must never be deleted.
        XCTAssertTrue(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "OrganizationName": "Test Org",
            "SomeFutureKey": "value",
        ])))
    }

    func testConfigurationSourceMakesItGenuineMDM() {
        XCTAssertTrue(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "ConfigurationSource": "MDM",
        ])))
    }

    func testSupervisorHostCertificatesMakeItGenuineMDM() {
        XCTAssertTrue(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "SupervisorHostCertificates": [Data([4, 5, 6])],
        ])))
    }

    func testPostSetupProfileMakesItGenuineMDM() {
        XCTAssertTrue(SupervisionAudit.isGenuineMDMCloudConfiguration(dict([
            "IsSupervised": true,
            "PostSetupProfileWasInstalled": true,
        ])))
    }
}

/// Source contract for the residue cleanup (P1-4): the deletion
/// must run while holding the device-access lease, not behind the
/// lexical path check a SystemGroup path can never pass. The
/// contract is scoped to `cleanFakeResidue`, the last function in
/// the file; `audit()`'s discarded best-effort grant is P2 scope.
final class SupervisionAuditAccessContractTests: XCTestCase {
    func testCleanFakeResidueDeletesUnderLeaseWithoutLexicalGate() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("LilaShift/SupervisionAudit.swift"),
                              encoding: .utf8)
        guard let start = text.range(of: "static func cleanFakeResidue") else {
            XCTFail("SupervisionAudit.cleanFakeResidue not found")
            return
        }
        let code = String(text[start.lowerBound...])
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertFalse(code.contains("ContainerAccess.grantAccess"),
                       "cleanFakeResidue must not gate on the lexical path check")
        XCTAssertTrue(code.contains("GXCustomizationAccess.withLease(for:"),
                      "cleanFakeResidue must delete while holding a lease")
    }
}
