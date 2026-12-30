// SPDX-License-Identifier: GPL-3.0-only
// Device diagnostics use public APIs and a bundled model reference.
// The live screen and app volume remain independent of model lookup.
// Model specifications are reference values, never measurements.
import Foundation
import LocalAuthentication
import UIKit

// MARK: - Model screen table (ported from DeviceKit, MIT)

// One model's fixed screen facts. The identifier is the
// `hw.machine` string (for example `iPhone18,4`); the pixel
// resolution, diagonal and PPI are that model's published Apple
// tech-spec values. The aspect ratio is computed from the pixels,
// never stored, so it cannot drift from the resolution.
struct DeviceModelScreenSpec: Equatable, Codable, Sendable {
    let identifier: String
    let modelName: String
    let diagonalInches: Double
    let pixelsPerInch: Int
    let pixelWidth: Int
    let pixelHeight: Int

    /// The aspect ratio as "19.5:9" / "16:9", computed from the
    /// pixel resolution (height / width, scaled to ":9" and rounded
    /// to one decimal). Whole ratios drop the ".0".
    var aspectRatioText: String {
        let ratio = Double(pixelHeight) / Double(pixelWidth) * 9.0
        let rounded = (ratio * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return "\(Int(rounded)):9"
        }
        return String(format: "%.1f:9", rounded)
    }
}

/// The identifier → model-name mapping ported from
/// devicekit/DeviceKit 5.10.0 (MIT, Copyright (c) 2015 Dennis
/// Weissmann — see THIRD_PARTY_NOTICES.md). This table covers
/// iPhones with known screen specifications. Additional name-only
/// mappings live in LilaDeviceIdentity. Missing specifications stay nil.
enum DeviceKitModelTable {
    static let sourceVersion = "5.10.0"
    static let sourceURL = "https://github.com/devicekit/DeviceKit"

