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
                                "-LilaShift.NetworkHub.LockEnabled", "NO"]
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
        let screen = app.descendants(matching: .any)[roots[index]].firstMatch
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
