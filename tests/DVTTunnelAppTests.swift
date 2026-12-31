// SPDX-License-Identifier: GPL-3.0-only
// Tunnel-jump selector contract (2026-12-22): eight apps plus
// manual and built-in, verified jump URLs, guidance present.
import XCTest
import NetworkExtension
@testable import GestaltX

final class DVTTunnelAppTests: XCTestCase {
    func testInterruptionUsesOnlyTheSelectedChannel() {
        for channel in DVTTunnelApp.allCases where channel != .localDevVPN {
            XCTAssertFalse(channel.serviceInterruption.contains("LocalDevVPN"))
            if channel != .builtIn {
                XCTAssertTrue(channel.serviceInterruption.contains(channel.displayName))
            }
        }
    }

    func testActiveBuiltInProfileOutranksStalePickerWithoutOverwritingIt() {
        for selected in DVTTunnelApp.allCases {
            XCTAssertEqual(DVTTunnelApp.effective(preferred: selected, loopback: nil), selected)
            XCTAssertEqual(DVTTunnelApp.effective(preferred: selected, loopback: .disconnected), selected)
            XCTAssertEqual(DVTTunnelApp.effective(preferred: selected, loopback: .invalid), selected)
            for status: NEVPNStatus in [.connecting, .connected, .reasserting, .disconnecting] {
                XCTAssertEqual(DVTTunnelApp.effective(preferred: selected, loopback: status), .builtIn)
            }
        }
    }

    func testLoopbackNeedsIndependentServiceAndPairingEvidence() {
        XCTAssertEqual(DVTChannelEvidence.status(system: .connected, service: false, verified: false), .needsService)
        XCTAssertEqual(DVTChannelEvidence.status(system: .connected, service: true, verified: false), .needsPairing)
        XCTAssertEqual(DVTChannelEvidence.status(system: .connected, service: true, verified: true), .ready)
        XCTAssertEqual(DVTChannelEvidence.status(system: .disconnected, service: true, verified: true), .off)
        XCTAssertEqual(DVTChannelEvidence.status(system: .invalid, service: true, verified: true), .off)
        XCTAssertEqual(DVTChannelEvidence.status(system: .reasserting, service: true, verified: true), .changing)
        XCTAssertEqual(DVTChannelEvidence.status(system: .connecting, service: true, verified: false), .changing)
        XCTAssertEqual(DVTChannelEvidence.status(system: .disconnecting, service: true, verified: true), .changing)
        XCTAssertEqual(DVTChannelEvidence.status(system: nil, service: true, verified: true), .ready)
        for state in [DVTChannelEvidence.off, .changing, .needsService, .needsPairing, .ready] {
            XCTAssertFalse(state.title.contains("LocalDevVPN"))
        }
    }

    func testServiceRecheckCannotGetStuckOnOldDiscoveredPort() {
        let standard = DVTLoopbackEndpoint.port
        XCTAssertEqual(DVTVPNProbe.probeOrder(cached: standard), [standard])
        XCTAssertEqual(DVTVPNProbe.probeOrder(cached: 0), [standard])
        XCTAssertEqual(DVTVPNProbe.probeOrder(cached: 49160), [49160, standard])
    }

    func testAllCasesPresent() {
        XCTAssertEqual(DVTTunnelApp.allCases.count, 10)
        XCTAssertEqual(Set(DVTTunnelApp.allCases.map(\.rawValue)).count, 10)
    }

    func testJumpURLs() {
        XCTAssertEqual(DVTTunnelApp.shadowrocket.openURLString, "shadowrocket://connect")
        XCTAssertEqual(DVTTunnelApp.surge.openURLString, "surge:///start")
        XCTAssertEqual(DVTTunnelApp.loon.openURLString, "loon://on")
        XCTAssertEqual(DVTTunnelApp.stash.openURLString, "stash://start")
        XCTAssertEqual(DVTTunnelApp.egern.openURLString, "egern:/start")
        XCTAssertEqual(DVTTunnelApp.quantumultX.openURLString, "quantumult-x://")
        XCTAssertEqual(DVTTunnelApp.singBox.openURLString, "sing-box://")
        XCTAssertNil(DVTTunnelApp.manual.openURLString)
        XCTAssertNil(DVTTunnelApp.builtIn.openURLString)
    }

    func testGuidanceNonEmpty() {
        for app in DVTTunnelApp.allCases {
            XCTAssertFalse(app.guidance.isEmpty, app.rawValue)
            XCTAssertFalse(app.displayName.isEmpty, app.rawValue)
        }
    }

    func testUnknownRawValueFallsBack() {
        XCTAssertNil(DVTTunnelApp(rawValue: "bogus"))
    }

    func testPackageDefaults() {
        // Full (extension bundled) defaults to the built-in
        // loopback; Free defaults to Shadowrocket, never to a
        // delisted app or to a route it cannot run.
        XCTAssertEqual(DVTTunnelApp.defaultForPackage(hasTunnelExtension: true), .builtIn)
        XCTAssertEqual(DVTTunnelApp.defaultForPackage(hasTunnelExtension: false), .shadowrocket)
    }

    func testResolveNeverTouchedPickerGetsPackageDefault() {
        XCTAssertEqual(DVTTunnelApp.resolve(storedRawValue: nil, hasTunnelExtension: true), .builtIn)
        XCTAssertEqual(DVTTunnelApp.resolve(storedRawValue: nil, hasTunnelExtension: false), .shadowrocket)
    }

    func testResolveStoredChoiceAlwaysWins() {
        // A choice stored by any earlier version is respected
        // on both package types — the new defaults only reach
        // users who never touched the picker.
        for app in DVTTunnelApp.allCases {
            XCTAssertEqual(DVTTunnelApp.resolve(storedRawValue: app.rawValue, hasTunnelExtension: true), app)
            XCTAssertEqual(DVTTunnelApp.resolve(storedRawValue: app.rawValue, hasTunnelExtension: false), app)
        }
        // Unknown stored values keep the historical fallback.
        XCTAssertEqual(DVTTunnelApp.resolve(storedRawValue: "bogus", hasTunnelExtension: true), .localDevVPN)
        XCTAssertEqual(DVTTunnelApp.resolve(storedRawValue: "bogus", hasTunnelExtension: false), .localDevVPN)
    }

    func testDisplayOrder() {
        let full = DVTTunnelApp.displayOrder(hasTunnelExtension: true)
        XCTAssertEqual(full.first, .builtIn)
        XCTAssertEqual(full.count, DVTTunnelApp.allCases.count)
        XCTAssertEqual(Set(full), Set(DVTTunnelApp.allCases))
        XCTAssertEqual(DVTTunnelApp.displayOrder(hasTunnelExtension: false), DVTTunnelApp.allCases)
    }
}
