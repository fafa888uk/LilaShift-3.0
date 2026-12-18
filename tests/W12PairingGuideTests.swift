// SPDX-License-Identifier: GPL-3.0-only
// W12 pairing & capture guide tests (LilaShift 5.0.0;
// rewritten 55000020 for LilaShift's own flows).
//
// Content checks run against the guide keys (English sentences),
// not localized output, so they hold in any locale. The keys
// themselves are pinned to Localizable.xcstrings by
// LocalizationTests.test_w12_guide_keys_exist (Python suite).
import XCTest

@testable import GestaltX

final class W12PairingGuideTests: XCTestCase {

    // MARK: - Honesty invariants

    func testGuidesMatchWhatLilaShiftActuallyPerforms() {
        // Pairing is LilaShift's own (DVTPort pairable host +
        // DVTPairingStore); capture's log channel is not yet
        // available in the bundled FFI, so performsCapture
        // stays false until openLogStream really opens it.
        XCTAssertTrue(W12PairingGuide.performsPairing, "LilaShift pairs this device itself (DVTPort)")
        XCTAssertFalse(W12PairingGuide.performsCapture, "The device log channel is not available in the bundled FFI yet")
    }

    func testGuidesNeverSendTheUserToUpstreamGestaltX() {
        // Brand audit A-1/A-2 closure: no guide string may
        // direct the user to the upstream app or claim the
        // flow runs outside LilaShift.
        for guide in W12PairingGuide.all {
            let keys = [guide.titleKey, guide.introKey, guide.footerKey]
                + guide.steps.flatMap { [$0.titleKey, $0.bodyKey] }
            for key in keys {
                XCTAssertFalse(key.contains("GestaltX"), "Guide \(guide.id) still names the upstream app: \(key)")
                XCTAssertFalse(key.contains("upstream"), "Guide \(guide.id) still points upstream: \(key)")
                XCTAssertFalse(key.contains("not in LilaShift"), "Guide \(guide.id) still disclaims its own flow: \(key)")
            }
        }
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

    // MARK: - Pairing guide matches LilaShift's DVTPort flow

    func testPairingGuideFollowsLilaShiftFlow() {
        let steps = W12PairingGuide.pairing.steps
        // DVTPort flow: start on the DVT Virtual Location page,
        // then Developer Mode, then Pair with App → LilaShift,
        // then the 6-digit code, then the Keychain record.
        XCTAssertTrue(steps[0].titleKey.contains("Start pairing in LilaShift"))
        XCTAssertTrue(steps[0].bodyKey.contains("DVT Virtual Location"))
        XCTAssertTrue(steps[0].bodyKey.contains("Pair with This Device"))
        XCTAssertEqual(steps[1].titleKey, "Privacy & Security → Developer Mode")
        XCTAssertTrue(steps[1].bodyKey.contains("Settings"))
        XCTAssertTrue(steps[2].titleKey.contains("Pair with App"))
        XCTAssertTrue(steps[2].bodyKey.contains("choose LilaShift"))
        XCTAssertTrue(steps[3].bodyKey.contains("6-digit"))
        XCTAssertTrue(steps[3].bodyKey.contains("Dynamic Island"))
        XCTAssertTrue(steps[4].bodyKey.contains("pairing record"))
        XCTAssertTrue(steps[4].bodyKey.contains("Keychain"))
        XCTAssertTrue(W12PairingGuide.pairing.introKey.contains("Pairing runs in LilaShift"))
        XCTAssertTrue(W12PairingGuide.pairing.footerKey.contains("Forget Pairing"))
    }

    func testPairingGuideFlagsExternalToolSteps() {
        // No step needs another app: pairing runs in LilaShift
        // and Settings; the LocalDevVPN tunnel matters for the
        // device services afterwards, not for pairing itself.
        for step in W12PairingGuide.pairing.steps {
            XCTAssertFalse(step.needsExternalTool, "\(step.id) must not need an external tool")
        }
    }

    // MARK: - Capture guide matches LilaShift's capture flow

    func testCaptureGuideFollowsLilaShiftFlow() {
        let steps = W12PairingGuide.capture.steps
        // Capture flow: pair first, then the LocalDevVPN
        // loopback tunnel, then open the capture page from the
        // App Audio Library, start capture, then stop and
        // review.
        XCTAssertEqual(steps[0].titleKey, "Pair this iPhone once")
        XCTAssertTrue(steps[0].bodyKey.contains("pairing record"))
        XCTAssertEqual(steps[1].titleKey, "Open LocalDevVPN")
        XCTAssertTrue(steps[1].bodyKey.contains("loopback"))
        XCTAssertTrue(steps[1].bodyKey.contains("49152"))
        XCTAssertTrue(steps[1].bodyKey.contains("proxy VPN"))
        XCTAssertEqual(steps[2].titleKey, "Open Capture Notification Sounds")
        XCTAssertTrue(steps[2].bodyKey.contains("App Audio Library"))
        XCTAssertEqual(steps[3].titleKey, "Start Capture")
        XCTAssertTrue(steps[3].bodyKey.contains("device log service"))
        XCTAssertEqual(steps[4].titleKey, "Stop Capture")
        XCTAssertTrue(steps[4].bodyKey.contains("while capture is running") || steps[4].bodyKey.contains("While capture is running"))
        XCTAssertTrue(steps[4].bodyKey.contains("Library/Sounds"))
        XCTAssertTrue(steps[4].bodyKey.contains("system default"))
        XCTAssertTrue(W12PairingGuide.capture.footerKey.contains("audio library"))
        XCTAssertTrue(W12PairingGuide.capture.footerKey.contains("notification-sound paths"))
        XCTAssertTrue(W12PairingGuide.capture.introKey.contains("system log"))
    }

    func testCaptureGuideStatesTheLogChannelLimit() {
        // The guide must not promise end-to-end capture while
        // the FFI log channel is missing: the intro and the
        // Start Capture step both state the limit.
        XCTAssertTrue(W12PairingGuide.capture.introKey.contains("log channel is not yet available"))
        XCTAssertTrue(W12PairingGuide.capture.steps[3].bodyKey.contains("records nothing"))
        XCTAssertTrue(W12PairingGuide.capture.footerKey.contains("once the log channel is available"))
    }

    func testCaptureGuideFlagsExternalToolSteps() {
        let steps = W12PairingGuide.capture.steps
        // Only LocalDevVPN (step 2) is another app; pairing,
        // opening the capture page, starting/stopping and
        // triggering a notification all happen in LilaShift
        // or by hand.
        XCTAssertFalse(steps[0].needsExternalTool)
        XCTAssertTrue(steps[1].needsExternalTool)
        XCTAssertFalse(steps[2].needsExternalTool)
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
        XCTAssertEqual(FeatureCatalog.pageItems.count, 62)
        XCTAssertEqual(FeatureCatalog.allItems.count, 108)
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
