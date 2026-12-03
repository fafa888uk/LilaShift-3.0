// SPDX-License-Identifier: GPL-3.0-only
// LilaShift Aurora: the home dashboard (task book §5).
//
// A control-center style dashboard, not a feature list: brand
// header, a device overview card, quick actions (favorites-aware,
// recent-aware), and a smart-status area. Every value shown is read
// from the device at runtime; anything that cannot be read shows
// "Not Checked" — never a fabricated healthy state. Resource data
// is this app's own where it exists; the overview below shows only
// device facts iOS exposes to any app.
import Combine
import Network
import SwiftUI
import UIKit

/// Live network reachability for the home status area. Starts as
/// "not checked" and only changes when NWPathMonitor actually
/// reports — the monitor is cancelled when the owner goes away.
final class AuroraNetworkProbe: ObservableObject {
    @Published private(set) var pathStatus: NWPath.Status?
    @Published private(set) var interfaceKind: String?

    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "com.huami.gestultx.aurora.network-probe")

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.pathStatus = path.status
                if path.usesInterfaceType(.wifi) {
                    self?.interfaceKind = AL("Wi-Fi")
                } else if path.usesInterfaceType(.cellular) {
                    self?.interfaceKind = AL("Cellular")
                } else if path.usesInterfaceType(.wiredEthernet) {
                    self?.interfaceKind = AL("Ethernet")
                } else {
                    self?.interfaceKind = nil
                }
            }
        }
        monitor.start(queue: queue)
        self.monitor = monitor
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }

    var statusText: String {
        guard let pathStatus else { return AL("Not Checked") }
        return pathStatus == .satisfied ? AL("Available") : AL("Unavailable")
    }
}

