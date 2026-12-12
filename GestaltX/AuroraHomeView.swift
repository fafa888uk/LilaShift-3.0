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
@MainActor
final class AuroraNetworkProbe: ObservableObject {
    struct Snapshot: Equatable {
        let status: NWPath.Status
        let interfaceKind: String?
    }

    @Published private(set) var snapshot: Snapshot?
    var pathStatus: NWPath.Status? { snapshot?.status }
    var interfaceKind: String? { snapshot?.interfaceKind }

    private var monitor: NWPathMonitor?
    private var generation = UUID()
    private let queue = DispatchQueue(label: "com.huami.gestultx.aurora.network-probe")

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        let ticket = generation
        monitor.pathUpdateHandler = { [weak self] path in
            let kind: String?
            if path.usesInterfaceType(.wifi) { kind = AL("Wi-Fi") }
            else if path.usesInterfaceType(.cellular) { kind = AL("Cellular") }
            else if path.usesInterfaceType(.wiredEthernet) { kind = AL("Ethernet") }
            else { kind = nil }
            let next = Snapshot(status: path.status, interfaceKind: kind)
            DispatchQueue.main.async {
                guard let self, self.generation == ticket, self.snapshot != next else { return }
                self.snapshot = next
            }
        }
        monitor.start(queue: queue)
        self.monitor = monitor
    }

    func stop() {
        generation = UUID()
        monitor?.cancel()
        monitor = nil
    }

    var statusText: String {
        guard let pathStatus else { return AL("Not Checked") }
        return pathStatus == .satisfied ? AL("Available") : AL("Unavailable")
    }
}

/// Overrides presentation inputs for fixed visual snapshots. The live app
/// always uses the default initializer and retains its existing readings.
struct AuroraHomeSnapshotInputs {
    let versionLabel: String
    let model: String
    let system: String
    let architecture: String
    let hardwareID: String
    let battery: String
    let storage: String
    let network: String
    let networkStatus: LilaFeatureStatus
    let pairing: String
    let favoriteIDs: [String]
    let recentIDs: [String]
}

enum AuroraStatusRoute: String, CaseIterable {
    case network = "extra.networkHub"
    case updates = "extra.otaUpdateCenter"
    case backups = "page.backups"
    case pairing = "page.dvtLocation"
}

struct AuroraHomeView: View {
    private let snapshotInputs: AuroraHomeSnapshotInputs?

    private let selectCategory: ((LilaCategory) -> Void)?

    init(snapshotInputs: AuroraHomeSnapshotInputs? = nil, selectCategory: ((LilaCategory) -> Void)? = nil) {
        self.selectCategory = selectCategory
        self.snapshotInputs = snapshotInputs
    }

