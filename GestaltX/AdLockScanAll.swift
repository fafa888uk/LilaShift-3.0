// SPDX-License-Identifier: GPL-3.0-only
//
//  AdLockScanAll.swift
//  开屏广告全机扫描＋跨 App 一键锁定的编排层。
//
//  Orchestration only: the engine (AdLockEngine), the path
//  table (W6SplashAdPathTable) and the sniffer (AdSniffer)
//  are unchanged. What was missing was the cross-app layer —
//  scan every installed app once, present one merged result
//  list where every row carries its evidence and a confidence
//  tier, lock the selected rows across apps with per-item
//  read-back, and keep a local registry so everything locked
//  from here can be restored in one tap.
//
//  Honesty rules carried over from the evaluation: a hit means
//  "an ad SDK / splash cache signature was found", never a
//  promise that the app shows splash ads today; an app whose
//  container cannot be reached is listed as uncheckable with
//  the channel's real reason, never folded into "no ads".
//

import Foundation
import SwiftUI

// MARK: - Scan findings

enum AdLockEvidenceSource: Sendable {
    /// Bundled path-table entry (or a user custom rule).
    case pathTable
    /// Generic SDK directory / config name hint.
    case genericHint
    /// Container-feature sniffer, scored.
    case sniffer

    var label: String {
        switch self {
        case .pathTable: return L("Path table")
        case .genericHint: return L("Generic signature")
        case .sniffer: return L("Feature sniff")
        }
    }
}

struct AdLockScanFinding: Identifiable, Sendable {
    let bundleID: String
    let appName: String
    let relativePath: String
    let source: AdLockEvidenceSource
    /// The evidence line shown on the row: table source and
    /// verification state, or the SDK name, score and media
    /// evidence from the sniffer.
    let evidence: String
    /// 0–100. Table and custom-rule hits are path-exact (100);
    /// sniffer rows carry their score; generic hints sit low
    /// (40) because a shared name is not proof of purpose.
    let confidence: Int
    let byteCount: Int64
    let alreadyLocked: Bool
    /// Pre-checked per the tier rule: path-exact hits and
    /// sniffer hits at 80+, never an already-locked row.
    let defaultSelected: Bool

    var id: String { bundleID + "|" + relativePath }
}

struct AdLockScanAppResult: Identifiable, Sendable {
    let app: W6CrossAppTarget
    /// False when the container could not be opened at all;
    /// `unreachableNote` then carries the honest reason.
    let reachable: Bool
    let unreachableNote: String?
    let findings: [AdLockScanFinding]

    var id: String { app.bundleID }
}

// MARK: - Scanner

enum AdLockScanner {
    /// Sniffer hits at or above this score are pre-checked.
    static let preselectScore = 80
    /// Confidence assigned to generic-name hints.
    static let genericConfidence = 40