    static let allSpecs: [DeviceModelScreenSpec] = [
        DeviceModelScreenSpec(identifier: "iPhone7,2", modelName: "iPhone 6", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone7,1", modelName: "iPhone 6 Plus", diagonalInches: 5.5, pixelsPerInch: 401, pixelWidth: 1080, pixelHeight: 1920),
        DeviceModelScreenSpec(identifier: "iPhone8,1", modelName: "iPhone 6s", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone8,2", modelName: "iPhone 6s Plus", diagonalInches: 5.5, pixelsPerInch: 401, pixelWidth: 1080, pixelHeight: 1920),
        DeviceModelScreenSpec(identifier: "iPhone8,4", modelName: "iPhone SE (1st generation)", diagonalInches: 4.0, pixelsPerInch: 326, pixelWidth: 640, pixelHeight: 1136),
        DeviceModelScreenSpec(identifier: "iPhone9,1", modelName: "iPhone 7", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone9,3", modelName: "iPhone 7", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone9,2", modelName: "iPhone 7 Plus", diagonalInches: 5.5, pixelsPerInch: 401, pixelWidth: 1080, pixelHeight: 1920),
        DeviceModelScreenSpec(identifier: "iPhone9,4", modelName: "iPhone 7 Plus", diagonalInches: 5.5, pixelsPerInch: 401, pixelWidth: 1080, pixelHeight: 1920),
        DeviceModelScreenSpec(identifier: "iPhone10,1", modelName: "iPhone 8", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone10,4", modelName: "iPhone 8", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone10,2", modelName: "iPhone 8 Plus", diagonalInches: 5.5, pixelsPerInch: 401, pixelWidth: 1080, pixelHeight: 1920),
        DeviceModelScreenSpec(identifier: "iPhone10,5", modelName: "iPhone 8 Plus", diagonalInches: 5.5, pixelsPerInch: 401, pixelWidth: 1080, pixelHeight: 1920),
        DeviceModelScreenSpec(identifier: "iPhone10,3", modelName: "iPhone X", diagonalInches: 5.8, pixelsPerInch: 458, pixelWidth: 1125, pixelHeight: 2436),
        DeviceModelScreenSpec(identifier: "iPhone10,6", modelName: "iPhone X", diagonalInches: 5.8, pixelsPerInch: 458, pixelWidth: 1125, pixelHeight: 2436),
        DeviceModelScreenSpec(identifier: "iPhone11,2", modelName: "iPhone XS", diagonalInches: 5.8, pixelsPerInch: 458, pixelWidth: 1125, pixelHeight: 2436),
        DeviceModelScreenSpec(identifier: "iPhone11,4", modelName: "iPhone XS Max", diagonalInches: 6.5, pixelsPerInch: 458, pixelWidth: 1242, pixelHeight: 2688),
        DeviceModelScreenSpec(identifier: "iPhone11,6", modelName: "iPhone XS Max", diagonalInches: 6.5, pixelsPerInch: 458, pixelWidth: 1242, pixelHeight: 2688),
        DeviceModelScreenSpec(identifier: "iPhone11,8", modelName: "iPhone XR", diagonalInches: 6.1, pixelsPerInch: 326, pixelWidth: 828, pixelHeight: 1792),
        DeviceModelScreenSpec(identifier: "iPhone12,1", modelName: "iPhone 11", diagonalInches: 6.1, pixelsPerInch: 326, pixelWidth: 828, pixelHeight: 1792),
        DeviceModelScreenSpec(identifier: "iPhone12,3", modelName: "iPhone 11 Pro", diagonalInches: 5.8, pixelsPerInch: 458, pixelWidth: 1125, pixelHeight: 2436),
        DeviceModelScreenSpec(identifier: "iPhone12,5", modelName: "iPhone 11 Pro Max", diagonalInches: 6.5, pixelsPerInch: 458, pixelWidth: 1242, pixelHeight: 2688),
        DeviceModelScreenSpec(identifier: "iPhone12,8", modelName: "iPhone SE (2nd generation)", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone13,1", modelName: "iPhone 12 mini", diagonalInches: 5.4, pixelsPerInch: 476, pixelWidth: 1080, pixelHeight: 2340),
        DeviceModelScreenSpec(identifier: "iPhone13,2", modelName: "iPhone 12", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1170, pixelHeight: 2532),
        DeviceModelScreenSpec(identifier: "iPhone13,3", modelName: "iPhone 12 Pro", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1170, pixelHeight: 2532),
        DeviceModelScreenSpec(identifier: "iPhone13,4", modelName: "iPhone 12 Pro Max", diagonalInches: 6.7, pixelsPerInch: 458, pixelWidth: 1284, pixelHeight: 2778),
        DeviceModelScreenSpec(identifier: "iPhone14,4", modelName: "iPhone 13 mini", diagonalInches: 5.4, pixelsPerInch: 476, pixelWidth: 1080, pixelHeight: 2340),
        DeviceModelScreenSpec(identifier: "iPhone14,5", modelName: "iPhone 13", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1170, pixelHeight: 2532),
        DeviceModelScreenSpec(identifier: "iPhone14,2", modelName: "iPhone 13 Pro", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1179, pixelHeight: 2556),
        DeviceModelScreenSpec(identifier: "iPhone14,3", modelName: "iPhone 13 Pro Max", diagonalInches: 6.7, pixelsPerInch: 460, pixelWidth: 1284, pixelHeight: 2778),
        DeviceModelScreenSpec(identifier: "iPhone14,6", modelName: "iPhone SE (3rd generation)", diagonalInches: 4.7, pixelsPerInch: 326, pixelWidth: 750, pixelHeight: 1334),
        DeviceModelScreenSpec(identifier: "iPhone14,7", modelName: "iPhone 14", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1170, pixelHeight: 2532),
        DeviceModelScreenSpec(identifier: "iPhone14,8", modelName: "iPhone 14 Plus", diagonalInches: 6.7, pixelsPerInch: 458, pixelWidth: 1284, pixelHeight: 2778),
        DeviceModelScreenSpec(identifier: "iPhone15,2", modelName: "iPhone 14 Pro", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1179, pixelHeight: 2556),
        DeviceModelScreenSpec(identifier: "iPhone15,3", modelName: "iPhone 14 Pro Max", diagonalInches: 6.7, pixelsPerInch: 460, pixelWidth: 1290, pixelHeight: 2796),
        DeviceModelScreenSpec(identifier: "iPhone15,4", modelName: "iPhone 15", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1179, pixelHeight: 2556),
        DeviceModelScreenSpec(identifier: "iPhone15,5", modelName: "iPhone 15 Plus", diagonalInches: 6.7, pixelsPerInch: 460, pixelWidth: 1290, pixelHeight: 2796),
        DeviceModelScreenSpec(identifier: "iPhone16,1", modelName: "iPhone 15 Pro", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1179, pixelHeight: 2556),
        DeviceModelScreenSpec(identifier: "iPhone16,2", modelName: "iPhone 15 Pro Max", diagonalInches: 6.7, pixelsPerInch: 460, pixelWidth: 1290, pixelHeight: 2796),
        DeviceModelScreenSpec(identifier: "iPhone17,3", modelName: "iPhone 16", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1179, pixelHeight: 2556),
        DeviceModelScreenSpec(identifier: "iPhone17,4", modelName: "iPhone 16 Plus", diagonalInches: 6.7, pixelsPerInch: 460, pixelWidth: 1290, pixelHeight: 2796),
        DeviceModelScreenSpec(identifier: "iPhone17,1", modelName: "iPhone 16 Pro", diagonalInches: 6.3, pixelsPerInch: 460, pixelWidth: 1206, pixelHeight: 2622),
        DeviceModelScreenSpec(identifier: "iPhone17,2", modelName: "iPhone 16 Pro Max", diagonalInches: 6.9, pixelsPerInch: 460, pixelWidth: 1320, pixelHeight: 2868),
        DeviceModelScreenSpec(identifier: "iPhone17,5", modelName: "iPhone 16e", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1170, pixelHeight: 2532),
        DeviceModelScreenSpec(identifier: "iPhone18,3", modelName: "iPhone 17", diagonalInches: 6.3, pixelsPerInch: 460, pixelWidth: 1206, pixelHeight: 2622),
        DeviceModelScreenSpec(identifier: "iPhone18,1", modelName: "iPhone 17 Pro", diagonalInches: 6.3, pixelsPerInch: 460, pixelWidth: 1206, pixelHeight: 2622),
        DeviceModelScreenSpec(identifier: "iPhone18,2", modelName: "iPhone 17 Pro Max", diagonalInches: 6.9, pixelsPerInch: 460, pixelWidth: 1320, pixelHeight: 2868),
        DeviceModelScreenSpec(identifier: "iPhone18,4", modelName: "iPhone Air", diagonalInches: 6.5, pixelsPerInch: 460, pixelWidth: 1260, pixelHeight: 2736),
        DeviceModelScreenSpec(identifier: "iPhone18,5", modelName: "iPhone 17e", diagonalInches: 6.1, pixelsPerInch: 460, pixelWidth: 1170, pixelHeight: 2532),
        DeviceModelScreenSpec(identifier: "iPhone19,7", modelName: "iPhone 18 Pro Max", diagonalInches: 6.9, pixelsPerInch: 460, pixelWidth: 1320, pixelHeight: 2868),
    ]

    /// The spec for one `hw.machine` identifier, or `nil` when the
    /// model is not in the table. `nil` is a real answer (unknown),
    /// never a guessed model.
    static func spec(forIdentifier identifier: String) -> DeviceModelScreenSpec? {
        allSpecs.first { $0.identifier == identifier }
    }

    /// The model name for one identifier, or `nil` when unknown.
    static func modelName(forIdentifier identifier: String) -> String? {
        spec(forIdentifier: identifier)?.modelName
    }
}

// MARK: - Shared device identity

/// The home page only needs stable identity fields. Do not read the volume,
/// screen, preferences or biometric state while constructing this value.
struct LilaDeviceIdentity: Equatable, Sendable {
    let isSimulator: Bool
    let modelIdentifier: String?
    let systemVersion: String
    let systemBuild: String

    var hardwareIdentifier: String { modelIdentifier ?? AL("Unavailable") }

    var marketingName: String {
        modelIdentifier.flatMap { Self.marketingName(for: $0) } ?? AL("Unavailable")
    }

    /// The running binary's architecture. A simulator's virtual device
    /// identifier tells us nothing about the CPU running that binary.
    var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #elseif arch(arm)
        return "arm"
        #elseif arch(i386)
        return "i386"
        #else
        return AL("Unavailable")
        #endif
    }

    @MainActor static let current: LilaDeviceIdentity = {
        let device = UIDevice.current
        let process = ProcessInfo.processInfo
        #if targetEnvironment(simulator)
        let simulator = true
        let simulatorModel = process.environment["SIMULATOR_MODEL_IDENTIFIER"]
        #else
        let simulator = false
        let simulatorModel: String? = nil
        #endif
        return LilaDeviceIdentity(
            machine: SystemDeviceIdentitySource().productType,
            isSimulator: simulator,
            simulatorModel: simulatorModel,
            systemName: device.systemName,
            version: device.systemVersion,
            versionDescription: process.operatingSystemVersionString)
    }()

    init(machine: String?, isSimulator: Bool, simulatorModel: String?,
         systemName: String, version: String, versionDescription: String) {
        self.isSimulator = isSimulator
        let candidate = isSimulator ? simulatorModel : machine
        if let candidate,
           candidate.range(of: #"\A(?:iPhone|iPad)[0-9]+,[0-9]+\z"#, options: .regularExpression) != nil {
            modelIdentifier = candidate
        } else {
            modelIdentifier = nil
        }
        systemVersion = version.isEmpty ? AL("Unavailable")
            : [systemName, version].filter { !$0.isEmpty }.joined(separator: " ")
        systemBuild = Self.buildNumber(in: versionDescription) ?? AL("Unavailable")
    }

    /// ProcessInfo localizes the text surrounding the build. Accept a
    /// single Apple build token in parentheses, including beta suffixes.
    static func buildNumber(in description: String) -> String? {
        guard let start = description.lastIndex(where: { $0 == "(" || $0 == "（" }),
              let end = description.lastIndex(where: { $0 == ")" || $0 == "）" }),
              start < end else { return nil }
        let content = String(description[description.index(after: start)..<end])
        let pattern = #"(?<![A-Za-z0-9])[0-9]{1,3}[A-Z][0-9]{1,8}[a-z]?(?![A-Za-z0-9])"#
        guard let match = content.range(of: pattern, options: .regularExpression),
              content.range(of: pattern, options: .regularExpression,
                            range: match.upperBound..<content.endIndex) == nil else { return nil }
        return String(content[match])
    }

    /// Additional product names from DeviceKit 5.10.0, blob
    /// b10138c73600522fd45bc2193138f1c035c60a94. A name alone does
    /// not establish a diagonal, PPI, or the attached screen's resolution.
    static func marketingName(for identifier: String) -> String? {
        if let name = DeviceKitModelTable.modelName(forIdentifier: identifier) { return name }
        switch identifier {
        case "iPhone19,2": return "iPhone 18 Pro"
        case "iPhone19,3": return "iPhone 18 Pro Max"
        case "iPhone19,4": return "iPhone Duo"
        case "iPad11,6", "iPad11,7": return "iPad (8th generation)"
        case "iPad12,1", "iPad12,2": return "iPad (9th generation)"
        case "iPad13,18", "iPad13,19": return "iPad (10th generation)"
        case "iPad15,7", "iPad15,8": return "iPad (A16)"
        case "iPad11,1", "iPad11,2": return "iPad mini (5th generation)"
        case "iPad14,1", "iPad14,2": return "iPad mini (6th generation)"
        case "iPad16,1", "iPad16,2": return "iPad mini (A17 Pro)"
        case "iPad11,3", "iPad11,4": return "iPad Air (3rd generation)"
        case "iPad13,1", "iPad13,2": return "iPad Air (4th generation)"
        case "iPad13,16", "iPad13,17": return "iPad Air (5th generation)"
        case "iPad14,8", "iPad14,9": return "iPad Air (11-inch) (M2)"
        case "iPad14,10", "iPad14,11": return "iPad Air (13-inch) (M2)"
        case "iPad15,3", "iPad15,4": return "iPad Air (11-inch) (M3)"
        case "iPad15,5", "iPad15,6": return "iPad Air (13-inch) (M3)"
        case "iPad16,8", "iPad16,9": return "iPad Air (11-inch) (M4)"
        case "iPad16,10", "iPad16,11": return "iPad Air (13-inch) (M4)"
        case "iPad8,1", "iPad8,2", "iPad8,3", "iPad8,4": return "iPad Pro (11-inch)"
        case "iPad8,5", "iPad8,6", "iPad8,7", "iPad8,8": return "iPad Pro (12.9-inch) (3rd generation)"
        case "iPad8,9", "iPad8,10": return "iPad Pro (11-inch) (2nd generation)"
        case "iPad8,11", "iPad8,12": return "iPad Pro (12.9-inch) (4th generation)"
        case "iPad13,4", "iPad13,5", "iPad13,6", "iPad13,7": return "iPad Pro (11-inch) (3rd generation)"
        case "iPad13,8", "iPad13,9", "iPad13,10", "iPad13,11": return "iPad Pro (12.9-inch) (5th generation)"
        case "iPad14,3", "iPad14,4": return "iPad Pro (11-inch) (4th generation)"
        case "iPad14,5", "iPad14,6": return "iPad Pro (12.9-inch) (6th generation)"
        case "iPad16,3", "iPad16,4": return "iPad Pro (11-inch) (M4)"
        case "iPad16,5", "iPad16,6": return "iPad Pro (13-inch) (M4)"
        case "iPad17,1", "iPad17,2": return "iPad Pro (11-inch) (M5)"
        case "iPad17,3", "iPad17,4": return "iPad Pro (13-inch) (M5)"
        default: return nil
        }
    }
}

// MARK: - Screen metrics

/// The live screen readings plus the static per-model facts.
/// Pixel / point sizes, scale and nativeScale always come from
/// `UIScreen`; PPI, diagonal and aspect ratio come from the model
/// table and are `nil` for an unmapped model.
struct DeviceScreenMetrics: Equatable, Sendable {
    let identifier: String?
    let spec: DeviceModelScreenSpec?
    let pointsWidth: Double
    let pointsHeight: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: Double
    let nativeScale: Double

    var modelName: String? { spec?.modelName }
    var diagonalInches: Double? { spec?.diagonalInches }
    var pixelsPerInch: Int? { spec?.pixelsPerInch }
    var aspectRatioText: String? { spec?.aspectRatioText }

    /// Display Zoom is on when the screen renders fewer points
    /// than the physical panel holds, which shows up as the native
    /// scale exceeding the current scale. The comparison is `>`,
    /// not `!=`: on downsampled Plus models the native scale is
    /// SMALLER than the scale (2.608 vs 3.0) in standard mode, so
    /// `!=` would falsely report zoom there. This derivation must
    /// be verified on a real device with Display Zoom toggled.
    var isZoomed: Bool { nativeScale > scale }

    var zoomEstimate: Bool? {
        guard scale.isFinite, scale > 0, nativeScale.isFinite, nativeScale > 0 else { return nil }
        return isZoomed
    }

    var nativeResolution: String? {
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        return "\(pixelWidth) × \(pixelHeight) px"
    }

    var pointSize: String? {
        guard pointsWidth.isFinite, pointsHeight.isFinite,
              pointsWidth > 0, pointsHeight > 0 else { return nil }
        let style = FloatingPointFormatStyle<Double>().precision(.fractionLength(0...2))
        return "\(pointsWidth.formatted(style)) × \(pointsHeight.formatted(style)) pt"
    }

    /// Why the model facts are missing, or `nil` when the model is
    /// mapped. The live pixel / point readings are unaffected.
    var unmappedIdentifierReason: String? {
        guard spec == nil else { return nil }
        if let identifier {
            return L("Model not in the screen table") + ": " + identifier
        }
        return L("The device model could not be identified.")
    }

    /// Pure mapping from injected readings, so tests can cover the
    /// table lookup and the zoom derivation without a screen.
    static func from(
        identifier: String?, points: CGSize, pixels: CGSize,
        scale: Double, nativeScale: Double
    ) -> DeviceScreenMetrics {
        DeviceScreenMetrics(
            identifier: identifier,
            spec: identifier.flatMap { DeviceKitModelTable.spec(forIdentifier: $0) },
            pointsWidth: Double(points.width),
            pointsHeight: Double(points.height),
            pixelWidth: Int(exactly: pixels.width.rounded()) ?? 0,
            pixelHeight: Int(exactly: pixels.height.rounded()) ?? 0,
            scale: scale,
            nativeScale: nativeScale)
    }
}

// MARK: - Biometric hardware

/// Which biometric sensor the hardware has, from
/// `LAContext.biometryType`. `.none` means the device reports no
/// Face ID or Touch ID sensor (including the simulator).
enum BiometricKind: String, Equatable, Codable, Sendable {
    case faceID
    case touchID
    /// visionOS Optic ID (iris authentication). LilaShift runs on
    /// iPhone, where this never occurs, but it is a real biometric
    /// sensor — it must not be reported as "no hardware" (`.none`).
    case opticID
    case unknown
    case none

    var title: String {
        switch self {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        case .unknown: return L("Unavailable")
        case .none: return L("None")
        }
    }
}

/// The biometric hardware state. `canEvaluate` is whether a
/// biometric check could run right now; `detail` explains why not
/// (not enrolled, locked out, no sensor) or is `nil` when the
/// sensor is present and usable. Checking never prompts the user.
struct BiometricStatus: Equatable, Sendable {
    let kind: BiometricKind
    let canEvaluate: Bool
    let detail: String?

    /// Pure mapping from injected `LAContext` readings, so tests
    /// can cover every branch without hardware.
    static func from(
        biometryType: LABiometryType, canEvaluate: Bool, error: NSError?
    ) -> BiometricStatus {
        let kind: BiometricKind
        switch biometryType {
        case .faceID: kind = .faceID
        case .touchID: kind = .touchID
        case .opticID: kind = .opticID
        case .none: kind = .none
        @unknown default: kind = .unknown
        }
        let detail: String?
        if canEvaluate {
            detail = nil
        } else if kind == .none {
            detail = L("No Face ID or Touch ID hardware was detected.")
        } else {
            detail = reason(for: error)
        }
        return BiometricStatus(kind: kind, canEvaluate: canEvaluate, detail: detail)
    }

    /// The human reason for a failed biometric check, from the
    /// `LAError` code. An error outside the LocalAuthentication
    /// domain falls back to its own description; `nil` stays `nil`.
    static func reason(for error: NSError?) -> String? {
        guard let error else { return nil }
        guard error.domain == LAError.errorDomain else {
            return error.localizedDescription
        }
        switch LAError.Code(rawValue: error.code) {
        case .biometryNotEnrolled:
            return L("No biometric is enrolled on this device.")
        case .biometryNotAvailable:
            return L("Biometric hardware is not available on this device.")
        case .biometryLockout:
            return L("Biometrics are locked out. Unlock with the device passcode first.")
        case .passcodeNotSet:
            return L("No device passcode is set.")
        default:
            return error.localizedDescription
        }
    }
}

// MARK: - Screen brightness

/// The screen brightness from `UIScreen.brightness`, clamped to
/// 0.0–1.0. This is the current brightness setting, not a sensor
/// reading of ambient light.
struct ScreenBrightness: Equatable, Sendable {
    let value: Double?

    var percent: Int? { value.map { Int(($0 * 100).rounded()) } }

    static func from(_ raw: Double) -> ScreenBrightness {
        ScreenBrightness(value: raw.isFinite ? min(max(raw, 0), 1) : nil)
    }
}

// MARK: - Disk capacity

/// Free space on the app volume and two *alternative* iOS estimates for
/// writes. Neither estimate measures RAM or can be added to free space.
struct DiskCapacity: Equatable, Sendable {
    let availableBytes: Int64?
    let opportunisticBytes: Int64?
    let importantBytes: Int64?
    let totalBytes: Int64?
    let unavailableReason: String?

    static func from(
        opportunistic: Int64?, important: Int64?, total: Int64?,
        available: Int64? = nil, unavailableReason: String? = nil
    ) -> DiskCapacity {
        // A completely full disk is a valid observation. Missing data
        // and negative sentinel values must remain unavailable.
        func valid(_ count: Int64?) -> Int64? {
            guard unavailableReason == nil, let count, count >= 0 else { return nil }
            return count
        }
        return DiskCapacity(
            availableBytes: valid(available),
            opportunisticBytes: valid(opportunistic),
            importantBytes: valid(important),
            totalBytes: valid(total).flatMap { $0 > 0 ? $0 : nil },
            unavailableReason: unavailableReason)
    }

    /// The sandbox's home directory exists even before a Documents
    /// folder is created. Never substitute an unrelated root volume.
    static func read(volumeURL: URL? = nil) -> DiskCapacity {
        let url = volumeURL ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        do {
            let values = try url.resourceValues(forKeys: [
                .volumeAvailableCapacityKey,
                .volumeAvailableCapacityForOpportunisticUsageKey,
                .volumeAvailableCapacityForImportantUsageKey,
                .volumeTotalCapacityKey,
            ])
            let available = values.volumeAvailableCapacity.map { Int64($0) }
            let total = values.volumeTotalCapacity.map { Int64($0) }
            return .from(
                opportunistic: values.volumeAvailableCapacityForOpportunisticUsage,
                important: values.volumeAvailableCapacityForImportantUsage,
                total: total, available: available)
        } catch {
            // A localized file-system error can disclose the sandbox path.
            return .from(opportunistic: nil, important: nil, total: nil,
                         unavailableReason: L("Unavailable"))
        }
    }
}

// MARK: - Report and live reader

struct DeviceDiagnosticsReport: Equatable, Sendable {
    let screenMetrics: DeviceScreenMetrics
    let biometrics: BiometricStatus
    let isLowPowerModeEnabled: Bool
    let brightness: ScreenBrightness
    let diskCapacity: DiskCapacity
    let measuredAt: Date
    var physicalMemoryBytes: UInt64?
    var maximumRefreshRate: Int?
    var systemUptime: TimeInterval?
}

/// Blocking system calls run independently. A late response cannot resume
/// a continuation twice, or discard the other half of a completed reading.
private final class DeviceReadingSlot<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?
    init(_ continuation: CheckedContinuation<Value?, Never>) { self.continuation = continuation }
    func finish(_ value: Value?) {
        let target = lock.withLock {
            let target = continuation
            continuation = nil
            return target
        }
        target?.resume(returning: value)
    }
}

enum DeviceDiagnosticsReader {
    static func measure<Value: Sendable>(
        within timeout: TimeInterval = 6, _ operation: @escaping @Sendable () -> Value
    ) async -> Value? {
        await withCheckedContinuation { continuation in
            let slot = DeviceReadingSlot(continuation)
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) {
                slot.finish(nil)
            }
            DispatchQueue.global(qos: .userInitiated).async { slot.finish(operation()) }
        }
    }