struct AuroraHomeView: View {
    @StateObject private var networkProbe = AuroraNetworkProbe()
    @AppStorage(LilaUsageStore.favoritesKey) private var favoritesRaw = ""
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @State private var searchText = ""

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.xLarge) {
                brandHeader
                if searchText.isEmpty {
                    deviceOverviewCard
                    quickActionsSection
                    smartStatusSection
                    recentSection
                } else {
                    searchResultsSection
                }
            }
            .padding(LilaSpacing.large)
        }
        .background(LilaAuroraBackground())
        .navigationTitle(AL("Home"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AuroraCategoryView(category: .profile)
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(AL("Settings"))
            }
        }
        .safeAreaInset(edge: .top) {
            LilaSearchBar(text: $searchText, prompt: AL("Search Features"))
                .padding(.horizontal, LilaSpacing.large)
                .padding(.vertical, LilaSpacing.small)
        }
        .onAppear {
            networkProbe.start()
            UIDevice.current.isBatteryMonitoringEnabled = true
        }
        .onDisappear { networkProbe.stop() }
    }

    // MARK: Brand header

    private var brandHeader: some View {
        HStack(spacing: LilaSpacing.medium) {
            Image(systemName: "sparkles")
                .font(.title)
                .foregroundStyle(LilaColors.auroraGradient)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "LilaShift")
                    .font(LilaTypography.brandTitle)
                Text(AL("Version") + " \(GestaltBrand.version) (\(GestaltBrand.build))")
                    .font(LilaTypography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    // MARK: Device overview

    private var deviceOverviewCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Device Overview"))
                overviewRow(label: AL("Device Model"), value: Self.marketingModelName)
                overviewRow(label: AL("System Version"),
                            value: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                overviewRow(label: AL("Architecture"), value: Self.cpuArchitecture)
                overviewRow(label: AL("Hardware ID"), value: Self.machineIdentifier)
                overviewRow(label: AL("Battery"), value: batteryText)
                overviewRow(label: AL("Storage"), value: storageText)
                overviewRow(label: AL("Network"), value: networkText)
                overviewRow(label: AL("Pairing Status"), value: AL("Not Checked"))
            }
        }
    }

    private func overviewRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(LilaTypography.body.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
    }

    private var batteryText: String {
        let level = UIDevice.current.batteryLevel
        guard level >= 0 else { return AL("Not Checked") }
        return "\(Int((level * 100).rounded()))%"
    }

    private var storageText: String {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else {
            return AL("Not Checked")
        }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return AL("Free") + " \(formatter.string(fromByteCount: free)) / \(formatter.string(fromByteCount: Int64(total)))"
    }

    private var networkText: String {
        guard networkProbe.pathStatus != nil else { return AL("Not Checked") }
        if let kind = networkProbe.interfaceKind { return kind }
        return networkProbe.statusText
    }

    /// CPU architecture of the running binary, resolved at compile
    /// time. The hardware identifier (e.g. iPhone18,4) is NOT an
    /// architecture and is shown separately as the hardware ID.
    static var cpuArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #elseif arch(arm)
        return "arm"
        #else
        return "Unknown"
        #endif
    }

    /// Marketing model name resolved from the hardware identifier.
    /// Unmapped identifiers are shown verbatim — never guessed.
    static var marketingModelName: String {
        marketingName(for: machineIdentifier) ?? machineIdentifier
    }

    static func marketingName(for identifier: String) -> String? {
        if identifier == "x86_64" || identifier == "i386" || identifier == "arm64" {
            return "Simulator"
        }
        return marketingNames[identifier]
    }

    private static let marketingNames: [String: String] = [
        "iPhone18,4": "iPhone Air",
        "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus",
        "iPhone17,5": "iPhone 16e",
        "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus",
        "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus",
        "iPhone14,2": "iPhone 13 Pro",
        "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,5": "iPhone 13",
        "iPhone14,4": "iPhone 13 mini",
        "iPhone14,6": "iPhone SE (3rd generation)",
        "iPhone13,3": "iPhone 12 Pro",
        "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone13,2": "iPhone 12",
        "iPhone13,1": "iPhone 12 mini",
        "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max",
        "iPhone12,1": "iPhone 11",
        "iPhone12,8": "iPhone SE (2nd generation)",
    ]

    static var machineIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce(into: "") { result, element in
            if let value = element.value as? Int8, value != 0 {
                result.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
            }
        }
    }

    // MARK: Quick actions

    private var quickActionFeatures: [LilaFeature] {
        let favoriteIDs = LilaUsageStore.decode(favoritesRaw)
        let orderedIDs = favoriteIDs + LilaFeatureRegistry.defaultQuickActionIDs.filter { !favoriteIDs.contains($0) }
        return orderedIDs.compactMap { LilaFeatureRegistry.feature(id: $0) }
    }

    private var quickActionsSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: AL("Quick Actions"))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: LilaSpacing.medium)],
                      spacing: LilaSpacing.medium) {
                ForEach(quickActionFeatures) { feature in
                    AuroraFeatureLink(feature: feature) {
                        LilaFeatureCard(feature: feature, compact: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Smart status

    private var smartStatusSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Smart Status"))
                statusRow(label: AL("Network"), status: networkStatus)
                statusRow(label: AL("Software Update"), status: .notChecked)
                statusRow(label: AL("Backup Status"), status: .notChecked)
                statusRow(label: AL("Pairing Status"), status: .notChecked)
            }
        }
    }

    private var networkStatus: LilaFeatureStatus {
        guard let status = networkProbe.pathStatus else { return .notChecked }
        return status == .satisfied ? .available : .failed
    }

    private func statusRow(label: String, status: LilaFeatureStatus) -> some View {
        HStack {
            Text(label)
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
            Spacer()
            LilaStatusBadge(status: status)
        }
    }

    // MARK: Recent & search

    private var recentFeatures: [LilaFeature] {
        LilaUsageStore.decode(recentRaw).compactMap { LilaFeatureRegistry.feature(id: $0) }
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recentFeatures.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Recent"))
                ForEach(recentFeatures) { feature in
                    AuroraFeatureLink(feature: feature) {
                        LilaFeatureCard(feature: feature)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var searchResultsSection: some View {
        let results = LilaFeatureRegistry.search(searchText)
        return VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: AL("Search Results"))
            if results.isEmpty {
                LilaEmptyState(title: AL("No Results"),
                               message: AL("No feature matches your search."),
                               systemImage: "magnifyingglass")
            } else {
                ForEach(results) { feature in
                    AuroraFeatureLink(feature: feature) {
                        LilaFeatureCard(feature: feature)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