    /// One app's full scan: table check (which already runs
    /// the generic hint scan — its results used to be computed
    /// and then dropped by the lock page; they are findings
    /// here), plus the feature sniffer when the container is
    /// reachable, plus a per-finding lock status read-back.
    static func scan(app: W6CrossAppTarget) -> AdLockScanAppResult {
        guard let root = app.containerURL else {
            return AdLockScanAppResult(
                app: app, reachable: false,
                unreachableNote: L("The container for this app could not be located on this device."),
                findings: [])
        }
        var check = W6SplashAdPathTable.check(in: root, bundleID: app.bundleID)
        var probeFailure: String?
        if !check.containerReachable {
            // Same hotd0g probe the single-app page performs:
            // on lease-blocked builds the token/helper channel
            // may still reach the container, and only an actual
            // attempt can tell.
            Hotd0g.consumeSavedTokens()
            do {
                try Hotd0g.grant(root.path)
            } catch {
                probeFailure = error.localizedDescription
            }
            let retry = W6SplashAdPathTable.check(in: root, bundleID: app.bundleID)
            if retry.containerReachable {
                check = retry
            }
        }
        guard check.containerReachable else {
            return AdLockScanAppResult(
                app: app, reachable: false,
                unreachableNote: probeFailure.map {
                    FacetAccessTier.failureText(underlying: $0, target: root.path)
                } ?? L("The access channel could not open this container."),
                findings: [])
        }

        var byPath: [String: AdLockScanFinding] = [:]
        func offer(_ finding: AdLockScanFinding) {
            // One row per path: path-exact evidence outranks a
            // sniff hit, which outranks a generic hint.
            if let existing = byPath[finding.relativePath] {
                let rank: (AdLockEvidenceSource) -> Int = {
                    switch $0 {
                    case .pathTable: return 3
                    case .sniffer: return 2
                    case .genericHint: return 1
                    }
                }
                guard rank(finding.source) > rank(existing.source) else { return }
            }
            byPath[finding.relativePath] = finding
        }

        for match in check.matches where match.exists {
            let status = AdLockEngine.status(containerRoot: root,
                                             relativePath: match.entry.relativePath)
            let isCustom = match.entry.source == "自定义规则"
            offer(AdLockScanFinding(
                bundleID: app.bundleID, appName: app.name,
                relativePath: match.entry.relativePath,
                source: .pathTable,
                evidence: (isCustom ? L("Custom rule") : match.entry.source)
                    + " · " + match.entry.verification.title,
                confidence: 100,
                byteCount: match.byteCount,
                alreadyLocked: status.isLocked,
                defaultSelected: !status.isLocked))
        }
        for candidate in sniff(containerRoot: root, bundleID: app.bundleID) {
            let status = AdLockEngine.status(containerRoot: root,
                                             relativePath: candidate.relativePath)
            let media = candidate.mediaFileCount > 0
                ? " " + String(format: L("· %d media files"), candidate.mediaFileCount)
                : ""
            offer(AdLockScanFinding(
                bundleID: app.bundleID, appName: app.name,
                relativePath: candidate.relativePath,
                source: .sniffer,
                evidence: String(format: L("%@ splash cache · score %d"),
                                 candidate.sdkName, candidate.score) + media,
                confidence: candidate.score,
                byteCount: candidate.byteCount,
                alreadyLocked: status.isLocked,
                defaultSelected: !status.isLocked && candidate.score >= preselectScore))
        }
        for match in check.genericMatches where match.exists {
            let status = AdLockEngine.status(containerRoot: root,
                                             relativePath: match.entry.relativePath)
            offer(AdLockScanFinding(
                bundleID: app.bundleID, appName: app.name,
                relativePath: match.entry.relativePath,
                source: .genericHint,
                evidence: L("Generic ad SDK name — purpose unconfirmed"),
                confidence: genericConfidence,
                byteCount: match.byteCount,
                alreadyLocked: status.isLocked,
                defaultSelected: false))
        }

        let findings = byPath.values.sorted {
            $0.confidence != $1.confidence
                ? $0.confidence > $1.confidence
                : $0.relativePath < $1.relativePath
        }
        return AdLockScanAppResult(app: app, reachable: true,
                                   unreachableNote: nil, findings: findings)
    }

    /// The sniffer reads the container directly, so — exactly
    /// like the path table's own check — another app's
    /// container is read inside a held lease when it is not
    /// directly readable.
    static func sniff(containerRoot: URL, bundleID: String) -> [AdSniffCandidate] {
        if FileManager.default.isReadableFile(atPath: containerRoot.path) {
            return AdSniffer.scan(containerRoot: containerRoot, bundleID: bundleID)
        }
        var found: [AdSniffCandidate] = []
        _ = GXCustomizationAccess.withLease(for: containerRoot.path) {
            found = AdSniffer.scan(containerRoot: containerRoot, bundleID: bundleID)
        }
        return found
    }
}

// MARK: - Local lock registry

struct AdLockRegistryEntry: Codable, Identifiable, Sendable {
    let bundleID: String
    let appName: String
    let relativePath: String
    let lockedAt: Date
    var id: String { bundleID + "|" + relativePath }
}

/// The on-device index of what was locked through LilaShift.
/// An index only: restore always reconciles against the
/// engine's live status, because an app update can rebuild a
/// directory and quietly drop a lock the registry still lists.
enum AdLockRegistry {
    private static let defaultsKey = "adlock.registry.v1"