    // The device page and diagnostics sheet often mount together. Only
    // coalesce the slow device-wide calls, never per-window measurements.
    @MainActor private static var pending: Task<(DiskCapacity, BiometricStatus), Never>?
    @MainActor private static var recent: (screen: ObjectIdentifier?, bounds: CGRect?, report: DeviceDiagnosticsReport)?

    @MainActor static func recentReport(for screen: UIScreen?) -> DeviceDiagnosticsReport? {
        guard let recent, recent.screen == screen.map({ ObjectIdentifier($0) }),
              recent.bounds == screen?.bounds, (0..<15).contains(Date().timeIntervalSince(recent.report.measuredAt)) else { return nil }
        return recent.report
    }

    @MainActor private static func readings() async -> (DiskCapacity, BiometricStatus) {
        if let pending { return await pending.value }
        let job = Task { await collectReadings() }
        pending = job
        defer { pending = nil }
        return await job.value
    }

    /// Display-independent readings remain useful while a window attaches
    /// or if a host does not provide a screen. Missing readings stay unknown.
    private static func collectReadings() async -> (DiskCapacity, BiometricStatus) {
        async let disk = measure { DiskCapacity.read() }
        async let auth = measure {
            let context = LAContext()
            var authError: NSError?
            let canEvaluate = context.canEvaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics, error: &authError)
            let status = BiometricStatus.from(
                biometryType: context.biometryType,
                canEvaluate: canEvaluate, error: authError)
            return status
        }
        let timedOut = URLError(.timedOut).localizedDescription
        let capacity = await disk ?? DiskCapacity.from(opportunistic: nil, important: nil, total: nil,
                                                       unavailableReason: timedOut)
        let biometrics = await auth ?? BiometricStatus(kind: .unknown, canEvaluate: false, detail: timedOut)

