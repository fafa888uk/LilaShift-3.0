// SPDX-License-Identifier: GPL-3.0-only
// W12 upstream pairing guide tests (LilaShift 5.0.0).
//
// Content checks run against the guide keys (English sentences),
// not localized output, so they hold in any locale. The keys
// themselves are pinned to Localizable.xcstrings by
// LocalizationTests.test_w12_guide_keys_exist (Python suite).
import XCTest

@testable import GestaltX

final class W12PairingGuideTests: XCTestCase {

    // MARK: - Honesty invariants

    func testGuidesDoNotClaimToPerformPairingOrCapture() {
        XCTAssertFalse(W12PairingGuide.performsPairing, "LilaShift has no pairing backend")
        XCTAssertFalse(W12PairingGuide.performsCapture, "LilaShift has no capture backend")
        XCTAssertEqual(W12PairingGuide.upstreamVersion, "1.1.1")
        XCTAssertEqual(W12PairingGuide.upstreamAuthor, "huamidev")
    }

    func testBothGuidesExistWithFiveStepsEach() {
        XCTAssertEqual(W12PairingGuide.all.count, 2)
        XCTAssertEqual(W12PairingGuide.pairing.steps.count, 5)
        XCTAssertEqual(W12PairingGuide.capture.steps.count, 5)
        for guide in W12PairingGuide.all {
            XCTAssertFalse(guide.titleKey.isEmpty, "Missing title key for \(guide.id)")
            XCTAssertFalse(guide.introKey.isEmpty, "Missing intro key for \(guide.id)")
            XCTAssertFalse(guide.footerKey.isEmpty, "Missing footer key for \(guide.id)")
            XCTAssertEqual(
                Set(guide.steps.map(\.id)).count, guide.steps.count,
                "Step ids must be unique in \(guide.id)")
            for step in guide.steps {
                XCTAssertFalse(step.titleKey.isEmpty, "Missing title key for \(step.id)")
                XCTAssertFalse(step.bodyKey.isEmpty, "Missing body key for \(step.id)")
            }
        }
    }

    // MARK: - Pairing guide matches GestaltX v1.1.1

    func testPairingGuideFollowsUpstreamV111Flow() {
        let steps = W12PairingGuide.pairing.steps
        // Upstream DeviceConnectionView: Start Pairing first, then
        // Developer Mode, then Pair with GestaltX, then the
        // 6-digit code, then the saved pairing record.
        XCTAssertTrue(steps[0].titleKey.contains("Start pairing"))
        XCTAssertTrue(steps[0].bodyKey.contains("Tools"))
        XCTAssertTrue(steps[0].bodyKey.contains("Device Pairing"))
        XCTAssertTrue(steps[0].bodyKey.contains("Start Pairing"))
        XCTAssertTrue(steps[0].bodyKey.contains("GestaltX"))
        XCTAssertEqual(steps[1].titleKey, "Privacy & Security → Developer Mode")
        XCTAssertTrue(steps[1].bodyKey.contains("Settings"))
        XCTAssertTrue(steps[2].titleKey.contains("Pair with GestaltX"))
        XCTAssertTrue(steps[3].bodyKey.contains("6-digit"))
        XCTAssertTrue(steps[3].bodyKey.contains("Dynamic Island"))
        XCTAssertTrue(steps[4].bodyKey.contains("pairing record"))
        XCTAssertTrue(steps[4].bodyKey.contains("missing"))
        // The intro names the upstream release and states plainly
        // that pairing runs there, not in LilaShift.
        XCTAssertTrue(W12PairingGuide.pairing.introKey.contains("v1.1.1"))
        XCTAssertTrue(W12PairingGuide.pairing.introKey.contains("not in LilaShift"))
    }

    func testPairingGuideFlagsExternalToolSteps() {
        let steps = W12PairingGuide.pairing.steps
        // Only the first step needs another app (upstream
        // GestaltX); the rest are hand steps on this iPhone or
        // checks in the upstream app.
        XCTAssertTrue(steps[0].needsExternalTool)
        XCTAssertFalse(steps[1].needsExternalTool)
        XCTAssertFalse(steps[2].needsExternalTool)
        XCTAssertFalse(steps[3].needsExternalTool)
        XCTAssertFalse(steps[4].needsExternalTool)
    }

    // MARK: - Capture guide matches GestaltX v1.1.1

