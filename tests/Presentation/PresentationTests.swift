// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import GestaltX

/// These checks render the product's actual views in an XCTest host.
/// No shipping executable, simulated success, or device session is involved.
final class PresentationTests: XCTestCase {
    @MainActor
    func testContrastOfTextOnProductionSurfaces() throws {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        func luma(_ color: Color) throws -> Double {
            let value = UIColor(color).resolvedColor(with: traits)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(value.getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual(a, 1, accuracy: 0.001)
            return LilaColors.relativeLuminance(red: Double(r), green: Double(g), blue: Double(b))
        }
        for canvas in [LilaColors.lightBackground, LilaColors.surface, LilaColors.selection, LilaColors.secondarySurface] {
            for text in [LilaColors.ink, LilaColors.muted, LilaColors.selectedInk] {
                let ratio = try LilaColors.contrastRatio(luma(text), luma(canvas))
                XCTAssertGreaterThanOrEqual(ratio, 4.5)
            }
        }
        let accentRatio = try LilaColors.contrastRatio(luma(LilaColors.brand), luma(LilaColors.lightBackground))
        XCTAssertGreaterThanOrEqual(accentRatio, 4.5)
    }

    @MainActor
    func testSearchAndProjectionCost() {
        let start = ContinuousClock.now
        var found = 0
        for _ in 0..<1000 {
            for query in ["网络", "settings", "ＤＮＳ 订阅", "eSIM", "暂无此项"] {
                found += LilaFeatureRegistry.search(query).count
            }
        }
        print("5,000 production directory searches on simulator: \(start.duration(to: .now))")
        XCTAssertGreaterThanOrEqual(found, 4_000)
    }

    @MainActor
    private func readings() async -> AuroraHomeSnapshotInputs {
        let identity = LilaDeviceIdentity.current
        let disk = await Task.detached(priority: .utility) { DiskCapacity.read() }.value
        let storage = disk.availableBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        return AuroraHomeSnapshotInputs(
            versionLabel: GestaltBrand.versionLabel,
            model: identity.marketingName + " · " + LilaCopy.localized("模拟器", "Simulator"),
            system: identity.systemVersion, architecture: identity.architecture, hardwareID: identity.hardwareIdentifier,
            battery: AL("Unavailable"), storage: storage ?? AL("Unavailable"),
            network: AL("Not Checked"), networkStatus: .notChecked,
            pairing: AL("Not Checked"), favoriteIDs: [], recentIDs: [])
    }

    func testBundledNoticesOpenInTheLicenseReader() async {
        let notices = await Task.detached {
            LicenseTextView.loadParagraphs(name: "ThirdPartyNotices")
        }.value
        let text = notices.joined(separator: " ")
        XCTAssertTrue(text.contains("DeviceKit"))
        XCTAssertTrue(text.contains("ZIPFoundation"))
        XCTAssertEqual(LicenseTextView.loadParagraphs(name: "missing-test-file"),
                       [L("License text could not be loaded.")])
    }

    @MainActor
    func testInformationAndOnboarding() async throws {
        let size = CGSize(width: 402, height: 874)
        try await capture(NavigationStack { AboutView() }, named: "about", size: size)
        try await capture(NavigationStack { LilaShiftPrivacyView() }, named: "privacy", size: size)
        try await capture(WelcomeView(onContinue: {}, isReview: true), named: "notice", size: size)
        try await capture(LilaIntroView(onAccept: {}, onBrowse: {}, isReview: true),
                          named: "intro", size: CGSize(width: 375, height: 667))
    }

    @MainActor
    func testNetworkToolsAndFailedBackupSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let vault = NetworkHubVault(root: root, service: "LilaShift.NetworkHub.tests." + UUID().uuidString)
        let model = NetworkHubModel(vault: vault, syncReminders: { _ in })
        try await model.loadLocalLibrary()
        let size = CGSize(width: 402, height: 874)
        try await capture(NavigationStack { AuroraToolsView(networkOnly: true) }, named: "network-tools", size: size)
        try await capture(NavigationStack { NetworkHubSubscriptionsView(model: model) },
                          named: "subscriptions", size: size)
        model.previewBackup(root.appending(path: "missing.lilanetbackup"), recoveryKey: "")
        await model.waitForCurrentOperation()
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.pendingRestore)
        try await capture(NavigationStack { NetworkHubBackupView(model: model, stopTunnel: {}) },
                          named: "network-backup-error", size: size)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    @MainActor
    private func capture<V: View>(_ screen: V, named name: String, size: CGSize, textSize: DynamicTypeSize = .large) async throws {
        let view = screen
            .environment(\.dynamicTypeSize, textSize)
            .environment(\.colorScheme, .light)
            .tint(LilaColors.brand)
        let controller = UIHostingController(rootView: view)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window: UIWindow
        if let scene { window = UIWindow(windowScene: scene) }
        else { window = UIWindow(frame: CGRect(origin: .zero, size: size)) }
        window.overrideUserInterfaceStyle = .light
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        // Allow initial tasks, navigation layout and asynchronous List cell presentation.
        try await Task.sleep(for: .milliseconds(720))
        controller.view.layoutIfNeeded()
        let bounds = controller.view.bounds
        XCTAssertEqual(bounds.size.width, size.width, accuracy: 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            let drew = controller.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            XCTAssertTrue(drew, name)
        }
        let data = try XCTUnwrap(image.pngData())
        let item = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        item.name = "LilaShift-\(name)"
        item.lifetime = .keepAlways
        add(item)
        XCTAssertGreaterThan(data.count, 12000, "A blank screen is not a usable capture: \(name)")
        print("View capture \(name): \(Int(bounds.width)) × \(Int(bounds.height)) pt, \(data.count) bytes")
    }

    @MainActor
    func testFiveTabScreensAndPreferenceDetails() async throws {
        let oldGrid = UserDefaults.standard.object(forKey: LilaUsageStore.gridKey)
        defer { UserDefaults.standard.set(oldGrid, forKey: LilaUsageStore.gridKey) }
        UserDefaults.standard.set(true, forKey: LilaUsageStore.gridKey)
        let inputs = await readings()
        let size = CGSize(width: 402, height: 874)
        for tab in LilaCategory.allCases {
            var state = AuroraProductNavigation()
            state.selectCategory(tab)
            try await capture(AuroraProductTabs(navigation: .constant(state), homeInputs: inputs),
                              named: tab.rawValue, size: size)
        }
        try await capture(NavigationStack { AuroraSettingsView() }, named: "settings", size: size)
        try await capture(NavigationStack { LilaPreferencesBackupView() }, named: "preferences", size: size)
        try await capture(NavigationStack {
            ScrollView { DeviceDiagnosticsCard().padding(LilaSpacing.large) }
                .navigationTitle(LilaCopy.localized("设备详情", "Device Details")).lilaPageBackground()
        }, named: "device", size: size)
    }

    @MainActor
    func testNarrowAndWideReadingLayouts() async throws {
        let inputs = await readings()
        try await capture(NavigationStack { AuroraHomeView(snapshotInputs: inputs) },
                          named: "small-home", size: CGSize(width: 375, height: 667))
        try await capture(NavigationStack { AuroraToolsView() }, named: "accessible-tools",
                          size: CGSize(width: 375, height: 812), textSize: .accessibility2)
        try await capture(NavigationStack { AuroraProfileView() }, named: "large-profile",
                          size: CGSize(width: 440, height: 956))
        try await capture(NavigationStack { LilaCreationStudioView() }, named: "tablet-width-studio",
                          size: CGSize(width: 820, height: 1180))
    }
}