    @StateObject private var networkProbe = AuroraNetworkProbe()
    @EnvironmentObject private var model: GestaltManager
    @Environment(\.homeDiagnosticsCache) private var diagnostics: HomeDiagnosticsCache?
    @StateObject private var updateCenter = OTAUpdateCenter.shared
    @State private var pairingStatus: LilaFeatureStatus = .notChecked
    @StateObject private var homeBackground = HomeBackgroundModel()
    @State private var wallpaperRevision = 0
    @AppStorage(LilaUsageStore.gridKey) private var gridEnabled = false
    @AppStorage(LilaUsageStore.shortcutsKey) private var shortcutIDs = LilaUsageStore.recommended
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage(LilaUsageStore.recentKey) private var recentRaw = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var searchText = ""
    @StateObject private var searchDebouncer = SearchDebouncer()
    @State private var appliedSearch = ""
    @State private var searchMatches: [LilaFeature] = []
    @State private var storageValue: String?
    @State private var storageReadAt: ContinuousClock.Instant?
    @State private var batteryPercent: Int?
    @State private var ownsBatteryMonitoring = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: LilaSpacing.xLarge) {
                brandHeader
                if LilaFeatureRegistry.searchKey(searchText).isEmpty {
                    // The compact layout keeps connection and pairing readings in the status card.
                    // Four-section home (design plan 3.2): device
                    // status overview → featured features →
                    // recent modifications → all categories.
                    NavigationLink(value: AuroraCatalogRoute(featureID: "page.deviceDiagnostics")) {
                        deviceOverviewCard
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aurora-device-overview")
                    readRecovery
                    if gridEnabled {
                        if !quickActionFeatures.isEmpty { quickActionsSection }
                        smartStatusSection
                    } else {
                        smartStatusSection
                        featuredSection
                    }
                    recentModificationsSection
                    recentSection
                    allCategoriesSection
                } else {
                    searchResultsSection
                }
            }
            .padding(LilaSpacing.large)
        }
        .background {
            if homeBackground.image != nil {
                HomeBackgroundView(image: homeBackground.image)
            } else {
                LilaAuroraBackground()
            }
        }
        .task(id: wallpaperRevision) {
            guard snapshotInputs == nil else { return }
            await homeBackground.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .personalizationSettingsDidChange)) { _ in
            wallpaperRevision += 1
        }
        .navigationTitle(AL("Home"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: AuroraCatalogRoute(featureID: "page.appearance")) {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(AL("Settings"))
            }
        }
        .searchable(text: $searchText, prompt: AL("Search Features"))
        .onChange(of: searchText) { _, value in
            searchDebouncer.submit(LilaFeatureRegistry.searchKey(value))
        }
        .onReceive(searchDebouncer.$debounced) { query in
            searchMatches = query.isEmpty ? [] : LilaFeatureRegistry.search(query)
            appliedSearch = query
        }
        .task(id: scenePhase) {
            guard snapshotInputs == nil, scenePhase == .active else { return }
            await refreshStorageIfNeeded()
            await probeSmartStatus()
        }
        .onAppear {
            guard snapshotInputs == nil else { return }
            networkProbe.start()
            if !UIDevice.current.isBatteryMonitoringEnabled {
                UIDevice.current.isBatteryMonitoringEnabled = true
                ownsBatteryMonitoring = true
            }
            refreshBattery()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in
            guard snapshotInputs == nil else { return }
            refreshBattery()
        }
        .onDisappear {
            networkProbe.stop()
            if ownsBatteryMonitoring {
                UIDevice.current.isBatteryMonitoringEnabled = false
                ownsBatteryMonitoring = false
            }
        }
    }

    // MARK: Brand header

    private var brandHeader: some View {
        HStack(spacing: LilaSpacing.medium) {
            BrandMark(size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: GestaltBrand.displayName)
                    .font(LilaTypography.brandTitle)
                Text(AL("Version") + " " + (snapshotInputs?.versionLabel ?? GestaltBrand.versionLabel))
                    .font(LilaTypography.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var readRecovery: some View {
        if snapshotInputs == nil, !model.hasDocument, let error = model.lastLiveReadError {
            VStack(alignment: .leading, spacing: 8) {
                Text(error).font(.subheadline).foregroundStyle(.secondary)
                Button(AL("Read Again"), systemImage: "arrow.clockwise") {
                    Task { await model.connectForAuroraIfNeeded(showErrorAlert: true) }
                }
                .disabled(model.isBusy || model.changeCount != 0)
                .frame(minHeight: 44)
            }
        }
    }

    // MARK: Device overview

    private var deviceOverviewCard: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Device Overview"))
                overviewRow(label: AL("Device Model"), value: snapshotInputs?.model ?? Self.marketingModelName)
                overviewRow(label: AL("System Version"),
                            value: snapshotInputs?.system ?? "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
                if !gridEnabled {
                    overviewRow(label: AL("Architecture"), value: snapshotInputs?.architecture ?? Self.cpuArchitecture)
                    overviewRow(label: AL("Hardware ID"), value: snapshotInputs?.hardwareID ?? Self.machineIdentifier)
                }
                overviewRow(label: AL("Battery"), value: snapshotInputs?.battery ?? batteryText)
                overviewRow(label: AL("Storage"), value: snapshotInputs?.storage ?? storageText)
                if gridEnabled {
                    overviewRow(label: AL("Device Read")) { deviceReadStatus }
                } else {
                    overviewRow(label: AL("Network"), value: snapshotInputs?.network ?? networkText)
                    overviewRow(label: AL("Pairing Status")) {
                        if let snapshotInputs { Text(snapshotInputs.pairing) }
                        else { AuroraPairingStatus() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var deviceReadStatus: some View {
        if snapshotInputs != nil { Text(AL("Not Checked")) }
        else if model.isReading { Text(AL("Cache Read In Progress")) }
        else if model.hasDocument && !model.sourceIsDevice { Text(AL("Local configuration copy")) }
        else if model.lastLiveReadError != nil { Text(AL("Read Failed")) }
        else if model.sourceIsDevice, let date = model.lastLiveReadAt {
            Text(date, format: .dateTime.month().day().hour().minute())
        } else { Text(AL("Not Checked")) }
    }

    private func overviewRow(label: String, value: String) -> some View {
        overviewRow(label: label) { Text(value) }
    }

    private func overviewRow<Value: View>(label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            Text(label)
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
            Spacer()
            value()
                .font(LilaTypography.body.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
    }

    private var batteryText: String {
        batteryPercent.map { "\($0)%" } ?? AL("Not Checked")
    }

    private func refreshBattery() {
        let level = UIDevice.current.batteryLevel
        let next = level >= 0 ? Int((level * 100).rounded()) : nil
        if batteryPercent != next { batteryPercent = next }
    }

    private var storageText: String {
        storageValue.map { AL("Free") + " " + $0 } ?? AL("Not Checked")
    }

    private func refreshStorageIfNeeded() async {
        if let last = storageReadAt, last.duration(to: .now) < .seconds(60) { return }
        let reading = Task.detached(priority: .utility) { Self.readStorageValue() }
        let value = await withTaskCancellationHandler(operation: {
            await reading.value
        }, onCancel: {
            reading.cancel()
        })
        guard !Task.isCancelled else { return }
        storageReadAt = .now
        if storageValue != value { storageValue = value }
    }

    private nonisolated static func readStorageValue() -> String? {
        guard !Task.isCancelled else { return nil }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return "\(formatter.string(fromByteCount: free)) / \(formatter.string(fromByteCount: Int64(total)))"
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
    /// The hardware identifier has its own row.
    static var marketingModelName: String {
        marketingName(for: machineIdentifier) ?? AL("Unavailable")
    }

    static func marketingName(for identifier: String) -> String? {
        if identifier == "x86_64" || identifier == "i386" || identifier == "arm64" {
            return "Simulator"
        }
        return DeviceKitModelTable.modelName(forIdentifier: identifier) ?? marketingNames[identifier]
    }

    private static let marketingNames: [String: String] = [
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

    static let machineIdentifier: String = {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce(into: "") { result, element in
            if let value = element.value as? Int8, value != 0 {
                result.append(Character(UnicodeScalar(UInt8(bitPattern: value))))
            }
        }
    }()

    // MARK: Quick actions

    private var quickActionFeatures: [LilaFeature] {
        LilaUsageStore.shortcuts(shortcutIDs)
    }

    private var quickActionsSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: AL("Quick Actions"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: LilaSpacing.medium),
                                     count: textSize.isAccessibilitySize ? 1 : 2),
                      spacing: LilaSpacing.medium) {
                ForEach(quickActionFeatures) { feature in
                    AuroraFeatureLink(feature: feature) {
                        LilaFeatureCard(feature: feature, compact: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aurora-quick-action.\(feature.id)")
                }
            }
        }
    }

    // MARK: Featured features

    /// The four featured features (design plan 3.2): Smart Unlock,
    /// Apple Intelligence, Launch Images, Backup & Restore — the
    /// highest-frequency, most-tried-first surfaces, as large
    /// full-width cards directly under the status overview.
    private var featuredFeatures: [LilaFeature] {
        LilaFeatureRegistry.features(ids: ["dash.unlock", "dash.aiOnly",
                                           "page.launchArtwork", "dash.restore"])
    }

    private var featuredSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: AL("Featured"))
            ForEach(featuredFeatures) { feature in
                AuroraFeatureLink(feature: feature) {
                    LilaFeatureCard(feature: feature)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aurora-featured.\(feature.id)")
            }
        }
    }

    // MARK: Recent modifications

    @ViewBuilder
    private var recentModificationsSection: some View {
        if snapshotInputs == nil {
            let records = model.sourceIsDevice ? RestoreIntelligence.recentOperations(diagnostics?.records ?? []) : []
            let known = Set(records.map(\.key))
            let rows = model.modifiedValuesReport.rows.filter { !known.contains($0.key) }
            if !records.isEmpty {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    LilaSectionHeader(title: AL("Recent Modifications"))
                    ForEach(records.prefix(5), id: \.id) { entry in
                        NavigationLink(value: AuroraCatalogRoute(featureID: "page.restoreIntelligence")) {
                            LilaGlassCard {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(ModifiedValues.title(forKey: entry.key)).font(.headline)
                                    Text(entry.original.displayText + " → " + entry.new.displayText)
                                        .lineLimit(2).privacySensitive()
                                    Text(entry.date, format: .dateTime.month().day().hour().minute())
                                    Text(entry.verified ? AL("Verified Change") : AL("Pending Verification"))
                                }
                                .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                    LilaSectionHeader(title: AL("Current Changes"))
                    LilaGlassCard {
                        VStack(alignment: .leading, spacing: LilaSpacing.small) {
                            ForEach(rows.prefix(5), id: \.key) { row in
                                HStack {
                                    Text(row.title)
                                        .font(LilaTypography.body)
                                    Spacer()
                                    Text(row.currentText)
                                        .font(LilaTypography.body.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    if let feature = LilaFeatureRegistry.feature(id: "page.modifiedValues") {
                        AuroraFeatureLink(feature: feature) {
                            Label(AL("View All Modified Values"), systemImage: "list.bullet")
                                .font(LilaTypography.body)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: All categories

    /// Every top-level category stays one tap from home (design
    /// plan 3.2, section 4). Network is a separate protected root
    /// and is reached through its tab, so it is not pushed here.
    private var allCategoriesSection: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: L("All Categories"))
            ForEach([LilaCategory.tools, .studio, .profile], id: \.self) { category in
                Button {
                    selectCategory?(category)
                } label: {
                    LilaGlassCard(cornerRadius: LilaSpacing.tileRadius) {
                        HStack(spacing: LilaSpacing.medium) {
                            Image(systemName: category.systemImage)
                                .font(.title3)
                                .foregroundStyle(LilaColors.brand)
                                .accessibilityHidden(true)
                            Text(category.title)
                                .font(LilaTypography.cardTitle)
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Smart status

    private var smartStatusSection: some View {
        LilaGlassCard {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Smart Status"))
                statusRow(.network, label: AL("Network"), status: snapshotInputs?.networkStatus ?? networkStatus)
                statusRow(.updates, label: AL("Software Update"), status: softwareUpdateStatus)
                statusRow(.backups, label: AL("Backup Status"), status: backupStatus)
                statusRow(.pairing, label: AL("Pairing Status"), status: snapshotInputs != nil ? .notChecked : pairingStatus)
            }
        }
    }

    private var networkStatus: LilaFeatureStatus {
        guard let status = networkProbe.pathStatus else { return .notChecked }
        return status == .satisfied ? .available : .failed
    }

    /// Real derivations for the Smart Status card (5.5.0 acceptance:
    /// these rows were hardcoded `.notChecked` placeholders). The
    /// snapshot path keeps fixed readings via `snapshotInputs`, so
    /// the live sources below are only touched in production, where
    /// the root injects the manager.
    private var softwareUpdateStatus: LilaFeatureStatus {
        guard snapshotInputs == nil else { return .notChecked }
        switch updateCenter.updateStatus {
        case .upToDate: return .available
        case .updateAvailable: return .updateAvailable
        case .revokedWarning: return .failed
        case .incompatibleDevice: return .incompatible
        case .ignored, .rolloutExcluded: return .available
        case nil: return updateCenter.lastError == nil ? .notChecked : .failed
        }
    }

    private var backupStatus: LilaFeatureStatus {
        guard snapshotInputs == nil else { return .notChecked }
        guard !model.backups.isEmpty else { return .notEnabled }
        guard let diagnostics, !diagnostics.isComputing else { return .notChecked }
        let checks = diagnostics.backupVerifications
        guard checks.map(\.record) == model.backups else { return .notChecked }
        if checks.contains(where: { $0.status == .notFound || $0.layoutMatchesCurrent == false }) { return .failed }
        if checks.contains(where: { if case .failed = $0.status { return true }; return false }) { return .failed }
        return checks.allSatisfy { $0.status == .verified } ? .available : .notChecked
    }

    /// One lightweight pass per home appearance: DVT pairing is a
    /// Keychain lookup, and the OTA check is throttled internally.
    private func probeSmartStatus() async {
        guard snapshotInputs == nil else { return }
        pairingStatus = ((try? DVTPairingStore().hasPairingFile()) ?? false) ? .available : .needsPairing
        await updateCenter.checkForUpdates()
    }

    @ViewBuilder
    private func statusRow(_ route: AuroraStatusRoute, label: String, status: LilaFeatureStatus) -> some View {
        if let feature = LilaFeatureRegistry.feature(id: route.rawValue) {
            AuroraFeatureLink(feature: feature) {
                statusLabel(label, status: status)
                    .frame(minHeight: gridEnabled ? 44 : nil)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("aurora-check.\(route.rawValue)")
        } else {
            statusLabel(label, status: status)
        }
    }

    private func statusLabel(_ label: String, status: LilaFeatureStatus) -> some View {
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
        let pinned = Set((gridEnabled ? quickActionFeatures : featuredFeatures).map(\.id))
        return Array(LilaFeatureRegistry.features(ids: snapshotInputs?.recentIDs ?? LilaUsageStore.decode(recentRaw))
            .filter { !pinned.contains($0.id) }.prefix(LilaUsageStore.maxRecentCount))
    }

    @ViewBuilder
    private var recentSection: some View {
        if !recentFeatures.isEmpty {
            VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                LilaSectionHeader(title: AL("Recent"))
                    .contextMenu {
                        Button(AL("Clear Recent Items"), role: .destructive) { recentRaw = "" }
                    }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: LilaSpacing.medium) {
                        ForEach(recentFeatures) { feature in
                            AuroraFeatureLink(feature: feature) {
                                LilaFeatureCard(feature: feature, compact: true)
                                    .frame(width: textSize.isAccessibilitySize ? 264 : 174)
                            }
                            .buttonStyle(.plain)
                        }
                    }.scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
            }
        }
    }

    private var searchResultsSection: some View {
        LazyVStack(alignment: .leading, spacing: LilaSpacing.medium) {
            LilaSectionHeader(title: AL("Search Results"))
            if appliedSearch != LilaFeatureRegistry.searchKey(searchText) {
                ProgressView().accessibilityLabel(AL("Search Features"))
            } else if searchMatches.isEmpty {
                LilaEmptyState(title: AL("No Results"),
                               message: AL("No feature matches your search."),
                               systemImage: "magnifyingglass")
            } else {
                ForEach(searchMatches) { feature in
                    AuroraFeatureLink(feature: feature) {
                        LilaFeatureCard(feature: feature)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}



@MainActor
private struct AuroraPairingStatus: View {
    @ObservedObject private var location = DVTLocationViewModel.shared

    var body: some View {
        Group {
            switch location.pairingState {
            case .paired: Text(L("dvt.pairing.success"))
            case .none: Text(L("dvt.pairing.start_title"))
            case .unknown: Text(AL("Not Checked"))
            }
        }
        .font(LilaTypography.body.weight(.medium))
    }
}
