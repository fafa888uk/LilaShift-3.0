import XCTest
@testable import GestaltX

/// CapabilityGate pins: the three-state mapping is fixed once, so
/// no surface can re-derive its own availability rule. Uncertain
/// probes never map to blocked; fixable states are prerequisites.
final class CapabilityGateTests: XCTestCase {

    func testCompatibilityMapping() {
        XCTAssertEqual(CapabilityGate.map(.nativeSupported, unsupportedReason: "x"), .available)
        XCTAssertEqual(CapabilityGate.map(.enabled, unsupportedReason: "x"), .available)
        XCTAssertEqual(CapabilityGate.map(.modifiable, unsupportedReason: "x"), .available)
        XCTAssertEqual(CapabilityGate.map(.unsupported, unsupportedReason: "past the line"),
                       .blocked(reason: "past the line"))
        // Uncertain probes stay tappable: available without a
        // prerequisite, prerequisite when the caller names one.
        XCTAssertEqual(CapabilityGate.map(.unverified, unsupportedReason: "x"), .available)
        XCTAssertEqual(CapabilityGate.map(.readFailed, unsupportedReason: "x",
                                          uncertainPrerequisite: .importToken),
                       .needsPrerequisite(.importToken))
    }

    func testAnnotationMapping() {
        XCTAssertEqual(CapabilityGate.map(.available, unavailableReason: "x"), .available)
        XCTAssertEqual(CapabilityGate.map(.experimental, unavailableReason: "x"), .available)
        XCTAssertEqual(CapabilityGate.map(.unavailable, unavailableReason: "no channel"),
                       .blocked(reason: "no channel"))
        XCTAssertEqual(CapabilityGate.map(.undetermined, unavailableReason: "x"), .available)
    }

    func testTokenMapping() {
        XCTAssertEqual(CapabilityGate.mapToken(.usable), .available)
        XCTAssertEqual(CapabilityGate.mapToken(.notNeeded), .available)
        XCTAssertEqual(CapabilityGate.mapToken(.notNeededForSigning), .available)
        XCTAssertEqual(CapabilityGate.mapToken(.unchecked), .available)
        XCTAssertEqual(CapabilityGate.mapToken(.notImported), .needsPrerequisite(.importToken))
        XCTAssertEqual(CapabilityGate.mapToken(.stale), .needsPrerequisite(.importToken))
        // Partial coverage is neutral in the one token-health
        // table (HomeTokenStatus.isHealthy): the token is live,
        // importing another is not the remedy, so the gate must
        // not re-derive it as an import prerequisite.
        XCTAssertEqual(CapabilityGate.mapToken(.partial(coveredCount: 1)), .available)
    }

    func testTunnelGroupFallsTogether() {
        let verdicts = CapabilitySigningGate.tunnelVerdicts(packetTunnelAvailable: false,
                                                            isFreePackage: true)
        XCTAssertEqual(Set(verdicts.map(\.featureID)),
                       Set(CapabilitySigningGate.tunnelGroupFeatureIDs))
        for verdict in verdicts {
            XCTAssertEqual(verdict.state, .needsPrerequisite(.replaceCertificate))
            XCTAssertFalse(verdict.evidence.isEmpty)
        }
        let ok = CapabilitySigningGate.tunnelVerdicts(packetTunnelAvailable: true,
                                                      isFreePackage: false)
        XCTAssertTrue(ok.allSatisfy { $0.state == .available })
    }

    func testRemovedFeatureIsRegistered() {
        XCTAssertTrue(CapabilityGate.isRemoved("page.siriLLM"))
        XCTAssertFalse(CapabilityGate.isRemoved("page.appGlass"))
    }

    func testHardLineLookup() {
        XCTAssertEqual(CapabilityHardLines.line(forFeature: "page.appGlass")?.id, "file-channel-window")
        // The PosterBoard write window is registered on the
        // page that writes the wallpaper library, not on the
        // preview-only studio.
        XCTAssertEqual(CapabilityHardLines.line(forFeature: "page.posterBoard")?.id, "posterboard-write-window")
        XCTAssertNil(CapabilityHardLines.line(forFeature: "page.wallpaperStudio"))
        XCTAssertNil(CapabilityHardLines.line(forFeature: "page.signingHealth"))
    }

    func testFingerprintKeysAreStable() {
        XCTAssertEqual(CapabilityContextFingerprint.tokenKey(.partial(coveredCount: 2)), "partial-2")
        XCTAssertEqual(CapabilityContextFingerprint.signingKey(.randomBundle), "randomBundle")
    }
}
