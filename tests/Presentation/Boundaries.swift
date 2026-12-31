// SPDX-License-Identifier: GPL-3.0-only
// XCTest-only dependencies. No provisioning profile, App Group, document or
// device session is provided to component tests. Cross-boundary calls fail.
import Foundation
import SwiftUI
import CryptoKit

enum InstalledAppGroups {
    enum Peer { case share }
    static var shareContainers: [URL] { [] }
    static func defaults(for peer: Peer) -> [UserDefaults] { [] }
}

enum SharedAppGroups {
    static let hostURLScheme = "lilashiftaurora"
    static var hostBundleIdentifier: String { "com.fafa.lilashift.aurora" }
}

enum SharedPlistInbox {
    static let maximumByteCount = 16 * 1024 * 1024
    static let maximumWallpaperByteCount = 256 * 1024 * 1024
}

extension SharedNetworkInbox {
    static func oldest() -> Entry? { nil }
    static func discardAll() { preconditionFailure("No shared inbox in a view test") }
    static func publish(_ publicKey: Curve25519.KeyAgreement.PublicKey) throws {
        throw CocoaError(.fileWriteNoPermission)
    }
    static func open(_ entry: Entry, with recipient: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        throw CocoaError(.fileReadNoPermission)
    }
}

enum PersonalizationCenter {
    static func wallpaperSettingsStore() -> PersonalizationSettingsStore? { nil }
    static func loadHomeWallpaperID() -> UUID? { nil }
    static func setHomeWallpaperID(_ id: UUID?) -> String? { preconditionFailure("No legacy preference store") }
}

/// Host the real settings form so preference restores can be observed across
/// process launches. No authenticated or live-service destination is entered.
struct AuroraFeatureRouteView: View {
    let feature: LilaFeature
    var body: some View {
        if feature.auroraDestination == .settings {
            AuroraSettingsView()
        } else if feature.auroraDestination == .document(.personalization) {
            AuroraToolsCustomization { Text("Preset Order & Cards").disabled(true) }
        } else {
            Text(feature.displayName).disabled(true)
        }
    }
}

// The real home view accepts AuroraHomeSnapshotInputs for the existing
// screenshot suite. Keep all unavailable live services out of that render.
struct FixtureChange: Identifiable {
    let id: UUID
    let key: String
    let date: Date
    let verified: Bool
    let title: String
    let currentText: String
    var original: Self { self }
    var new: Self { self }
    var displayText: String { currentText }
}
struct FixtureReport { let rows: [FixtureChange] }
struct FixtureVerification {
    enum Status { case notFound, failed, verified }
    let status: Status
    let record: UUID
    let layoutMatchesCurrent: Bool?
}
struct HomeDiagnosticsCache {
    let isComputing: Bool
    let records: [FixtureChange]
    let backupVerifications: [FixtureVerification]
}
extension EnvironmentValues {
    var homeDiagnosticsCache: HomeDiagnosticsCache? { nil }
}
final class GestaltManager: ObservableObject {
    var hasDocument: Bool { preconditionFailure("Select snapshot inputs") }
    var sourceIsDevice: Bool { preconditionFailure("Select snapshot inputs") }
    var isBusy: Bool { preconditionFailure("Select snapshot inputs") }
    var isReading: Bool { preconditionFailure("Select snapshot inputs") }
    var changeCount: Int { preconditionFailure("Select snapshot inputs") }
    var lastLiveReadError: String? { preconditionFailure("Select snapshot inputs") }
    var lastLiveReadAt: Date? { preconditionFailure("Select snapshot inputs") }
    var backups: [UUID] { preconditionFailure("Select snapshot inputs") }
    var modifiedValuesReport: FixtureReport { preconditionFailure("Select snapshot inputs") }
    func connectForAuroraIfNeeded(showErrorAlert: Bool) async { preconditionFailure("No live session") }
}
enum RestoreIntelligence {
    static func recentOperations(_ entries: [FixtureChange]) -> [FixtureChange] { preconditionFailure("No live session") }
}
enum ModifiedValues {
    static func title(forKey: String) -> String { preconditionFailure("No live session") }
}
struct DVTPairingStore {
    func hasPairingFile() throws -> Bool { throw CocoaError(.fileReadNoPermission) }
}