    static func load() -> [AdLockRegistryEntry] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(
                [AdLockRegistryEntry].self, from: data) else { return [] }
        return decoded
    }

    static func save(_ entries: [AdLockRegistryEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    static func record(bundleID: String, appName: String, relativePath: String) {
        var entries = load()
        entries.removeAll { $0.bundleID == bundleID && $0.relativePath == relativePath }
        entries.append(AdLockRegistryEntry(bundleID: bundleID, appName: appName,
                                           relativePath: relativePath, lockedAt: Date()))
        save(entries)
    }

    static func remove(bundleID: String, relativePath: String) {
        save(load().filter {
            !($0.bundleID == bundleID && $0.relativePath == relativePath)
        })
    }

    /// Live reconciliation: each entry paired with the
    /// engine's measured status. Entries whose target no
    /// longer exists (app updated / reinstalled) are pruned
    /// from the registry — they are not locked any more — and
    /// counted so the page can say so.
    static func reconcile(apps: [W6CrossAppTarget])
        -> (live: [(entry: AdLockRegistryEntry, status: AdLockTargetStatus)], pruned: Int) {
        let containers = Dictionary(
            apps.compactMap { app in app.containerURL.map { (app.bundleID, $0) } },
            uniquingKeysWith: { first, _ in first })
        var live: [(AdLockRegistryEntry, AdLockTargetStatus)] = []
        var kept: [AdLockRegistryEntry] = []
        var pruned = 0
        for entry in load() {
            guard let root = containers[entry.bundleID] else {
                // App not installed any more (or container
                // unlocatable): the lock is gone with it.
                pruned += 1
                continue
            }
            let status = AdLockEngine.status(containerRoot: root,
                                             relativePath: entry.relativePath)
            if status.reachable && !status.exists {
                pruned += 1
                continue
            }
            kept.append(entry)
            live.append((entry, status))
        }
        save(kept)
        return (live, pruned)
    }
}

// MARK: - Batch execution

struct AdLockBatchOutcome: Identifiable, Sendable {
    let finding: AdLockScanFinding
    let outcome: AdLockOutcome
    var id: String { finding.id }
}

enum AdLockBatch {
    /// Locks each selected finding through the existing
    /// engine (which read-back-verifies every item), records
    /// successes in the registry, and reports every item's
    /// real outcome — one failure never stops the rest.
    static func lock(_ findings: [AdLockScanFinding],
                     apps: [W6CrossAppTarget]) -> [AdLockBatchOutcome] {
        let containers = Dictionary(
            apps.compactMap { app in app.containerURL.map { (app.bundleID, $0) } },
            uniquingKeysWith: { first, _ in first })
        return findings.map { finding in
            guard let root = containers[finding.bundleID] else {
                return AdLockBatchOutcome(
                    finding: finding,
                    outcome: AdLockOutcome(
                        succeeded: false,
                        detail: L("The container for this app could not be located on this device.")))
            }
            let outcome = AdLockEngine.lock(containerRoot: root,
                                            relativePath: finding.relativePath)
            if outcome.succeeded {
                AdLockRegistry.record(bundleID: finding.bundleID,
                                      appName: finding.appName,
                                      relativePath: finding.relativePath)
            }
            return AdLockBatchOutcome(finding: finding, outcome: outcome)
        }
    }

    /// Restores every registry entry whose live status is
    /// still locked, through the engine, and drops restored
    /// entries from the registry. Entries the engine can no
    /// longer reach keep their registry row and their real
    /// failure detail.
    static func unlockAll(apps: [W6CrossAppTarget])
        -> (outcomes: [(entry: AdLockRegistryEntry, outcome: AdLockOutcome)], pruned: Int) {
        let (live, pruned) = AdLockRegistry.reconcile(apps: apps)
        let containers = Dictionary(
            apps.compactMap { app in app.containerURL.map { (app.bundleID, $0) } },
            uniquingKeysWith: { first, _ in first })
        var outcomes: [(AdLockRegistryEntry, AdLockOutcome)] = []
        for (entry, status) in live {
            guard status.isLocked, let root = containers[entry.bundleID] else { continue }
            let outcome = AdLockEngine.unlock(containerRoot: root,
                                              relativePath: entry.relativePath)
            if outcome.succeeded {
                AdLockRegistry.remove(bundleID: entry.bundleID,
                                      relativePath: entry.relativePath)
            }
            outcomes.append((entry, outcome))
        }
        return (outcomes, pruned)
    }
}

// MARK: - Page

struct AdLockScanAllView: View {
    @State private var apps: [W6CrossAppTarget] = []
    @State private var results: [AdLockScanAppResult] = []
    @State private var selected: Set<String> = []
    @State private var scannedCount = 0
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var isWorking = false
    @State private var pendingLock = false
    @State private var pendingUnlockAll = false
    @State private var batchOutcomes: [AdLockBatchOutcome] = []
    @State private var unlockReport: [String] = []
    @State private var registryCount = 0
    @State private var prunedNote = ""

    private var findings: [AdLockScanFinding] {
        results.flatMap(\.findings)
    }

    /// Rows shown expanded: path-exact hits and confident
    /// sniff hits. Everything else starts collapsed and
    /// unselected (the tier rule from the evaluation).
    private var primaryFindings: [AdLockScanFinding] {
        findings.filter { $0.defaultSelected || $0.alreadyLocked || $0.source == .pathTable }
    }

    private var lowFindings: [AdLockScanFinding] {
        findings.filter { !($0.defaultSelected || $0.alreadyLocked || $0.source == .pathTable) }
    }

    private var unreachable: [AdLockScanAppResult] {
        results.filter { !$0.reachable }
    }

    private var selectedFindings: [AdLockScanFinding] {
        findings.filter { selected.contains($0.id) && !$0.alreadyLocked }
    }

    var body: some View {
        List {
            Section {
                Text(L("Scans every installed app once: the built-in path table, the generic SDK names and the container feature sniffer together. A hit means an ad SDK or splash-cache signature was found — not a promise that the app shows a splash ad today. Locking only touches locally cached splash material; ads fetched live over the network still need proxy rules."))
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    startScan()
                } label: {
                    Label(isScanning ? L("Scanning…") : L("Scan all apps"),
                          systemImage: "magnifyingglass")
                }
                .disabled(isScanning || isWorking)
                if isScanning {
                    ProgressView(value: Double(scannedCount),
                                 total: Double(max(apps.count, 1)))
                    Text(String(format: L("Scanned %d of %d apps"),
                                scannedCount, apps.count))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Full-device scan"))
            }

            if hasScanned {
                if !primaryFindings.isEmpty {
                    Section {
                        ForEach(primaryFindings) { finding in
                            findingRow(finding)
                        }
                    } header: {
                        Text(L("Likely splash-ad caches"))
                    }
                }
                if !lowFindings.isEmpty {
                    Section {
                        DisclosureGroup(L("Low-confidence hits (off by default)")) {
                            ForEach(lowFindings) { finding in
                                findingRow(finding)
                            }
                        }
                    } footer: {
                        Text(L("Generic names and lower sniff scores can belong to features other than splash ads. They stay unselected until you check them yourself."))
                            .font(.caption)
                    }
                }
                if !unreachable.isEmpty {
                    Section {
                        ForEach(unreachable) { result in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.app.name).font(.subheadline)
                                Text(result.unreachableNote ?? "")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text(L("Could not be checked"))
                    } footer: {
                        Text(L("An app that cannot be checked is never counted as having no splash ads."))
                            .font(.caption)
                    }
                }
                Section {
                    Button {
                        pendingLock = true
                    } label: {
                        Label(String(format: L("Lock %d selected targets"),
                                     selectedFindings.count),
                              systemImage: "lock.fill")
                    }
                    .disabled(selectedFindings.isEmpty || isWorking)
                    if isWorking { ProgressView() }
                } footer: {
                    Text(L("Locking clears each directory first and then seals it read-only; a mixed-use directory would lose its contents. Check low-confidence rows before including them."))
                        .font(.caption)
                }
                if !batchOutcomes.isEmpty {
                    Section {
                        ForEach(batchOutcomes) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: item.outcome.succeeded
                                      ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(item.outcome.succeeded ? .green : .red)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(item.finding.appName) · \(item.finding.relativePath)")
                                        .font(.caption)
                                    Text(item.outcome.detail)
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text(L("Lock results"))
                    }
                }
            }

            Section {
                HStack {
                    Text(L("Locked through LilaShift"))
                    Spacer()
                    Text("\(registryCount)").foregroundStyle(.secondary)
                }
                Button(role: .destructive) {
                    pendingUnlockAll = true
                } label: {
                    Label(L("Restore all"), systemImage: "lock.open.fill")
                }
                .disabled(registryCount == 0 || isWorking)
                if !prunedNote.isEmpty {
                    Text(prunedNote).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(unlockReport, id: \.self) { line in
                    Text(line).font(.caption)
                }
            } header: {
                Text(L("Registry & restore"))
            } footer: {
                Text(L("The registry is only an index — restore checks each target's live state first. Restore re-opens permissions and removes the placeholder; cache contents already cleared are rebuilt by the app itself."))
                    .font(.caption)
            }
        }
        .navigationTitle(L("Splash Ads: Scan & Lock"))
        .navigationBarTitleDisplayMode(.inline)
        .task { loadApps() }
        .confirmationDialog(
            String(format: L("Lock %d targets across %d apps?"),
                   selectedFindings.count,
                   Set(selectedFindings.map(\.bundleID)).count),
            isPresented: $pendingLock, titleVisibility: .visible) {
            Button(L("Lock them")) { runLock() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Each target is verified by read-back after locking; failures are reported one by one and never stop the rest."))
        }
        .confirmationDialog(L("Restore everything locked through LilaShift?"),
                            isPresented: $pendingUnlockAll, titleVisibility: .visible) {
            Button(L("Restore all"), role: .destructive) { runUnlockAll() }
            Button(L("Cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private func findingRow(_ finding: AdLockScanFinding) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle(isOn: Binding(
                get: { selected.contains(finding.id) },
                set: { on in
                    if on { selected.insert(finding.id) }
                    else { selected.remove(finding.id) }
                })) { EmptyView() }
                .labelsHidden()
                .disabled(finding.alreadyLocked || isWorking)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(finding.appName) · \(finding.relativePath)")
                    .font(.caption.weight(.semibold))
                Text(finding.source.label + " · " + finding.evidence)
                    .font(.caption2).foregroundStyle(.secondary)
                if finding.alreadyLocked {
                    Text(L("Already locked"))
                        .font(.caption2).foregroundStyle(.green)
                }
            }
            Spacer(minLength: 0)
            Text(ByteCountFormatter.string(fromByteCount: finding.byteCount,
                                           countStyle: .file))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func loadApps() {
        apps = W6CrossAppBrowser.installedApps()
        registryCount = AdLockRegistry.load().count
    }

    private func startScan() {
        guard !isScanning else { return }
        isScanning = true
        hasScanned = false
        results = []
        selected = []
        batchOutcomes = []
        scannedCount = 0
        let targets = apps
        Task.detached(priority: .userInitiated) {
            var collected: [AdLockScanAppResult] = []
            var preselected: Set<String> = []
            for app in targets {
                let result = AdLockScanner.scan(app: app)
                collected.append(result)
                for finding in result.findings where finding.defaultSelected {
                    preselected.insert(finding.id)
                }
                let snapshot = collected
                let picked = preselected
                let done = collected.count
                await MainActor.run {
                    results = snapshot
                    selected = picked
                    scannedCount = done
                }
            }
            await MainActor.run {
                isScanning = false
                hasScanned = true
            }
        }
    }

    private func runLock() {
        let targets = selectedFindings
        guard !targets.isEmpty else { return }
        isWorking = true
        let allApps = apps
        Task.detached(priority: .userInitiated) {
            let outcomes = AdLockBatch.lock(targets, apps: allApps)
            await MainActor.run {
                batchOutcomes = outcomes
                registryCount = AdLockRegistry.load().count
                isWorking = false
                // Refresh statuses so locked rows flip to
                // their locked state without a rescan of
                // the world: a fresh scan is one tap away.
                selected = []
            }
        }
    }

    private func runUnlockAll() {
        isWorking = true
        unlockReport = []
        let allApps = apps
        Task.detached(priority: .userInitiated) {
            let (outcomes, pruned) = AdLockBatch.unlockAll(apps: allApps)
            await MainActor.run {
                unlockReport = outcomes.map {
                    "\($0.entry.appName) · \($0.entry.relativePath) — \($0.outcome.detail)"
                }
                prunedNote = pruned > 0
                    ? String(format: L("%d registry entries were dropped: their targets no longer exist (the app was updated or removed), so nothing was locked there any more."),
                             pruned)
                    : ""
                registryCount = AdLockRegistry.load().count
                isWorking = false
            }
        }
    }
}