    func testCaptureGuideFollowsUpstreamV111Flow() {
        let steps = W12PairingGuide.capture.steps
        // Upstream NotificationCaptureView: pair first, then the
        // LocalDevVPN loopback tunnel, then Start Capture, trigger
        // a notification while capturing, then stop and review.
        XCTAssertEqual(steps[0].titleKey, "Pair this iPhone once")
        XCTAssertTrue(steps[0].bodyKey.contains("pairing record"))
        XCTAssertEqual(steps[1].titleKey, "Open LocalDevVPN")
        XCTAssertTrue(steps[1].bodyKey.contains("loopback"))
        XCTAssertTrue(steps[1].bodyKey.contains("49152"))
        XCTAssertTrue(steps[1].bodyKey.contains("proxy VPN"))
        XCTAssertEqual(steps[2].titleKey, "Start Capture")
        XCTAssertTrue(steps[2].bodyKey.contains("App Audio Library"))
        XCTAssertTrue(steps[2].bodyKey.contains("Capture Notification Sounds"))
        XCTAssertTrue(steps[3].bodyKey.contains("notification"))
        XCTAssertTrue(steps[3].bodyKey.contains("while capturing"))
        XCTAssertEqual(steps[4].titleKey, "Stop Capture")
        XCTAssertTrue(steps[4].bodyKey.contains("Library/Sounds"))
        XCTAssertTrue(steps[4].bodyKey.contains("system default"))
        // Release notes: apps missing from the audio library use
        // the capture to obtain their notification-sound paths.
        XCTAssertTrue(W12PairingGuide.capture.footerKey.contains("audio library"))
        XCTAssertTrue(W12PairingGuide.capture.footerKey.contains("notification-sound paths"))
        XCTAssertTrue(W12PairingGuide.capture.introKey.contains("system log"))
        XCTAssertTrue(W12PairingGuide.capture.introKey.contains("not in LilaShift"))
    }

    func testCaptureGuideFlagsExternalToolSteps() {
        let steps = W12PairingGuide.capture.steps
        // LocalDevVPN (step 2) and the upstream app's capture
        // screen (step 3) need another app; pairing first,
        // triggering a notification and reviewing are not tools.
        XCTAssertFalse(steps[0].needsExternalTool)
        XCTAssertTrue(steps[1].needsExternalTool)
        XCTAssertTrue(steps[2].needsExternalTool)
        XCTAssertFalse(steps[3].needsExternalTool)
        XCTAssertFalse(steps[4].needsExternalTool)
    }

    // MARK: - Catalog wiring

    func testCatalogPagesExistWithCorrectCategoryAndDestination() {
        guard let pairing = FeatureCatalog.pageItems.first(where: { $0.id == "page.devicePairingGuide" }),
              let capture = FeatureCatalog.pageItems.first(where: { $0.id == "page.notificationSoundCaptureGuide" }) else {
            XCTFail("Missing W12 catalog pages")
            return
        }
        for item in [pairing, capture] {
            XCTAssertEqual(item.kind, .page, "\(item.id) must be a page, not a preset")
            XCTAssertEqual(item.category, .deviceDiagnostics, "\(item.id) has the wrong category")
            XCTAssertEqual(item.destination, .officialTools, "\(item.id) has the wrong destination")
            XCTAssertNil(item.riskLevel, "Page item \(item.id) must not carry a risk level")
            XCTAssertFalse(item.chineseName.isEmpty, "Missing title for \(item.id)")
            XCTAssertFalse(item.chineseDescription.isEmpty, "Missing subtitle for \(item.id)")
            XCTAssertFalse(item.symbol.isEmpty, "Missing symbol for \(item.id)")
        }
        XCTAssertEqual(FeatureCatalog.pageItems.count, 45)
        XCTAssertEqual(FeatureCatalog.allItems.count, 91)
    }

    func testGuideViewConstructsForBothGuides() {
        // Construction is the check: a wrong guide type or a
        // missing init would not compile. Nothing is rendered.
        let pairingView = W12PairingGuideView(guide: W12PairingGuide.pairing)
        let captureView = W12PairingGuideView(guide: W12PairingGuide.capture)
        XCTAssertEqual(pairingView.guide.id, "pairing")
        XCTAssertEqual(captureView.guide.id, "capture")
    }
}
