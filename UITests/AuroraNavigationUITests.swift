// SPDX-License-Identifier: GPL-3.0-only
import XCTest

@MainActor
final class AuroraNavigationUITests: XCTestCase {
    private let roots = [
        "aurora-screen-home", "aurora-screen-tools", "network-hub",
        "aurora-screen-studio", "aurora-screen-profile"
    ]

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-GestaltX.acceptedWelcome.v1", "YES",
                                "-GestaltX.sharedImportNotice.v1", "YES",
                                "-LilaShift.NetworkHub.LockEnabled", "NO",
                                "-LilaShift.aurora.themeMode.v1", "system",
                                "-AppleLanguages", "(zh-Hans)"]
        continueAfterFailure = false
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 12))
        return app
    }

    private func open(_ index: Int, in app: XCUIApplication, round: Int) {
        let tabBar = app.tabBars.firstMatch
        let button = tabBar.buttons.element(boundBy: index)
        XCTAssertTrue(button.exists, "Tab \(index + 1), round \(round)")
        button.tap()
        // Query the visible Profile header directly. A broad descendant query
        // starts collecting the entire SwiftUI List on iOS 26.
        let screen = index == 4 ? app.staticTexts["aurora-profile-brand"].firstMatch
            : app.descendants(matching: .any)[roots[index]].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 5), "Missing root for tab \(index + 1), round \(round)")
        XCTAssertTrue(button.isSelected, "Selection mismatch for tab \(index + 1), round \(round)")
        XCTAssertTrue(screen.isHittable, "Root is hidden or blocked, tab \(index + 1), round \(round)")
    }

    func testFiftyRoundsAcrossFiveTabs() {
        let app = launch()
        for round in 1...50 {
            for index in roots.indices { open(index, in: app, round: round) }
        }
    }

    func testBackgroundAndForegroundPreserveSelection() {
        let app = launch()
        open(2, in: app, round: 1)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) ||
                      app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.tabBars.firstMatch.buttons.element(boundBy: 2).isSelected)
        XCTAssertTrue(app.descendants(matching: .any)[roots[2]].firstMatch.isHittable)
        open(0, in: app, round: 1)
    }

    func testSwitchDuringActualServiceProbeAndReturnFromChild() {
        let app = launch()
        open(2, in: app, round: 1)
        let link = app.descendants(matching: .any)["network-route-services"].firstMatch
        for _ in 0..<4 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        link.tap()
        let start = app.buttons["network-services-start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let running = app.descendants(matching: .any)["network-active-operation"].firstMatch
        XCTAssertTrue(running.waitForExistence(timeout: 5), "No active HTTPS operation was observed")
        open(0, in: app, round: 1)
        let network = app.tabBars.firstMatch.buttons.element(boundBy: 2)
        network.tap()
        XCTAssertTrue(network.isSelected)
        XCTAssertTrue(start.waitForExistence(timeout: 5), "Switching tabs lost the network child")
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(app.descendants(matching: .any)[roots[2]].firstMatch.waitForExistence(timeout: 5))
        open(0, in: app, round: 2)
    }

    func testESIMOffersOneImportWhenLiveReadingIsBlocked() {
        let app = launch()
        let quickAction = app.descendants(matching: .any)["aurora-quick-action.dash.esimRegion"].firstMatch
        for _ in 0..<3 where !quickAction.isHittable { app.swipeUp() }
        XCTAssertTrue(quickAction.isHittable)
        quickAction.tap()

        XCTAssertTrue(app.staticTexts["aurora-esim-read-blocked"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["aurora-esim-read"].exists)
        let imports = app.buttons.matching(identifier: "aurora-esim-import")
        XCTAssertEqual(imports.count, 1)
        XCTAssertTrue(imports.firstMatch.isHittable)

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "esim-live-read-blocked"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLaunchArtworkShowsSystemLimitAndLocalPreview() {
        let app = launch()
        open(3, in: app, round: 1)
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("page.launchArtwork")
        let feature = app.descendants(matching: .any)["aurora-catalog-feature.page.launchArtwork"].firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout: 10))
        feature.tap()

        let limit = app.descendants(matching: .any)["aurora-launch-system-unavailable"].firstMatch
        XCTAssertTrue(limit.waitForExistence(timeout: 8))
        let apply = app.buttons["aurora-launch-apply-local"]
        for _ in 0..<3 where !apply.isHittable { app.swipeUp() }
        XCTAssertTrue(apply.exists)
        XCTAssertFalse(apply.isEnabled)
        XCTAssertFalse(app.buttons["应用更改"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "aurora-launch-local-preview"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCaptureFiveTabs() {
        let app = launch()
        for index in roots.indices {
            open(index, in: app, round: 1)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = roots[index]
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
