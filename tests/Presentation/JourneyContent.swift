// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// Test-only scene, backed by the same SwiftUI tabs as the product. The home
/// cards report simulated hardware and leave live-session checks unverified.
public struct JourneyContent: View {
    @State private var navigation = AuroraProductNavigation()
    @State private var inputs: AuroraHomeSnapshotInputs?

    public init() {}

    public var body: some View {
        Group {
            if let inputs {
                AuroraProductTabs(navigation: $navigation, homeInputs: inputs)
            } else {
                ProgressView()
            }
        }
        .task {
            guard inputs == nil else { return }
            LilaUsageStore.setFirstRunLayout(in: .standard)
            if ProcessInfo.processInfo.arguments.contains("-NetworkFirst") {
                // This test user's shortcut lasts only for this launch.
                UserDefaults.standard.register(defaults: [LilaUsageStore.shortcutsKey: ExternalNetworkRoute.featureID])
            }
            inputs = await Self.readings()
        }
    }

    @MainActor
    static func readings() async -> AuroraHomeSnapshotInputs {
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
}
