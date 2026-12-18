// SPDX-License-Identifier: GPL-3.0-only
import XCTest

/// Operate the native UI in a simulator-only app. Tests do not open product
/// destinations requiring an external session, user accounts or credentials.
final class InterfaceJourneyTests: XCTestCase {
    @MainActor
    private func launch(networkFirst: Bool = false, scenario: String = #function) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if networkFirst { app.launchArguments.append("-NetworkFirst") }
        let start = ProcessInfo.processInfo.systemUptime
        app.launch()
        visible(app.tabBars.buttons["首页"], in: app)
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        XCTAssertGreaterThan(elapsed, 0)
        do {
            let name = scenario.lowercased().filter { $0.isLetter && $0.isASCII }
            let bytes = try JSONSerialization.data(withJSONObject: ["launchToTabBarMS": elapsed])
            let record = XCTAttachment(data: bytes, uniformTypeIdentifier: "public.json")
            record.name = "LilaShift-timing-launch-" + name
            record.lifetime = .keepAlways
            add(record)
        } catch {
            XCTFail("Cannot encode launch timing: \(error)")
        }
        return app
    }

    @MainActor
    private func capture(_ name: String) {
        let image = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(data: image.pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = "LilaShift-flow-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Only numeric timing and source locations. No screen contents or account values.
    @MainActor
    private func recordStep(_ kind: String, _ line: UInt, since start: TimeInterval) {
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let record = XCTAttachment(string: "\(kind) line \(line): \(Int(elapsed)) ms")
        record.lifetime = .keepAlways
        record.name = "LilaShift-step-\(kind)-\(line)"
        add(record)
    }

    @MainActor
    private func visible(_ element: XCUIElement, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) {
        let start = ProcessInfo.processInfo.systemUptime
        defer { recordStep("visible", line, since: start) }
        guard element.waitForExistence(timeout: 12) else {
            capture("missing-\(line)")
            XCTFail("Element not visible: \(element). \(app.debugDescription.prefix(5000))", file: file, line: line)
            return
        }
    }

    @MainActor
    private func tap(_ element: XCUIElement, in app: XCUIApplication,
                     file: StaticString = #filePath, line: UInt = #line) {
        visible(element, in: app, file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 4), "Not hittable: \(element)", file: file, line: line)
        let start = ProcessInfo.processInfo.systemUptime
        defer { recordStep("tap", line, since: start) }
        element.tap()
    }

    @MainActor
    private func tab(_ label: String, app: XCUIApplication, title: String? = nil) {
        let item = app.tabBars.buttons[label]
        tap(item, in: app)
        XCTAssertTrue(item.wait(for: \.isSelected, toEqual: true, timeout: 5), "Unexpected tab: \(label)")
        if let title { visible(app.navigationBars[title], in: app) }
    }

    @MainActor
    func testNetworkRetainsItsPageAfterTabSwitchAndBackground() {
        let app = launch()
        tab("网络", app: app, title: "网络中心")
        tap(app.buttons["network-route-subscriptions"], in: app)
        visible(app.navigationBars["我的订阅"], in: app)
        visible(app.staticTexts["暂无订阅"], in: app)
        XCTAssertFalse(app.buttons["network-refresh-all"].isEnabled)
        let add = app.buttons["network-empty-add"]
        visible(add, in: app)
        XCTAssertTrue(add.label.contains("添加订阅"))
        XCTAssertGreaterThanOrEqual(add.frame.width, 44)
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        tab("创作", app: app, title: "创作")
        tab("网络", app: app, title: "我的订阅")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        visible(app.navigationBars["我的订阅"], in: app)
        XCTAssertTrue(app.tabBars.buttons["网络"].isSelected)
        capture("returned-to-subscriptions")
        tap(app.navigationBars["我的订阅"].buttons.element(boundBy: 0), in: app)
        visible(app.navigationBars["网络中心"], in: app)
        for pass in 0..<2 {
            tab("首页", app: app)
            if pass == 0 { capture("home") }
            tab("工具", app: app, title: "工具")
            if pass == 0 { capture("tools") }
            tab("创作", app: app, title: "创作")
            if pass == 0 {
                let firstUse = app.staticTexts.matching(NSPredicate(format: "label == %@", "从一张图片开始")).firstMatch
                visible(firstUse, in: app)
                capture("studio")
            }
            tab("我的", app: app, title: "我的")
            if pass == 0 { capture("profile") }
            tab("网络", app: app, title: "网络中心")
            if pass == 0 { capture("network") }
        }
        XCTAssertEqual(app.navigationBars.count, 1)
    }

    @MainActor
    func testKeyboardSearchOpensTheNetworkTab() {
        let app = launch()
        tab("工具", app: app, title: "工具")
        let query = app.searchFields.firstMatch
        tap(query, in: app)
        visible(app.keyboards.firstMatch, in: app)
        query.typeText("DNS")
        let network = app.buttons["aurora-catalog-feature.extra.networkHub"]
        visible(network, in: app)
        capture("tools-search")
        tap(network, in: app)
        visible(app.navigationBars["网络中心"], in: app)
        XCTAssertTrue(app.tabBars.buttons["网络"].isSelected)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }

    /// Quick actions sit below the categorized core entries, so the lazy
    /// home stack only builds them after a real scroll.
    @MainActor
    private func scrollHomeToShortcut(_ app: XCUIApplication) -> XCUIElement {
        let shortcut = app.buttons["aurora-quick-action.extra.networkHub"]
        let home = app.scrollViews["aurora-screen-home"]
        for _ in 0..<6 where !shortcut.isHittable {
            home.swipeUp()
        }
        return shortcut
    }

    @MainActor
    func testCustomHomeShortcutReturnsToTheSingleNetworkRoot() {
        let app = launch(networkFirst: true)
        tap(scrollHomeToShortcut(app), in: app)
        visible(app.navigationBars["网络中心"], in: app)
        tap(app.buttons["network-route-subscriptions"], in: app)
        visible(app.navigationBars["我的订阅"], in: app)
        tab("首页", app: app)
        // This is a new accessibility hierarchy after the tab change.
        tap(scrollHomeToShortcut(app), in: app)
        visible(app.navigationBars["网络中心"], in: app)
        XCTAssertTrue(app.tabBars.buttons["网络"].isSelected)
        XCTAssertFalse(app.navigationBars["我的订阅"].exists)
        XCTAssertEqual(app.navigationBars.count, 1)
    }

    @MainActor
    func testStudioReachesImportAndTheCompleteToolList() {
        let app = launch()
        tab("创作", app: app, title: "创作")
        let actions = app.buttons["studio-toggle-tools"]
        let add = app.buttons["studio-import"]
        visible(add, in: app)
        XCTAssertTrue(add.isHittable)
        tap(actions, in: app)
        XCTAssertTrue(actions.label.contains("收起"))
        tap(actions, in: app)
        XCTAssertTrue(actions.label.contains("全部"))
        tap(add, in: app)
        visible(app.buttons["从照片导入"], in: app)
        visible(app.buttons["导入图片文件"], in: app)
        capture("studio-import")
    }

    @MainActor
    func testLocalPreferenceCopyCanBeSavedReviewedAndKept() {
        let app = launch()
        tab("我的", app: app, title: "我的")
        tap(app.buttons["aurora-profile-preferences-backup"], in: app)
        visible(app.navigationBars["偏好备份"], in: app)
        let saveStarted = ProcessInfo.processInfo.systemUptime
        tap(app.buttons["备份到本机"], in: app)
        visible(app.staticTexts["本机备份已保存并校验。"], in: app)
        recordStep("preferences-save", #line, since: saveStarted)
        let copy = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "preferences-backup-preview.")).firstMatch
        visible(copy, in: app)
        let savedID = copy.identifier
        XCTAssertTrue(savedID.hasPrefix("preferences-backup-preview."))
        let reviewStarted = ProcessInfo.processInfo.systemUptime
        tap(app.buttons[savedID], in: app)
        visible(app.navigationBars["恢复预览"], in: app)
        visible(app.staticTexts["偏好相同，无需恢复。"], in: app)
        recordStep("preferences-preview", #line, since: reviewStarted)
        XCTAssertFalse(app.buttons["恢复这些偏好"].exists)
        capture("preferences-identical")
        tap(app.buttons["返回备份列表"], in: app)
        managePreferenceCopy(savedID, in: app)
        let export = app.buttons["导出"].firstMatch
        let delete = app.buttons["删除"].firstMatch
        visible(export, in: app)
        visible(delete, in: app)
        XCTAssertGreaterThanOrEqual(export.frame.height, 44)
        XCTAssertGreaterThanOrEqual(delete.frame.height, 44)
        capture("preferences-actions")
        tap(delete, in: app)
        let alert = app.alerts.firstMatch
        visible(alert, in: app)
        visible(app.staticTexts["永久删除这份本机备份？"], in: app)
        visible(alert.buttons["删除"], in: app)
        visible(alert.buttons["取消"], in: app)
        capture("preferences-confirm")
        tap(alert.buttons["取消"], in: app)
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        visible(copy, in: app)
        XCTAssertEqual(copy.identifier, savedID)
        tap(app.buttons[savedID], in: app)
        visible(app.staticTexts["偏好相同，无需恢复。"], in: app)
    }

    @MainActor
    private func managePreferenceCopy(_ id: String, in app: XCUIApplication) {
        let identifier = id.replacingOccurrences(of: "preferences-backup-preview.", with: "preferences-backup-manage.")
        let button = app.buttons[identifier]
        visible(button, in: app)
        XCTAssertEqual(button.label, "管理备份")
        tap(button, in: app)
    }

    @MainActor
    private func preferenceIDs(in app: XCUIApplication) -> Set<String> {
        let save = app.buttons["备份到本机"]
        visible(save, in: app)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        let query = NSPredicate(format: "identifier BEGINSWITH %@", "preferences-backup-preview.")
        return Set(app.buttons.matching(query).allElementsBoundByIndex.map(\.identifier))
    }

    @MainActor
    private func professionalMode(in app: XCUIApplication) -> XCUIElement {
        tab("我的", app: app, title: "我的")
        tap(app.buttons["aurora-profile-link.page.appearance"], in: app)
        visible(app.navigationBars["设置"], in: app)
        let control = app.switches["专业模式"].firstMatch
        visible(control, in: app)
        return control.switches.firstMatch.exists ? control.switches.firstMatch : control
    }

    @MainActor
    func testPreferenceBackupRestoresChangedSettingAcrossRelaunch() throws {
        let app = launch()
        let mode = professionalMode(in: app)
        let original = try XCTUnwrap(mode.value as? String)
        XCTAssertTrue(["0", "1"].contains(original))
        tap(app.buttons["偏好备份与恢复"], in: app)
        let prior = preferenceIDs(in: app)
        tap(app.buttons["备份到本机"], in: app)
        visible(app.staticTexts["本机备份已保存并校验。"], in: app)
        let saved = preferenceIDs(in: app).subtracting(prior)
        XCTAssertEqual(saved.count, 1)
        let savedID = try XCTUnwrap(saved.first)

        tap(app.navigationBars["偏好备份"].buttons.element(boundBy: 0), in: app)
        visible(app.navigationBars["设置"], in: app)
        tap(mode, in: app)
        XCTAssertEqual(mode.value as? String, original == "1" ? "0" : "1")
        tap(app.buttons["偏好备份与恢复"], in: app)
        tap(app.buttons[savedID], in: app)
        visible(app.navigationBars["恢复预览"], in: app)
        let change = app.descendants(matching: .any)["preferences-backup-change.professional"]
        visible(change, in: app)
        XCTAssertTrue(change.label.contains("专业模式"))
        XCTAssertTrue(change.label.contains("当前"))
        XCTAssertTrue(change.label.contains("恢复后"))
        tap(app.buttons["恢复这些偏好"], in: app)
        tap(app.alerts.firstMatch.buttons["备份当前偏好并恢复"], in: app)
        visible(app.staticTexts["已恢复并读回校验。"], in: app)
        let created = preferenceIDs(in: app).subtracting(prior)
        XCTAssertEqual(created.count, 2, "Expected the saved copy and pre-restore backup")
        XCTAssertTrue(created.contains(savedID))

        // A new process must load the restored value, not a cached view model.
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 4))
        let relaunched = launch(scenario: "preferences-relaunch")
        XCTAssertEqual(professionalMode(in: relaunched).value as? String, original)
        tap(relaunched.buttons["偏好备份与恢复"], in: relaunched)
        XCTAssertEqual(preferenceIDs(in: relaunched), prior.union(created))
        // Only remove copies this journey actually created.
        for id in created.sorted() {
            managePreferenceCopy(id, in: relaunched)
            tap(relaunched.buttons["删除"].firstMatch, in: relaunched)
            tap(relaunched.alerts.firstMatch.buttons["删除"], in: relaunched)
            visible(relaunched.staticTexts["本机备份已删除。"], in: relaunched)
            XCTAssertTrue(relaunched.buttons[id].waitForNonExistence(timeout: 4))
        }
        XCTAssertEqual(preferenceIDs(in: relaunched), prior)
    }
}
