// SPDX-License-Identifier: GPL-3.0-only
// Device identity, screen observations, volume budgets and diagnostics.
// Runtime tests use public APIs. Panel size, Display Zoom and actual
// biometric hardware still require separate checks on physical devices.
import Foundation
import LocalAuthentication
import UIKit
import XCTest
@testable import GestaltX

final class DeviceDiagnosticsTests: XCTestCase {
    func testLateSystemReadingDoesNotHideACompletedReading() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        async let waiting = DeviceDiagnosticsReader.measure(within: 0.1) {
            _ = gate.wait(timeout: .now() + 5)
            return 12
        }
        let actual = await DeviceDiagnosticsReader.measure { 88 }
        let late = await waiting
        XCTAssertEqual(actual, 88)
        XCTAssertNil(late, "Timed-out readings must remain unknown")
    }


    // MARK: - Device identity

    private func identity(machine: String?, simulator: Bool = false,
                          simulatorModel: String? = nil) -> LilaDeviceIdentity {
        LilaDeviceIdentity(machine: machine, isSimulator: simulator,
                           simulatorModel: simulatorModel, systemName: "iOS",
                           version: "26.1", versionDescription: "Version 26.1 (Build 23B85)")
    }

    func testPhysicalDeviceIgnoresSimulatorProfileAndSeparatesBuild() {
        let device = identity(machine: "iPhone18,4", simulatorModel: "iPhone15,3")
        XCTAssertFalse(device.isSimulator)
        XCTAssertEqual(device.marketingName, "iPhone Air")
        XCTAssertEqual(device.hardwareIdentifier, "iPhone18,4")
        XCTAssertNotEqual(device.architecture, device.hardwareIdentifier)
        XCTAssertEqual(device.systemVersion, "iOS 26.1")
        XCTAssertEqual(device.systemBuild, "23B85")
    }

    func testSimulatorUsesProfileWithoutReportingHostAsHardware() {
        let device = identity(machine: "arm64", simulator: true, simulatorModel: "iPhone17,1")
        XCTAssertTrue(device.isSimulator)
        XCTAssertEqual(device.hardwareIdentifier, "iPhone17,1")
        XCTAssertEqual(device.marketingName, "iPhone 16 Pro")
        for host in ["arm64", "i386", "x86_64", "iPhone18,4"] {
            let noProfile = identity(machine: host, simulator: true)
            XCTAssertNil(noProfile.modelIdentifier)
            XCTAssertEqual(noProfile.hardwareIdentifier, AL("Unavailable"))
            XCTAssertEqual(noProfile.marketingName, AL("Unavailable"))
        }
    }

    func testMalformedIdentifiersAreNotHardwareOrMarketingNames() {
        for raw in ["", "iPhone", "arm64", "x86_64", "iPhone18,4\n", "iPad7,4X", "Mac14,2"] {
            XCTAssertNil(identity(machine: raw).modelIdentifier, raw)
            XCTAssertNil(identity(machine: nil, simulator: true, simulatorModel: raw).modelIdentifier, raw)
            XCTAssertNil(LilaDeviceIdentity.marketingName(for: raw), raw)
        }
    }

    func testUnknownDeviceRetainsActualHardwareIdentifierOnly() {
        let device = identity(machine: "iPhone99,9")
        XCTAssertEqual(device.hardwareIdentifier, "iPhone99,9")
        XCTAssertEqual(device.marketingName, AL("Unavailable"))
        XCTAssertNotEqual(device.hardwareIdentifier, device.architecture)
        XCTAssertNil(DeviceKitModelTable.spec(forIdentifier: device.hardwareIdentifier))
    }

    func testNameOnlyMappingDoesNotInventScreenMeasurements() {
        let device = LilaDeviceIdentity(
            machine: "iPad13,1", isSimulator: false, simulatorModel: nil,
            systemName: "iPadOS", version: "26.2", versionDescription: "版本 26.2（版号 23C55）")
        XCTAssertEqual(device.marketingName, "iPad Air (4th generation)")
        XCTAssertEqual(device.systemVersion, "iPadOS 26.2")
        XCTAssertEqual(device.systemBuild, "23C55")
        XCTAssertNil(DeviceKitModelTable.spec(forIdentifier: device.hardwareIdentifier))
        XCTAssertEqual(LilaDeviceIdentity.marketingName(for: "iPad17,3"), "iPad Pro (13-inch) (M5)")
        XCTAssertEqual(LilaDeviceIdentity.marketingName(for: "iPhone19,3"), "iPhone 18 Pro Max")
        XCTAssertNil(LilaDeviceIdentity.marketingName(for: "iPad99,1"))
    }

    func testLocalizedBuildNumbersAndUnknownFormats() {
        XCTAssertEqual(LilaDeviceIdentity.buildNumber(in: "版本 26.0 (版号23A5021f)"), "23A5021f")
        XCTAssertEqual(LilaDeviceIdentity.buildNumber(in: "Version 26.2 (23C55)"), "23C55")
        for invalid in ["", "26.2", "(Build 26.0)", "Build 23A123", "(23A123X)", "(23A1 23A2)",
                        "(Build ABC23C55)", "Version 26 (Build 23A123"] {
            XCTAssertNil(LilaDeviceIdentity.buildNumber(in: invalid), invalid)
        }
    }

    @MainActor
    func testMissingWindowStillReportsMemoryAndKeepsDisplayReadingsUnavailable() async {
        let report = await DeviceDiagnosticsReader.read(screen: nil)
        XCTAssertEqual(report.physicalMemoryBytes, ProcessInfo.processInfo.physicalMemory)
        XCTAssertNil(report.brightness.percent)
        XCTAssertNil(report.screenMetrics.nativeResolution)
        XCTAssertNil(report.screenMetrics.pointSize)
        XCTAssertNil(report.screenMetrics.zoomEstimate)
        XCTAssertNil(report.maximumRefreshRate)
        XCTAssertEqual(DeviceDiagnosticsReader.recentReport(for: nil)?.measuredAt, report.measuredAt)
        XCTAssertNil(DeviceDiagnosticsReader.recentReport(for: UIScreen.main))
    }

    func testRelayCheckRequiresAnExplicitHTTPSModelList() throws {
        for input in ["http://example.com", "https://user:pass@example.com",
                      "https://example.com/v1?k=v", "https://example.com/#fragment"] {
            XCTAssertNil(SiriRelayCheck.endpoint(input))
        }
        XCTAssertEqual(SiriRelayCheck.endpoint("https://example.com/v1/")?.absoluteString,
                       "https://example.com/v1/models")
        let response = Data(#"{"data":[{"id":"test-model"}]}"#.utf8)
        XCTAssertTrue(try SiriRelayCheck.listsModel("test-model", in: response))
        XCTAssertFalse(try SiriRelayCheck.listsModel("missing", in: response))
        XCTAssertThrowsError(try SiriRelayCheck.listsModel("missing", in: Data("{}".utf8)))
    }

    @MainActor
    func testCurrentIdentityMatchesPublicRuntime() {
        let device = LilaDeviceIdentity.current
        XCTAssertEqual(device.systemVersion, UIDevice.current.systemName + " " + UIDevice.current.systemVersion)
        #if targetEnvironment(simulator)
        XCTAssertTrue(device.isSimulator)
        let profile = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
        if let profile, profile.hasPrefix("iPad") || profile.hasPrefix("iPhone") {
            XCTAssertEqual(device.modelIdentifier, profile)
        }
        #else
        XCTAssertFalse(device.isSimulator)
        #endif
        #if arch(arm64)
        XCTAssertEqual(device.architecture, "arm64")
        #elseif arch(x86_64)
        XCTAssertEqual(device.architecture, "x86_64")
        #endif
    }

    // MARK: - Model table

    @MainActor
    func testHomeUsesTheSameDeviceNamesAsDiagnostics() {
        for spec in DeviceKitModelTable.allSpecs {
            XCTAssertEqual(AuroraHomeView.marketingName(for: spec.identifier), spec.modelName)
        }
        XCTAssertEqual(LilaFeatureRegistry.feature(id: "page.deviceDiagnostics")?.auroraDestination,
                       .diagnostic(.deviceDiagnostics))
    }

    func testIPhoneAirMapsToCorrectModelAndScreen() {
        let spec = DeviceKitModelTable.spec(forIdentifier: "iPhone18,4")
        XCTAssertEqual(spec?.modelName, "iPhone Air")
        XCTAssertEqual(spec?.diagonalInches, 6.5)
        XCTAssertEqual(spec?.pixelsPerInch, 460)
        XCTAssertEqual(spec?.pixelWidth, 1260)
        XCTAssertEqual(spec?.pixelHeight, 2736)
        XCTAssertEqual(spec?.aspectRatioText, "19.5:9")
        XCTAssertEqual(DeviceKitModelTable.modelName(forIdentifier: "iPhone18,4"), "iPhone Air")
    }

    func testIPhone18ProMaxMaps() {
        let spec = DeviceKitModelTable.spec(forIdentifier: "iPhone19,7")
        XCTAssertEqual(spec?.modelName, "iPhone 18 Pro Max")
        XCTAssertEqual(spec?.diagonalInches, 6.9)
        XCTAssertEqual(spec?.pixelsPerInch, 460)
        XCTAssertEqual(spec?.pixelWidth, 1320)
        XCTAssertEqual(spec?.pixelHeight, 2868)
        XCTAssertEqual(spec?.aspectRatioText, "19.6:9")
    }

    func testOlderModelsMap() {
        let x = DeviceKitModelTable.spec(forIdentifier: "iPhone10,3")
        XCTAssertEqual(x?.modelName, "iPhone X")
        XCTAssertEqual(x?.pixelsPerInch, 458)
        XCTAssertEqual(x?.pixelWidth, 1125)
        XCTAssertEqual(x?.pixelHeight, 2436)
        XCTAssertEqual(x?.aspectRatioText, "19.5:9")

        let fourteen = DeviceKitModelTable.spec(forIdentifier: "iPhone14,7")
        XCTAssertEqual(fourteen?.modelName, "iPhone 14")
        XCTAssertEqual(fourteen?.pixelsPerInch, 460)

        let se = DeviceKitModelTable.spec(forIdentifier: "iPhone8,4")
        XCTAssertEqual(se?.modelName, "iPhone SE (1st generation)")
        XCTAssertEqual(se?.diagonalInches, 4.0)
        XCTAssertEqual(se?.pixelsPerInch, 326)
        XCTAssertEqual(se?.pixelWidth, 640)
        XCTAssertEqual(se?.pixelHeight, 1136)
        XCTAssertEqual(se?.aspectRatioText, "16:9")
    }

    /// Unknown devices and iPads have no iPhone screen specification.
    /// Their name and hardware identifier are resolved independently.
    func testUnknownIdentifierIsNilNotGuessed() {
        XCTAssertNil(DeviceKitModelTable.spec(forIdentifier: "iPhone99,9"))
        XCTAssertNil(DeviceKitModelTable.modelName(forIdentifier: "iPhone99,9"))
        XCTAssertNil(DeviceKitModelTable.spec(forIdentifier: "iPad13,1"))
        XCTAssertNil(DeviceKitModelTable.spec(forIdentifier: ""))
    }

    /// A duplicated identifier in the table would make the lookup
    /// ambiguous: the table must carry each identifier once.
    func testTableIdentifiersAreUnique() {
        let identifiers = DeviceKitModelTable.allSpecs.map(\.identifier)
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
        XCTAssertFalse(identifiers.isEmpty)
    }

    /// Every table entry must be physically sane: portrait pixels,
    /// a real diagonal, and a PPI Apple actually shipped.
    func testTableSpecsAreSane() {
        for spec in DeviceKitModelTable.allSpecs {
            XCTAssertGreaterThan(spec.pixelWidth, 0, spec.identifier)
            XCTAssertGreaterThan(spec.pixelHeight, spec.pixelWidth, spec.identifier)
            XCTAssertGreaterThan(spec.diagonalInches, 0, spec.identifier)
            XCTAssertLessThanOrEqual(spec.diagonalInches, 7.0, spec.identifier)
            XCTAssertTrue([326, 401, 458, 460, 476].contains(spec.pixelsPerInch), spec.identifier)
            XCTAssertFalse(spec.modelName.isEmpty, spec.identifier)
        }
    }

    func testAspectRatioTextIsComputedFromPixels() {
        let pro = DeviceKitModelTable.spec(forIdentifier: "iPhone17,1")
        XCTAssertEqual(pro?.aspectRatioText, "19.6:9")
        let eight = DeviceKitModelTable.spec(forIdentifier: "iPhone10,1")
        XCTAssertEqual(eight?.aspectRatioText, "16:9")
        let mini = DeviceKitModelTable.spec(forIdentifier: "iPhone13,1")
        XCTAssertEqual(mini?.aspectRatioText, "19.5:9")
    }

    // MARK: - Screen metrics

    func testScreenMetricsFromKnownModel() {
        let metrics = DeviceScreenMetrics.from(
            identifier: "iPhone18,4",
            points: CGSize(width: 420, height: 912),
            pixels: CGSize(width: 1260, height: 2736),
            scale: 3.0, nativeScale: 3.0)
        XCTAssertEqual(metrics.modelName, "iPhone Air")
        XCTAssertEqual(metrics.diagonalInches, 6.5)
        XCTAssertEqual(metrics.pixelsPerInch, 460)
        XCTAssertEqual(metrics.aspectRatioText, "19.5:9")
        XCTAssertEqual(metrics.pointsWidth, 420)
        XCTAssertEqual(metrics.pointsHeight, 912)
        XCTAssertEqual(metrics.pixelWidth, 1260)
        XCTAssertEqual(metrics.pixelHeight, 2736)
        XCTAssertFalse(metrics.isZoomed)
        XCTAssertNil(metrics.unmappedIdentifierReason)
    }

    /// An unmapped model still reports the live readings; only the
    /// table facts (PPI, size, ratio) are unavailable, with the
    /// identifier named in the reason.
    func testScreenMetricsUnknownModelKeepsLiveReadings() {
        let metrics = DeviceScreenMetrics.from(
            identifier: "iPhone99,9",
            points: CGSize(width: 420, height: 912),
            pixels: CGSize(width: 1260, height: 2736),
            scale: 3.0, nativeScale: 3.0)
        XCTAssertNil(metrics.modelName)
        XCTAssertNil(metrics.diagonalInches)
        XCTAssertNil(metrics.pixelsPerInch)
        XCTAssertNil(metrics.aspectRatioText)
        XCTAssertEqual(metrics.pixelWidth, 1260)
        XCTAssertEqual(metrics.pixelHeight, 2736)
        XCTAssertNotNil(metrics.unmappedIdentifierReason)
        XCTAssertTrue(metrics.unmappedIdentifierReason?.contains("iPhone99,9") ?? false)
    }

    func testScreenMetricsNilIdentifierHasReason() {
        let metrics = DeviceScreenMetrics.from(
            identifier: nil,
            points: CGSize(width: 390, height: 844),
            pixels: CGSize(width: 1170, height: 2532),
            scale: 3.0, nativeScale: 3.0)
        XCTAssertNil(metrics.modelName)
        XCTAssertEqual(metrics.pixelWidth, 1170)
        XCTAssertNotNil(metrics.unmappedIdentifierReason)
    }

    /// Display Zoom is `nativeScale > scale`, not `!=`: a zoomed
    /// screen renders fewer points than the panel holds, while a
    /// downsampled Plus model has nativeScale SMALLER than scale
    /// (2.608 vs 3.0) in standard mode and must not read as zoomed.
    func testDisplayZoomDerivation() {
        let zoomed = DeviceScreenMetrics.from(
            identifier: "iPhone15,3",
            points: CGSize(width: 402, height: 874),
            pixels: CGSize(width: 1290, height: 2796),
            scale: 2.88, nativeScale: 3.0)
        XCTAssertTrue(zoomed.isZoomed)

        let standard = DeviceScreenMetrics.from(
            identifier: "iPhone15,3",
            points: CGSize(width: 430, height: 932),
            pixels: CGSize(width: 1290, height: 2796),
            scale: 3.0, nativeScale: 3.0)
        XCTAssertFalse(standard.isZoomed)

        let plusStandard = DeviceScreenMetrics.from(
            identifier: "iPhone10,2",
            points: CGSize(width: 414, height: 736),
            pixels: CGSize(width: 1080, height: 1920),
            scale: 3.0, nativeScale: 2.608)
        XCTAssertFalse(plusStandard.isZoomed, "A downsampled Plus model in standard mode is not zoomed")
    }

    func testCurrentDisplayKeepsItsOwnDimensionsDespiteModelReference() {
        let metrics = DeviceScreenMetrics.from(
            identifier: "iPhone18,4", points: CGSize(width: 1_024, height: 768),
            pixels: CGSize(width: 2_048, height: 1_536), scale: 2, nativeScale: 2)
        XCTAssertEqual(metrics.spec?.pixelWidth, 1_260)
        XCTAssertEqual(metrics.nativeResolution, "2048 × 1536 px")
        XCTAssertEqual(metrics.pointsWidth, 1_024)
        XCTAssertEqual(metrics.pointsHeight, 768)
        XCTAssertEqual(metrics.zoomEstimate, false)
    }

    func testInvalidReadingsCannotBecomeRealNumbersOrStandardZoom() {
        let metrics = DeviceScreenMetrics.from(
            identifier: "iPhone18,4", points: .zero,
            pixels: CGSize(width: CGFloat.infinity, height: CGFloat.nan),
            scale: 0, nativeScale: .nan)
        XCTAssertNil(metrics.nativeResolution)
        XCTAssertNil(metrics.pointSize)
        XCTAssertNil(metrics.zoomEstimate)
        XCTAssertNil(ScreenBrightness.from(.nan).percent)
        XCTAssertNil(ScreenBrightness.from(.infinity).percent)
    }

    // MARK: - Biometrics

    func testBiometricsFaceIDUsable() {
        let status = BiometricStatus.from(biometryType: .faceID, canEvaluate: true, error: nil)
        XCTAssertEqual(status.kind, .faceID)
        XCTAssertEqual(status.kind.title, "Face ID")
        XCTAssertTrue(status.canEvaluate)
        XCTAssertNil(status.detail)
    }

    func testBiometricsTouchIDNotEnrolled() {
        let error = LAError(.biometryNotEnrolled) as NSError
        let status = BiometricStatus.from(biometryType: .touchID, canEvaluate: false, error: error)
        XCTAssertEqual(status.kind, .touchID)
        XCTAssertEqual(status.kind.title, "Touch ID")
        XCTAssertFalse(status.canEvaluate)
        XCTAssertEqual(status.detail, L("No biometric is enrolled on this device."))
    }

    func testBiometricsNoSensor() {
        let status = BiometricStatus.from(biometryType: .none, canEvaluate: false, error: nil)
        XCTAssertEqual(status.kind, .none)
        XCTAssertEqual(status.kind.title, L("None"))
        XCTAssertFalse(status.canEvaluate)
        XCTAssertNotNil(status.detail)
        XCTAssertEqual(status.detail, L("No Face ID or Touch ID hardware was detected."))
    }

    func testBiometricsLockout() {
        let error = LAError(.biometryLockout) as NSError
        let status = BiometricStatus.from(biometryType: .faceID, canEvaluate: false, error: error)
        XCTAssertFalse(status.canEvaluate)
        XCTAssertNotNil(status.detail)
        XCTAssertEqual(status.detail, L("Biometrics are locked out. Unlock with the device passcode first."))
    }

    func testBiometricReasonMapping() {
        XCTAssertNil(BiometricStatus.reason(for: nil))
        XCTAssertEqual(
            BiometricStatus.reason(for: LAError(.biometryNotAvailable) as NSError),
            L("Biometric hardware is not available on this device."))
        XCTAssertEqual(
            BiometricStatus.reason(for: LAError(.passcodeNotSet) as NSError),
            L("No device passcode is set."))
        let foreign = NSError(
            domain: "com.example.test", code: 7,
            userInfo: [NSLocalizedDescriptionKey: "custom reason"])
        XCTAssertEqual(BiometricStatus.reason(for: foreign), "custom reason")
    }

    // MARK: - Brightness

    func testBrightnessPercentAndClamping() {
        XCTAssertEqual(ScreenBrightness.from(0.5).percent, 50)
        XCTAssertEqual(ScreenBrightness.from(1.5).value, 1.0)
        XCTAssertEqual(ScreenBrightness.from(1.5).percent, 100)
        XCTAssertEqual(ScreenBrightness.from(-0.2).value, 0.0)
        XCTAssertEqual(ScreenBrightness.from(-0.2).percent, 0)
        XCTAssertEqual(ScreenBrightness.from(0.333).percent, 33)
    }

    // MARK: - Disk capacity

    func testFreeBytesRemainDistinctFromCapacityBudgetsAndMemory() {
        let disk = DiskCapacity.from(opportunistic: 3, important: 8, total: 100, available: 0)
        XCTAssertEqual(disk.availableBytes, 0)
        XCTAssertEqual(disk.opportunisticBytes, 3)
        XCTAssertEqual(disk.importantBytes, 8)
        let report = DeviceDiagnosticsReport(
            screenMetrics: .from(identifier: nil, points: .zero, pixels: .zero, scale: 1, nativeScale: 1),
            biometrics: .init(kind: .none, canEvaluate: false, detail: nil),
            isLowPowerModeEnabled: true, brightness: .from(0.5), diskCapacity: disk,
            measuredAt: Date(), physicalMemoryBytes: 4_294_967_296)
        XCTAssertEqual(report.physicalMemoryBytes, 4_294_967_296)
        XCTAssertEqual(report.diskCapacity.totalBytes, 100)
        XCTAssertEqual(report.diskCapacity.availableBytes, 0)
    }

    func testInvalidCapacityNeverFallsBackToAnotherBudget() {
        let partial = DiskCapacity.from(opportunistic: -1, important: 500, total: 0, available: -1)
        XCTAssertNil(partial.availableBytes)
        XCTAssertNil(partial.totalBytes)
        XCTAssertNil(partial.opportunisticBytes)
        XCTAssertEqual(partial.importantBytes, 500)
        let failure = DiskCapacity.from(opportunistic: 10, important: 10, total: 100,
                                        available: 1, unavailableReason: "unavailable")
        XCTAssertNil(failure.availableBytes)
        XCTAssertNil(failure.importantBytes)
        XCTAssertNil(failure.totalBytes)
    }

    func testDiskCapacityFromValues() {
        let capacity = DiskCapacity.from(
            opportunistic: 1_000, important: 2_000, total: 64_000_000_000)
        XCTAssertEqual(capacity.opportunisticBytes, 1_000)
        XCTAssertEqual(capacity.importantBytes, 2_000)
        XCTAssertEqual(capacity.totalBytes, 64_000_000_000)
        XCTAssertNil(capacity.unavailableReason)
    }

    func testDiskCapacityUnavailableState() {
        let capacity = DiskCapacity.from(
            opportunistic: nil, important: nil, total: nil,
            unavailableReason: "volume not found")
        XCTAssertNil(capacity.availableBytes)
        XCTAssertNil(capacity.opportunisticBytes)
        XCTAssertNil(capacity.importantBytes)
        XCTAssertNil(capacity.totalBytes)
        XCTAssertEqual(capacity.unavailableReason, "volume not found")
    }

    /// A real read over a real volume: the temp directory's volume
    /// must report positive available and total capacity.
    func testDiskCapacityLiveReadFromTempDirectory() {
        let capacity = DiskCapacity.read(volumeURL: FileManager.default.temporaryDirectory)
        XCTAssertNil(capacity.unavailableReason)
        XCTAssertNotNil(capacity.availableBytes)
        XCTAssertGreaterThanOrEqual(capacity.availableBytes ?? -1, 0)
        XCTAssertNotNil(capacity.opportunisticBytes)
        XCTAssertNotNil(capacity.totalBytes)
        XCTAssertGreaterThan(capacity.opportunisticBytes ?? 0, 0)
        XCTAssertGreaterThan(capacity.totalBytes ?? 0, 0)
    }

    func testDiskCapacityReadFromMissingPathIsUnavailable() {
        let missing = URL(fileURLWithPath: "/nonexistent-w1-devicekit-volume")
        let capacity = DiskCapacity.read(volumeURL: missing)
        XCTAssertNil(capacity.availableBytes)
        XCTAssertNil(capacity.opportunisticBytes)
        XCTAssertNil(capacity.importantBytes)
        XCTAssertNil(capacity.totalBytes)
        XCTAssertNotNil(capacity.unavailableReason)
        XCTAssertFalse(capacity.unavailableReason?.isEmpty ?? true)
    }

    // MARK: - Report assembly

    func testReportAssembly() {
        let measuredAt = Date(timeIntervalSince1970: 2_000_000)
        let metrics = DeviceScreenMetrics.from(
            identifier: "iPhone18,4",
            points: CGSize(width: 420, height: 912),
            pixels: CGSize(width: 1260, height: 2736),
            scale: 3.0, nativeScale: 3.0)
        let report = DeviceDiagnosticsReport(
            screenMetrics: metrics,
            biometrics: BiometricStatus(kind: .faceID, canEvaluate: true, detail: nil),
            isLowPowerModeEnabled: false,
            brightness: ScreenBrightness.from(0.75),
            diskCapacity: DiskCapacity.from(opportunistic: 10, important: 20, total: 30),
            measuredAt: measuredAt)
        XCTAssertEqual(report.screenMetrics.modelName, "iPhone Air")
        XCTAssertEqual(report.biometrics.kind, .faceID)
        XCTAssertFalse(report.isLowPowerModeEnabled)
        XCTAssertEqual(report.brightness.percent, 75)
        XCTAssertEqual(report.diskCapacity.totalBytes, 30)
        XCTAssertEqual(report.measuredAt, measuredAt)
        XCTAssertEqual(report, report)
    }

    // MARK: - W1 registration

    func testRegistrationHasFiveItems() {
        XCTAssertEqual(W1DeviceDiagnosticsRegistration.items.count, 5)
        XCTAssertEqual(W1DeviceDiagnosticsRegistration.allIDs.count, 5)
    }

    func testRegistrationItemsAreWellFormed() {
        let expectedSections: Set<String> = ["screen", "biometrics", "lowPower", "brightness", "disk"]
        var sections: Set<String> = []
        var chineseTitles: Set<String> = []
        for item in W1DeviceDiagnosticsRegistration.items {
            XCTAssertTrue(item.id.hasPrefix("w1."), item.id)
            XCTAssertFalse(item.chineseTitle.isEmpty, item.id)
            XCTAssertFalse(item.englishTitle.isEmpty, item.id)
            XCTAssertFalse(item.description.isEmpty, item.id)
            XCTAssertEqual(item.category, .deviceDiagnostics, item.id)
            XCTAssertEqual(item.viewType, "DeviceDiagnosticsCard", item.id)
            XCTAssertEqual(item.viewType, W1DeviceDiagnosticsRegistration.viewType, item.id)
            sections.insert(item.section)
            chineseTitles.insert(item.chineseTitle)
        }
        XCTAssertEqual(sections, expectedSections)
        XCTAssertEqual(chineseTitles.count, 5, "Chinese titles must be distinct")
    }

    func testRegistrationChineseTitles() {
        let titles = W1DeviceDiagnosticsRegistration.items.map(\.chineseTitle)
        XCTAssertTrue(titles.contains("屏幕物理指标"))
        XCTAssertTrue(titles.contains("生物识别硬件"))
        XCTAssertTrue(titles.contains("低电量模式"))
        XCTAssertTrue(titles.contains("屏幕亮度"))
        XCTAssertTrue(titles.contains("可用磁盘容量"))
    }
}
