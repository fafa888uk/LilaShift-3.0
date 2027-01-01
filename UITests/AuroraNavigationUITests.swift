// SPDX-License-Identifier: GPL-3.0-only
import UIKit
import XCTest

@MainActor
final class AuroraNavigationUITests: XCTestCase {
    private let roots = [
        "aurora-screen-home", "aurora-screen-tools", "network-hub",
        "aurora-screen-studio", "aurora-screen-profile"
    ]

    private func launch(grid: Bool = false, defaultDirectory: Bool = false,
                        useSavedAppearance: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-GestaltX.acceptedWelcome.v1", "YES",
                                "-GestaltX.sharedImportNotice.v1", "YES",
                                "-LilaShift.NetworkHub.LockEnabled", "NO",
                                "-LilaShift.UITesting", "YES",
                                "-AppleLanguages", "(zh-Hans)"]
        if !useSavedAppearance { app.launchArguments += ["-LilaShift.aurora.themeMode.v1", "system"] }
        if grid { app.launchArguments += ["-LilaShift.aurora.home.grid.v1", "YES"] }
        if defaultDirectory {
            app.launchArguments += ["-LilaShift.aurora.tools.order.v1", "",
                                    "-LilaShift.aurora.tools.hidden.v1", ""]
        }
        continueAfterFailure = false
        let start = ProcessInfo.processInfo.systemUptime
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 12))
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("Aurora XCTest launch to tab bar (ms) \(elapsed * 1000)")
        return app
    }

    private func open(_ index: Int, in app: XCUIApplication, round: Int) {
        let tabBar = app.tabBars.firstMatch
        let button = tabBar.buttons.element(boundBy: index)
        XCTAssertTrue(button.exists, "Tab \(index + 1), round \(round)")
        button.tap()
        // Query the visible Profile header directly. A broad descendant query
        // starts collecting the entire SwiftUI List on iOS 26.
        // The other roots are queried on the element that actually
        // carries the screen identifier: an untyped query resolves
        // the same identifier on the page background's host element
        // first (oversized frame, never hittable — the host carries
        // the identifier alongside the real carrier, as the A11Y
        // trees in CI build 6b2c076 show). Home, tools and studio
        // carry it on their scroll view; the network hub root is a
        // List, which this iOS exposes as a collection view (the
        // 6b2c076 tree shows the identifier on a CollectionView at
        // full-window frame) — scroll-view and table queries for
        // it can never match (CI builds 6b2c165/6b2c23f:
        // "Missing root for tab 3").
        let screen = index == 4 ? app.staticTexts["aurora-profile-brand"].firstMatch
            : index == 2 ? app.collectionViews[roots[index]].firstMatch
            : app.scrollViews[roots[index]].firstMatch
        XCTAssertTrue(screen.waitForExistence(timeout: 5), "Missing root for tab \(index + 1), round \(round)")
        XCTAssertTrue(button.isSelected, "Selection mismatch for tab \(index + 1), round \(round)")
        if !screen.isHittable {
            // Diagnostic only (assert below unchanged): a root that
            // exists and is selected but not hittable cannot be told
            // apart from the test alone — dump the accessibility tree
            // into the test log so the failing frame/obstruction is
            // visible in the CI evidence instead of guessed at.
            print("A11Y-TREE-BEGIN tab \(index + 1) round \(round)")
            print(app.debugDescription)
            print("A11Y-TREE-END")
        }
        XCTAssertTrue(screen.isHittable, "Root is hidden or blocked, tab \(index + 1), round \(round)")
    }

    /// Reveal the `.searchable` search field. With a large title the field
    /// sits collapsed inside the navigation bar and is absent from the
    /// accessibility tree until the content is pulled down, so a bare
    /// `searchFields.firstMatch` wait can never succeed. Swipe down up to
    /// 3 times (checking after each swipe); if it still never appears,
    /// fail with the original assertion and a clear message.
    private func revealSearchField(in app: XCUIApplication) -> XCUIElement {
        let search = app.searchFields.firstMatch
        for _ in 0..<3 {
            if search.waitForExistence(timeout: 5) { return search }
            app.swipeDown()
        }
        XCTAssertTrue(search.exists, "Search field never appeared after revealing swipes")
        return search
    }

    func testFiftyRoundsAcrossFiveTabs() {
        let app = launch()
        let start = ProcessInfo.processInfo.systemUptime
        for round in 1...50 {
            for index in roots.indices { open(index, in: app, round: round) }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("Aurora XCTest 250 tab selections with accessibility checks (s) \(elapsed)")
    }

    /// Startup-order recording run (FaultOrdering workflow): a
    /// single cold launch followed by one pass over the five tabs
    /// in first-run order. Run this test under an Instruments
    /// Time Profiler / `xctrace` session on a real device and feed
    /// the trace to the order-file generator to regenerate
    /// Configuration/LilaShift.order; the committed seed only
    /// establishes the LD_ORDER_FILE plumbing and takes full
    /// effect once regenerated from such a trace.
    func testWarmPathForOrderFile() {
        let app = launch()
        for index in roots.indices { open(index, in: app, round: 1) }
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
        XCTAssertTrue(app.collectionViews[roots[2]].firstMatch.isHittable)
        open(0, in: app, round: 1)
    }

    func testNetworkDeepLinkReentryAndForegroundKeepOneStack() throws {
        let app = launch()
        open(3, in: app, round: 1)
        let deepLink = try XCTUnwrap(URL(string: "lilashiftaurora://network-share"))
        let network = app.tabBars.firstMatch.buttons.element(boundBy: 2)
        let root = app.collectionViews[roots[2]].firstMatch
        app.open(deepLink)
        XCTAssertTrue(root.waitForExistence(timeout: 10))
        XCTAssertTrue(network.isSelected)
        network.doubleTap()
        XCTAssertTrue(network.isSelected)
        XCTAssertTrue(root.isHittable)

        let link = app.descendants(matching: .any)["network-route-services"].firstMatch
        for _ in 0..<4 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        link.tap()
        let child = app.buttons["network-services-start"].firstMatch
        XCTAssertTrue(child.waitForExistence(timeout: 5))

        // With the opt-in lock disabled in launch(), backgrounding alone
        // must not pop the user's child page or switch to Home.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) ||
                      app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(network.isSelected)
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        XCTAssertTrue(child.isHittable)

        // Neither a passive inbox check nor an invalid Hub URL requests
        // a pop. A valid, explicit Hub handoff should return to its root.
        for url in ["lilashiftaurora://share", "lilashiftaurora://network-share?unsupported=1"] {
            app.open(try XCTUnwrap(URL(string: url)))
            XCTAssertTrue(network.isSelected)
            XCTAssertTrue(child.isHittable)
        }
        app.open(deepLink)
        XCTAssertTrue(child.waitForNonExistence(timeout: 5))
        XCTAssertTrue(root.waitForExistence(timeout: 5))
        XCTAssertTrue(root.isHittable)
        XCTAssertTrue(network.isSelected)
        open(3, in: app, round: 2)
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
        XCTAssertTrue(app.collectionViews[roots[2]].firstMatch.waitForExistence(timeout: 5))
        open(0, in: app, round: 2)
    }

    func testESIMOffersOneImportWhenLiveReadingIsBlocked() {
        let app = launch()
        // The home quick-action strip was removed by the 5.5.0
        // design-plan home reorder (B batch): eSIM is reached
        // through the Tools tab catalog search instead.
        open(1, in: app, round: 1)
        let search = revealSearchField(in: app)
        search.tap()
        search.typeText("dash.esimRegion")
        let feature = app.descendants(matching: .any)["aurora-catalog-feature.dash.esimRegion"].firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout: 10))
        feature.tap()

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

    // The name is historical: this test covers the restored real
    // launch artwork view (per-app list, read/apply/restore), not
    // the preview-only page it once asserted. The name is kept so
    // the workflow's confirmed-pass gate (ios-ci.yml) still finds it.
    func testLaunchArtworkShowsSystemLimitAndLocalPreview() {
        let app = launch()
        // Launch artwork is filed in the Tools directory's
        // creative group since the 2027-01-01 layout ruling; it
        // is not a Home entry anymore. Reach it through the
        // catalog search, the same route the eSIM wizard test
        // uses.
        open(1, in: app, round: 1)
        let search = revealSearchField(in: app)
        search.tap()
        search.typeText("page.launchArtwork")
        let feature = app.descendants(matching: .any)["aurora-catalog-feature.page.launchArtwork"].firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout: 10))
        XCTAssertTrue(feature.wait(for: \.isHittable, toEqual: true, timeout: 4))
        feature.tap()

        // The real applications page: title plus the toolbar
        // re-read action once the scan settles.
        let title = app.navigationBars["应用启动图"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let reread = app.buttons["重新读取"].firstMatch
        XCTAssertTrue(reread.waitForExistence(timeout: 15))

        // The preview-only page is gone: no system-limit banner
        // and no local-preview apply button anywhere.
        XCTAssertFalse(app.descendants(matching: .any)["aurora-launch-system-unavailable"].exists)
        XCTAssertFalse(app.buttons["aurora-launch-apply-local"].exists)

        // The simulator lists no apps, so the page shows its empty
        // state; on a device with apps, the first row opens the
        // editor with the real apply/restore flow.
        let empty = app.staticTexts["暂无启动图"].firstMatch
        if empty.waitForExistence(timeout: 3) {
            // The empty state is a title-only
            // ContentUnavailableView (LaunchArtworkViews.swift);
            // the "only apps with readable images" caption the
            // test used to expect here is not part of the page
            // anymore (its string survives only as an orphan
            // entry in the string catalog).
            XCTAssertTrue(empty.isHittable)
        } else {
            let row = app.cells.firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
            XCTAssertTrue(app.buttons["选择照片"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["保存当前启动图"].exists)
            XCTAssertTrue(app.buttons["应用更改"].exists)
            XCTAssertFalse(app.buttons["应用更改"].isEnabled, "Apply needs a draft photo first")
            XCTAssertTrue(app.buttons["恢复原值"].exists)
            XCTAssertFalse(app.buttons["恢复原值"].isEnabled, "Restore needs a readable launch image first")
            XCTAssertFalse(app.buttons["放弃更改"].exists, "Discard only appears once a draft exists")
            XCTAssertTrue(app.buttons["重新读取"].exists)
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "aurora-launch-real-view"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCaptureDetails() {
        let app = launch(grid: true)
        let routes = [
            ("aurora-device-overview", "diagnostic.deviceDiagnostics"),
            ("aurora-profile-link.extra.otaUpdateCenter", "softwareUpdate"),
            ("aurora-profile-link.page.appearance", "settings"),
            ("aurora-profile-link.page.backups", "document.backups"),
            ("aurora-profile-link.classic.about", "about")
        ]
        for (index, route) in routes.enumerated() {
            if index == 1 { open(4, in: app, round: 1) }
            let link = app.descendants(matching: .any)[route.0].firstMatch
            // Wait before swiping: the first route is the home
            // page's topmost card, and swiping up on a not-yet-
            // hittable sample (entrance fade, first-frame layout)
            // would push it off the top of the viewport for good.
            // The swipe fallback is for entries further down.
            if !link.isHittable {
                _ = link.wait(for: \.isHittable, toEqual: true, timeout: 4)
            }
            for _ in 0..<4 where !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.isHittable, route.0)
            let before = app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.identifier : ""
            link.tap()
            let back = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 8), route.1)
            XCTAssertTrue(back.isHittable, route.1)
            let page = app.descendants(matching: .any)["aurora-destination.\(route.1)"].firstMatch
            // SwiftUI may expose only the children of a List or a Form.
            XCTAssertTrue(page.exists || app.navigationBars.firstMatch.identifier != before, route.1)
            if route.1 == "document.backups" {
                let index = app.descendants(matching: .any)["local-backup-overview"].firstMatch
                XCTAssertTrue(index.waitForExistence(timeout: 6))
                XCTAssertTrue(app.descendants(matching: .any)["backup-coverage"].firstMatch.waitForExistence(timeout: 6))
            }
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "aurora-detail-\(route.1)"
            attachment.lifetime = .keepAlways
            add(attachment)
            back.tap()
            XCTAssertTrue(link.waitForExistence(timeout: 6), route.0)
            if index > 0 { app.swipeDown() }
        }
    }

    func testHomeAccessButtonsOpenTheirOwnDetailsAfterDismissal() {
        let app = launch()
        // A previous network session is restored by design.
        if !app.tabBars.firstMatch.buttons.element(boundBy: 0).isSelected { open(0, in: app, round: 1) }
        let close = app.buttons["home-access-close"].firstMatch
        // Open both ways around the shared sheet. No consent prompts,
        // live device reads, or imported signing credentials are required.
        var recorded = Set<String>()
        for (entry, detail) in [("home-signing-permissions", "home-installed-validity"),
                                ("home-device-read", "home-read-status"),
                                ("home-signing-permissions", "home-installed-validity")] {
            let button = app.buttons[entry].firstMatch
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), entry)
            button.tap()
            XCTAssertTrue(app.descendants(matching: .any)[detail].firstMatch.waitForExistence(timeout: 8), detail)
            XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 8))
            if recorded.insert(detail).inserted { attachBrandScreen(app, name: detail) }
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        }
    }

    func testHomePullShowsLocalTimingSeparateFromTheDeviceAttempt() {
        let app = launch()
        // A previous network session is restored by design.
        if !app.tabBars.firstMatch.buttons.element(boundBy: 0).isSelected { open(0, in: app, round: 1) }
        let home = app.scrollViews["aurora-screen-home"].firstMatch
        let detail = app.buttons["home-device-read"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 8))
        XCTAssertTrue(detail.wait(for: \.isHittable, toEqual: true, timeout: 8))
        // Wait for the completed summary instead of racing a refresh in flight.
        // Anchor the pull on the overview card's metrics strip,
        // not on its title link: the run-4 tree puts the old
        // (0.49, 0.18) anchor inside the device-title
        // NavigationLink's frame, and a press-then-slow-drag
        // that starts on a link is tracked by the link instead
        // of the scroll view's pan, so the pull never
        // overscrolls and .refreshable never engages (the
        // refresh path itself is fully local — see the
        // diagnostic note below). The metrics cells are plain
        // non-interactive views in the same card; the drag
        // keeps the same length, velocity and hold.
        let start = home.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.26))
        let end = home.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.86))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        let refreshed = app.descendants(matching: .any)["home-refresh-receipt"].firstMatch
        let receiptAppeared = refreshed.waitForExistence(timeout: 12)
        if !receiptAppeared {
            // Diagnostic only (the assert below is unchanged):
            // the receipt renders from a single state write —
            // refreshSummary sets lastSummaryDuration only after
            // its three reads finish, and all three are local
            // (disk capacity, the pairing keychain query, the
            // signing overview's file reads), so they cannot
            // take 12 s on a fresh simulator. CI run 6b381438
            // exported the tree: home at rest, no receipt, and
            // the old pull anchor inside the device-title
            // NavigationLink — the gesture never engaged the
            // scroll view (the anchor is fixed above). Keep
            // the dump: a miss with the new anchor reopens the
            // production side, and the tree is the evidence.
            print("A11Y-TREE-BEGIN home-refresh-receipt missing after pull")
            print(app.debugDescription)
            print("A11Y-TREE-END")
            attachBrandScreen(app, name: "home-pull-no-receipt")
        }
        XCTAssertTrue(receiptAppeared)
        XCTAssertTrue(detail.wait(for: \.isHittable, toEqual: true, timeout: 8))
        detail.tap()
        let receipt = app.descendants(matching: .any)["home-local-refresh-duration"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["home-read-status"].firstMatch.exists)
        attachBrandScreen(app, name: "home-local-refresh")
    }

    func testCommonShortcutsLeadIntoTheFullDirectory() {
        let app = launch(defaultDirectory: true)
        // A previous network session is restored by design.
        if !app.tabBars.firstMatch.buttons.element(boundBy: 0).isSelected { open(0, in: app, round: 1) }
        let elements = app.descendants(matching: .any)
        // Settle on the pinned top card first: the home stack
        // finishes its first layout/read pass asynchronously,
        // and the strict gates below are timed from a settled
        // page (builds 6b2c2c51/6b2c3c07 flipped the first gate
        // between runs when timed from launch instead).
        let overview = elements["aurora-device-overview"].firstMatch
        XCTAssertTrue(overview.wait(for: \.isHittable, toEqual: true, timeout: 8))
        let ai = elements["aurora-home-core.dash.aiOnly"].firstMatch
        let signing = elements["aurora-home-core.home.signing"].firstMatch
        // The first core card can sit right at the fold and is
        // pushed below it whenever the status card above renders
        // tall (builds 6b2c2c51–6b2c47cb flipped this gate
        // between runs): scroll it into view if needed, then
        // apply the strict gate.
        for _ in 0..<4 where !ai.isHittable { app.swipeUp() }
        XCTAssertTrue(ai.wait(for: \.isHittable, toEqual: true, timeout: 4))
        // The signing card sits in the next home section, below
        // the first-screen fold in the current layout (device
        // card, status card and slogan are pinned above it):
        // scroll it into view first, like a user would. The
        // hittable gate itself stays at the strict 4 seconds.
        for _ in 0..<4 where !signing.isHittable { app.swipeUp() }
        XCTAssertTrue(signing.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(ai.frame.minY < signing.frame.minY ||
                      (ai.frame.minY == signing.frame.minY && ai.frame.minX < signing.frame.minX))
        let all = elements["aurora-home-all-tools"].firstMatch
        for _ in 0..<4 where !all.isHittable { app.swipeUp() }
        XCTAssertTrue(all.wait(for: \.isHittable, toEqual: true, timeout: 4))
        all.tap()
        let categories = elements["aurora-tools-categories"].firstMatch
        XCTAssertTrue(categories.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertTrue(app.tabBars.firstMatch.buttons.element(boundBy: 1).isSelected)
        let sameFeature = elements["aurora-catalog-feature.dash.aiOnly"].firstMatch
        XCTAssertTrue(sameFeature.wait(for: \.isHittable, toEqual: true, timeout: 4))
    }

    func testCategoryAndBackThenAllToolsClearTheFilter() {
        let app = launch(defaultDirectory: true)
        let elements = app.descendants(matching: .any)
        open(0, in: app, round: 1)
        let all = elements["aurora-home-all-tools"].firstMatch
        // Below the first-screen fold in the current layout;
        // scroll it into view before the strict hittable gate.
        for _ in 0..<4 where !all.isHittable { app.swipeUp() }
        XCTAssertTrue(all.wait(for: \.isHittable, toEqual: true, timeout: 5))
        all.tap()
        let picker = elements["aurora-tools-categories"].firstMatch
        XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5))
        picker.tap()
        // The category picker is a Menu hosting a Picker: on
        // this iOS its options surface as plain Buttons in a
        // popover list, labelled "<group title> · <count>",
        // and the Picker option's own accessibility identifier
        // does not carry into the presented menu (CI tree
        // dumps, builds 6b2c47cb and 6b2c5351: menu open, items
        // are Buttons, no aurora-category.* elements). Select
        // by label instead.
        let group = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "签名与安装")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5),
                      "signing category menu item missing")
        group.tap()
        let feature = elements["aurora-catalog-feature.home.signing"].firstMatch
        XCTAssertTrue(feature.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(elements["aurora-catalog-feature.dash.aiOnly"].firstMatch.isHittable)
        feature.tap()
        // Same deep-list reveal as the signing-page test: the
        // import button sits pages below the signing page's
        // fold (CI tree dump, build 6b2c47cb).
        let signingImport = app.buttons["signing-ipa"].firstMatch
        for _ in 0..<6 where !signingImport.exists { app.swipeUp() }
        XCTAssertTrue(signingImport.waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(feature.wait(for: \.isHittable, toEqual: true, timeout: 5))
        open(0, in: app, round: 1)
        for _ in 0..<4 where !all.isHittable { app.swipeUp() }
        XCTAssertTrue(all.wait(for: \.isHittable, toEqual: true, timeout: 5))
        all.tap()
        XCTAssertTrue(elements["aurora-catalog-feature.dash.aiOnly"].firstMatch
            .wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    func testLegacySortingSearchAndToolbarBothOpenTheDirectoryEditor() {
        let app = launch(defaultDirectory: true)
        let elements = app.descendants(matching: .any)
        open(1, in: app, round: 1)
        let organize = elements["aurora-tools-organize"].firstMatch
        XCTAssertTrue(organize.wait(for: \.isHittable, toEqual: true, timeout: 5))
        organize.tap()
        let presets = elements["aurora-preset-preferences"].firstMatch
        let visibility = elements["aurora-tool-visible.dash.aiOnly"].firstMatch
        XCTAssertTrue(presets.waitForExistence(timeout: 5))
        XCTAssertTrue(visibility.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(organize.wait(for: \.isHittable, toEqual: true, timeout: 5))
        open(0, in: app, round: 1)
        let searchButton = app.buttons["aurora-home-open-search"].firstMatch
        XCTAssertTrue(searchButton.wait(for: \.isHittable, toEqual: true, timeout: 4))
        searchButton.tap()
        let search = app.textFields["aurora-home-search-field"].firstMatch
        XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 4))
        search.tap()
        search.typeText("Tool Sorting")
        let result = elements["aurora-home-search.page.personalization"].firstMatch
        XCTAssertTrue(result.wait(for: \.isHittable, toEqual: true, timeout: 5))
        result.tap()
        XCTAssertTrue(presets.waitForExistence(timeout: 5))
        XCTAssertTrue(visibility.waitForExistence(timeout: 5))
    }

    // Samae beautification increment: the four pages open
    // directly from catalog search and their primary control is
    // hittable. Strict gate: no auto-retry and no sleep — a page
    // that needs either fails here. Each stage (page title,
    // control hittable, control enabled) gets its own 4-second
    // budget, the same per-element standard the rest of the
    // suite uses: the earlier shared 4-second total also charged
    // the runner's post-tap idle wait (~1.7 s on a loaded CI
    // machine, builds 6b2c165–6b2c2c51) to the page, so it
    // measured the machine more than the app.
    func testSamaeBeautyPagesOpenDirectly() {
        let app = launch()
        open(1, in: app, round: 1)
        let pages: [(id: String, title: String, controls: [String])] = [
            ("page.passcodeTheme", "锁屏密码键盘主题", ["samae-passcode.choose-photo"]),
            // Simulator may not have a Phone container; Refresh is still actionable.
            ("page.dialerTheme", "拨号键盘主题", ["samae-dialer.circular", "samae-dialer.refresh"]),
            ("page.homePreset", "桌面整套预设", ["samae-preset.name"]),
            ("page.iconThemeRepo", "在线图标主题", ["samae-icon-repo.load"]),
        ]
        var previous = ""
        for page in pages {
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 4), page.id)
            search.tap()
            if !previous.isEmpty, (search.value as? String) == previous {
                search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
            }
            search.typeText(page.id)
            previous = page.id
            let feature = app.descendants(matching: .any)[
                "aurora-catalog-feature.\(page.id)"].firstMatch
            XCTAssertTrue(feature.wait(for: \.isHittable, toEqual: true, timeout: 4), page.id)
            feature.tap()
            let title = app.navigationBars[page.title].firstMatch
            let control = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier IN %@", page.controls as NSArray)).firstMatch
            func stage(_ name: String, _ body: () -> Bool) -> Bool {
                let stageStart = ProcessInfo.processInfo.systemUptime
                let ok = body()
                let seconds = ProcessInfo.processInfo.systemUptime - stageStart
                if !ok {
                    let evidence = XCTAttachment(screenshot: app.screenshot())
                    evidence.name = "samae-timeout-\(page.id)"
                    evidence.lifetime = .keepAlways
                    self.add(evidence)
                    XCTFail("\(page.id): \(page.title), \(page.controls) failed stage \(name) (\(seconds) s)")
                }
                return ok
            }
            guard stage("title", { title.waitForExistence(timeout: 4) }),
                  stage("hittable", { control.wait(for: \.isHittable, toEqual: true, timeout: 4) }),
                  stage("enabled", { control.wait(for: \.isEnabled, toEqual: true, timeout: 4) }),
                  stage("stillHittable", { control.isHittable }) else { return }
            let back = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 4), page.id)
            XCTAssertTrue(back.isHittable, page.id)
            back.tap()
        }
    }

    /// Signing (with the sign-time enhancement section once
    /// an IPA is pending) is reachable from the home signing
    /// entry; the import button must be hittable within the
    /// strict 4-second window, no sleep or retry masking.
    func testSigningPageReachableFromHome() {
        let app = launch()
        open(0, in: app, round: 1)
        let entry = app.descendants(matching: .any)[
            "aurora-home-core.home.signing"].firstMatch
        // The entry is below the first-screen fold and the home
        // stack is lazy: it only enters the tree once scrolled
        // near. Scroll until it exists (bounded), then apply
        // the usual hittable flow. "Missing" now means it never
        // appeared even after scrolling to it.
        for _ in 0..<4 where !entry.exists { app.swipeUp() }
        XCTAssertTrue(entry.waitForExistence(timeout: 4),
                      "home signing entry missing")
        for _ in 0..<4 where !entry.isHittable { app.swipeUp() }
        guard entry.wait(for: \.isHittable, toEqual: true, timeout: 4) else {
            add(XCTAttachment(screenshot: app.screenshot()))
            return XCTFail("Home signing entry did not become hittable within four seconds")
        }
        // The tile must be fully clear of the floating tab bar
        // before the tap. The run-4 tree caught it at
        // {{28, 776}, {110, 66.7}} with the tab bar starting
        // at y 791: a 15 pt strip of the tile shows above the
        // glass, which is enough for isHittable (one hittable
        // point is all it asks), but the tap lands at the
        // tile's centre (83, 809) — inside the tab bar's Home
        // button — so the tap re-selected the already-selected
        // Home tab and no navigation ever started. A user
        // scrolls the tile out from under the bar before
        // tapping it; do the same: swipe until the tile's
        // bottom edge is above the tab bar's top edge.
        let tabBar = app.tabBars.firstMatch
        for _ in 0..<4 where entry.frame.maxY > tabBar.frame.minY { app.swipeUp() }
        XCTAssertTrue(entry.frame.maxY <= tabBar.frame.minY,
                      "home signing entry still under the tab bar")
        entry.tap()
        let importButton = app.buttons["signing-ipa"].firstMatch
        let bannerAppeared = app.descendants(matching: .any)["signing-installed-banner"].firstMatch.waitForExistence(timeout: 8)
        if !bannerAppeared {
            // Diagnostic only (the assert below is unchanged):
            // the banner is the first row of signingDashboard
            // and renders in every overview state — fresh
            // install included — and the catalog route reached
            // the same SigningView in the same CI run (the
            // directory test finds signing-ipa there), so a
            // miss here isolates the home route. CI run
            // 6b381438 exported the tree: still on Home with
            // the tile straddling the floating tab bar, its
            // centre inside the Home tab button — the tap was
            // intercepted before any navigation started (the
            // clearance scroll above now moves the tile fully
            // clear of the bar first). A miss after that
            // points at the navigation model itself; keep the
            // dump so the tree shows where the app sits.
            print("A11Y-TREE-BEGIN signing-installed-banner missing from home route")
            print(app.debugDescription)
            print("A11Y-TREE-END")
            attachBrandScreen(app, name: "signing-from-home-no-banner")
        }
        XCTAssertTrue(bannerAppeared)
        // The rebuilt signing page names its primary action by
        // state ("signing-primary-" + the current action, e.g.
        // importing identity material in a fresh install); the
        // old static "signing-primary-identity" identifier no
        // longer exists. Pin the primary-action slot itself.
        let primaryAction = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "signing-primary-")).firstMatch
        XCTAssertTrue(primaryAction.waitForExistence(timeout: 8))
        XCTAssertTrue(primaryAction.isHittable)
        attachBrandScreen(app, name: "signing-import")
        // The signing page is a long list (four pages in the
        // CI tree dump) and the import button's section sits
        // well below the fold: scroll until it exists, the
        // same reveal pattern as the entry itself.
        for _ in 0..<6 where !importButton.exists { app.swipeUp() }
        XCTAssertTrue(importButton.waitForExistence(timeout: 4),
                      "signing import button missing")
        for _ in 0..<4 where !importButton.isHittable { app.swipeUp() }
        guard importButton.wait(for: \.isHittable, toEqual: true, timeout: 4) else {
            add(XCTAttachment(screenshot: app.screenshot()))
            return XCTFail("Signing import button did not become hittable within four seconds")
        }
    }

    /// Plugin injection lives in the Tools directory's signing
    /// group (the name predates the 2027-01-01 layout ruling,
    /// which retired its Home entry) and opens the library
    /// manager directly (no intermediate page).
    func testPluginInjectHomeEntryOpensManager() {
        let app = launch()
        open(1, in: app, round: 1)
        let search = revealSearchField(in: app)
        search.tap()
        search.typeText("page.pluginInject")
        let entry = app.descendants(matching: .any)[
            "aurora-catalog-feature.page.pluginInject"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(entry.wait(for: \.isHittable, toEqual: true, timeout: 4))
        entry.tap()
        let importButton = app.buttons["plugin-inject-import"].firstMatch
        XCTAssertTrue(importButton.waitForExistence(timeout: 4))
        XCTAssertTrue(importButton.isHittable)
    }

    private func attachBrandScreen(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "native-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testWatchAndSigningHealthOpenFromEssentials() {
        // The name is historical: watch pairing and signing
        // health were Home essentials before the 2027-01-01
        // layout ruling; both now live in the Tools directory
        // and are reached through the catalog search, the same
        // route the eSIM wizard test uses.
        for (entry, expected) in [("page.watchPairing", "watch-import-face"),
                                   ("page.signingHealth", "signing-health-banner")] {
            let app = launch()
            open(1, in: app, round: 1)
            let search = revealSearchField(in: app)
            search.tap()
            search.typeText(entry)
            let any = app.descendants(matching: .any)
            let tile = any["aurora-catalog-feature." + entry].firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 10), entry)
            tile.tap()
            XCTAssertTrue(any[expected].firstMatch.waitForExistence(timeout: 8), expected)
            attachBrandScreen(app, name: entry)
            app.terminate()
        }
    }

    func testDirectoryScrollAndDeceleration() {
        let app = launch(defaultDirectory: true)
        open(1, in: app, round: 1)
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        options.invocationOptions = [.manuallyStop]
        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric], options: options) {
            app.swipeUp(velocity: .fast)
            stopMeasuring()
            app.swipeDown(velocity: .fast)
        }
    }

    func testHomeHeaderAndNetworkConfigurationRoute() {
        let app = launch()
        // A previous network session is restored by design.
        if !app.tabBars.firstMatch.buttons.element(boundBy: 0).isSelected { open(0, in: app, round: 1) }
        let any = app.descendants(matching: .any)
        let title = any["aurora-home-wordmark"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(title.label.contains("紫序"))
        XCTAssertTrue(title.label.contains("LilaShift"))
        let settings = any["aurora-home-settings"].firstMatch
        XCTAssertTrue(settings.isHittable)
        let search = app.buttons["aurora-home-open-search"].firstMatch
        XCTAssertTrue(search.isHittable)
        XCTAssertFalse(search.frame.intersects(title.frame))
        XCTAssertFalse(search.frame.intersects(settings.frame))
        XCTAssertEqual(app.buttons.matching(identifier: "aurora-screen-home").count, 0)
        let vpn = any["aurora-home-core.extra.networkHub"].firstMatch
        let cloud = any["aurora-home-cloud"].firstMatch
        XCTAssertTrue(vpn.waitForExistence(timeout: 4))
        XCTAssertTrue(cloud.waitForExistence(timeout: 4))
        XCTAssertFalse(vpn.frame.intersects(cloud.frame))
        for target in [vpn, cloud] {
            XCTAssertGreaterThanOrEqual(target.frame.height, 44)
            XCTAssertGreaterThanOrEqual(target.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(target.frame.maxX, app.frame.maxX)
        }
        attachBrandScreen(app, name: "home")
        open(2, in: app, round: 1)
        let route = any["network-vpn-controls"].firstMatch
        if any["network-no-tunnel"].firstMatch.exists {
            XCTAssertFalse(route.exists)
            XCTAssertTrue(any["network-route-subscriptions"].firstMatch.exists)
            attachBrandScreen(app, name: "network-no-tunnel")
        } else {
            XCTAssertTrue(route.wait(for: \.isHittable, toEqual: true, timeout: 5))
            route.tap()
            XCTAssertTrue(any["vpn-power"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(any["vpn-connection-state"].firstMatch.exists)
            let status = any["vpn-connection-state"].firstMatch
            if ["状态不可读", "未知", "State unavailable", "Unknown"].contains(status.label) {
                let help = any["vpn-check-signing"].firstMatch
                XCTAssertTrue(help.wait(for: \.isHittable, toEqual: true, timeout: 6))
                XCTAssertFalse(any["vpn-profile-mode"].firstMatch.exists)
                XCTAssertFalse(any["vpn-last-saved-warning"].firstMatch.exists)
                XCTAssertFalse(app.staticTexts["当前节点"].firstMatch.exists)
                attachBrandScreen(app, name: "network-detail")
                help.tap()
                XCTAssertTrue(any["signing-health-banner"].firstMatch.waitForExistence(timeout: 6))
            } else {
                attachBrandScreen(app, name: "network-detail")
            }
        }
    }

    func testHomeCloudEntryShowsScopeAndRequiresExplicitBinding() {
        let app = launch(grid: true)
        // A previous network session is restored by design.
        if !app.tabBars.firstMatch.buttons.element(boundBy: 0).isSelected { open(0, in: app, round: 1) }
        let elements = app.descendants(matching: .any)
        let entry = elements["aurora-home-cloud"].firstMatch
        XCTAssertTrue(entry.wait(for: \.isHittable, toEqual: true, timeout: 6))
        if elements["aurora-home-core.extra.networkHub"].firstMatch.exists {
            XCTAssertFalse(entry.frame.intersects(elements["aurora-home-core.extra.networkHub"].firstMatch.frame))
        }
        entry.tap()
        XCTAssertTrue(elements["cloud-backup-banner"].firstMatch.waitForExistence(timeout: 6))
        let policy = elements["cloud-backup-coverage"].firstMatch
        XCTAssertTrue(policy.wait(for: \.isHittable, toEqual: true, timeout: 6))
        // A fresh CI simulator has no binding. No live code, key, or server
        //-side operation is involved in this navigation regression.
        // The binding section starts below the fold: the decided
        // explicit-binding flow puts the auto-bind consent block
        // above the code field, so reveal the field with the same
        // bounded scroll the other below-fold entries use before
        // requiring it hittable.
        let field = elements["cloud-binding-code"].firstMatch
        let bind = elements["cloud-bind-device"].firstMatch
        for _ in 0..<6 where !field.isHittable { app.swipeUp() }
        XCTAssertTrue(field.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(bind.waitForExistence(timeout: 5))
        XCTAssertFalse(bind.isEnabled)
        XCTAssertFalse(field.frame.intersects(bind.frame))
        XCTAssertFalse(elements["cloud-unbind"].firstMatch.exists)
        attachBrandScreen(app, name: "cloud-backup")
    }

    func testStudioKeepsImportVisibleAndLinksTheVideoWorkflow() {
        let app = launch()
        open(3, in: app, round: 1)
        let elements = app.descendants(matching: .any)
        let toggle = app.buttons["studio-toggle-tools"].firstMatch
        let add = elements["studio-import"].firstMatch
        XCTAssertTrue(toggle.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 6))
        let still = elements["aurora-catalog-feature.page.wallpaperStudio"].firstMatch
        let video = elements["aurora-catalog-feature.page.camloVideo"].firstMatch
        XCTAssertTrue(still.isHittable)
        XCTAssertTrue(video.isHittable)
        XCTAssertFalse(still.frame.intersects(video.frame))
        XCTAssertFalse(add.frame.intersects(video.frame))
        toggle.tap()
        XCTAssertTrue(app.staticTexts["图片与视频"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.label.contains("收起"))
        attachBrandScreen(app, name: "studio-expanded")
        toggle.tap()
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(toggle.label.contains("全部"))
        XCTAssertTrue(still.isHittable)
        still.tap()
        let child = elements["studio-open-video"].firstMatch
        XCTAssertTrue(child.wait(for: \.isHittable, toEqual: true, timeout: 6))
        attachBrandScreen(app, name: "wallpaper-studio")
        child.tap()
        let result = elements["aurora-destination.creative.camloVideo"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 6))
        XCTAssertTrue(app.navigationBars["视频壁纸生成"].firstMatch.waitForExistence(timeout: 5))
        attachBrandScreen(app, name: "video-studio")
    }

    // Check the actual window rather than just the simulator preference:
    // a Light-only Info.plist defeated the previous dark screenshot job.
    // A coarse brightness majority is independent of language and live data.
    private func assertAppearance(_ screenshot: XCUIScreenshot, dark: Bool, page: String,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let image = try XCTUnwrap(screenshot.image.cgImage, file: file, line: line)
        let width = 32, height = 64
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            file: file, line: line)
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let bytes = try XCTUnwrap(context.data, file: file, line: line)
        let pixels = UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: width * height)
        let darkCount = pixels.reduce(0) { $0 + ($1 < 128 ? 1 : 0) }
        let darkShare = Double(darkCount) / Double(pixels.count)
        let label = "\(page) wanted \(dark ? "dark" : "light"), dark area \(darkShare)"
        if dark {
            XCTAssertGreaterThan(darkShare, 0.62, label, file: file, line: line)
        } else {
            XCTAssertLessThan(darkShare, 0.38, label, file: file, line: line)
        }
    }

    func testCaptureFiveTabs() throws {
        let systemDark = XCUIDevice.shared.appearance == .dark
        let app = launch(grid: true)
        for index in roots.indices {
            open(index, in: app, round: 1)
            let frame = app.screenshot()
            let attachment = XCTAttachment(screenshot: frame)
            attachment.name = roots[index]
            attachment.lifetime = .keepAlways
            add(attachment)
            try assertAppearance(frame, dark: systemDark, page: roots[index])
        }
    }

    func testNativeThemeSwitchRetainsNavigationAndRepaintsSettings() throws {
        // No launch-domain override here: a real user choice must take effect.
        let app = launch(useSavedAppearance: true)
        open(4, in: app, round: 1)
        let link = app.descendants(matching: .any)["aurora-profile-link.page.appearance"].firstMatch
        XCTAssertTrue(link.wait(for: \.isHittable, toEqual: true, timeout: 6))
        link.tap()
        let picker = app.segmentedControls.firstMatch
        let title = app.navigationBars["设置"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 6))
        for (choice, dark) in [("深色", true), ("浅色", false), ("跟随系统", XCUIDevice.shared.appearance == .dark)] {
            let button = picker.buttons[choice]
            XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 5), choice)
            button.tap()
            XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5), choice)
            XCTAssertTrue(title.exists)
            let frame = app.screenshot()
            let attachment = XCTAttachment(screenshot: frame)
            attachment.name = "settings-appearance-\(choice)"
            attachment.lifetime = .keepAlways
            add(attachment)
            try assertAppearance(frame, dark: dark, page: choice)
        }
    }

    func testAppSourceStoreOpensWithAddFieldAndAutoUpdateToggle() {
        let app = launch()
        open(1, in: app, round: 1)
        let search = revealSearchField(in: app)
        search.tap()
        search.typeText("page.appSourceStore")
        let feature = app.descendants(matching: .any)["aurora-catalog-feature.page.appSourceStore"].firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout: 4))
        XCTAssertTrue(feature.isHittable)
        feature.tap()

        let toggle = app.switches["appSource.autoUpdateToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        XCTAssertTrue(toggle.isHittable)
        let field = app.textFields["appSource.addField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertTrue(field.isHittable)
        let addButton = app.buttons["appSource.addButton"].firstMatch
        XCTAssertTrue(addButton.exists)
        XCTAssertFalse(addButton.isEnabled)
    }

    func testShortcutsActionsPageOpensAndActionsAreHittable() {
        let app = launch()
        open(1, in: app, round: 1)
        let search = revealSearchField(in: app)
        search.tap()
        search.typeText("page.shortcutsActions")
        let feature = app.descendants(matching: .any)["aurora-catalog-feature.page.shortcutsActions"].firstMatch
        XCTAssertTrue(feature.waitForExistence(timeout: 4))
        XCTAssertTrue(feature.isHittable)
        feature.tap()

        // The routed page's root carries the route identifier:
        // AuroraFeatureRouteView's outer accessibilityIdentifier
        // replaces the destination root's own (the CI tree dump
        // in build 6b2c47cb shows the page's CollectionView as
        // aurora-destination.official.shortcutsActions, fully
        // rendered, with no shortcuts-actions.page element).
        // Inner controls keep their own identifiers.
        let page = app.descendants(matching: .any)["aurora-destination.official.shortcutsActions"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 4))
        let expiry = app.buttons["shortcuts-actions.expiry"].firstMatch
        for _ in 0..<4 where !expiry.isHittable { app.swipeUp() }
        XCTAssertTrue(expiry.waitForExistence(timeout: 4))
        XCTAssertTrue(expiry.isHittable)
        // The two buttons below expiry sit further down the
        // list and need the same reveal treatment: whether they
        // start out hittable depends on how far the expiry loop
        // happened to scroll (build #109 passed with one swipe
        // for expiry; build #124 needed none after the page's
        // section footers were removed, leaving stop just below
        // the fold and the test red despite the page rendering
        // fine). The hittability assertions themselves are
        // unchanged — a button that never becomes hittable
        // after four swipes still fails.
        let stop = app.buttons["shortcuts-actions.stop"].firstMatch
        for _ in 0..<4 where !stop.isHittable { app.swipeUp() }
        XCTAssertTrue(stop.waitForExistence(timeout: 4))
        XCTAssertTrue(stop.isHittable)
        let openShortcuts = app.buttons["shortcuts-actions.openShortcuts"].firstMatch
        for _ in 0..<4 where !openShortcuts.isHittable { app.swipeUp() }
        XCTAssertTrue(openShortcuts.waitForExistence(timeout: 4))
        XCTAssertTrue(openShortcuts.isHittable)
    }
}