        return (capacity, biometrics)
    }

    @MainActor static func read(screen: UIScreen?) async -> DeviceDiagnosticsReport {
        let (capacity, biometrics) = await readings()
        let process = ProcessInfo.processInfo
        let metrics = DeviceScreenMetrics.from(
            identifier: LilaDeviceIdentity.current.modelIdentifier,
            points: screen?.bounds.size ?? .zero,
            pixels: screen?.nativeBounds.size ?? .zero,
            scale: Double(screen?.scale ?? 0),
            nativeScale: Double(screen?.nativeScale ?? 0))
        let memory = process.physicalMemory
        let refreshRate = screen?.maximumFramesPerSecond ?? 0
        let uptime = process.systemUptime
        let report = DeviceDiagnosticsReport(
            screenMetrics: metrics,
            biometrics: biometrics,
            isLowPowerModeEnabled: process.isLowPowerModeEnabled,
            brightness: screen.map { ScreenBrightness.from(Double($0.brightness)) } ?? ScreenBrightness(value: nil),
            diskCapacity: capacity,
            measuredAt: Date(),
            physicalMemoryBytes: memory > 0 ? memory : nil,
            maximumRefreshRate: refreshRate > 0 ? refreshRate : nil,
            systemUptime: uptime.isFinite && uptime >= 0 ? uptime : nil)
        if !Task.isCancelled { recent = (screen.map { ObjectIdentifier($0) }, screen?.bounds, report) }
        return report
    }
}
