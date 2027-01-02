// SPDX-License-Identifier: GPL-3.0-only
//
//  CacheCleanView.swift
//  缓存真清理 + 存储分析 (WQ Files design reference): the
//  sections this file contributes to the True Cache Cleaner
//  page (`page.funCacheClean`) — a ranked, batched storage
//  analysis of every installed app's cache, per-app cleaning
//  with read-back freed-space reporting, and crash-log
//  cleaning, all through `CacheCleanEngine`.
//
//  Scanning is batched (`pageSize` apps per tap) and ranked,
//  so a phone with hundreds of apps never sits on one giant
//  measurement pass or one giant list — the failure mode the
//  app-source catalog already hit once.
//
//  Capability honesty: on sentinel-supported builds
//  (iOS 27.0–27.2.1) the capability is full. On iOS 27.3 the
//  primary container channel is blocked and only the
//  fallback remains, unverified from LilaShift's side: the
//  page labels that as experimental up front, still runs,
//  and lets read-back decide what gets reported — a failed
//  operation shows its real reason, never a fake freed
//  figure.

import SwiftUI

struct CacheCleanSections: View {
    /// Apps measured per scan batch; the list grows on demand.
    static let pageSize = 15

    private let osBuild: String?

    @State private var apps: [W6CrossAppTarget] = []
    @State private var measured: [String: (caches: Int64, tmp: Int64)] = [:]
    @State private var messages: [String: String] = [:]
    @State private var scannedCount = 0
    @State private var skippedNoContainer = 0
    @State private var hasScanned = false
    @State private var isWorking = false
    @State private var pendingClean: W6CrossAppTarget?
    @State private var crashLogBytes: Int64?
    @State private var crashLogMessage: String?
    @State private var confirmsCrashLogs = false
    @State private var sysLogBytes: Int64?
    @State private var sysLogMessage: String?
    @State private var confirmsSysLogs = false
    @State private var otherContainers: [CacheCleanEngine.OtherContainer] = []
    @State private var otherMessages: [String: String] = [:]
    @State private var hasScannedOther = false
    @State private var pendingOtherClean: CacheCleanEngine.OtherContainer?
    /// Minimum-size filter (MB) for the app list; persisted
    /// across launches. Apps below the threshold are hidden
    /// and cannot be cleaned from this page.
    @AppStorage("cacheCleanMinimumSizeMB") private var minimumSizeMB = 0
    /// W-22: user-added custom folders, the batch selection
    /// set, measured custom-folder sizes and the cleaning log.
    @State private var customRules: [CacheCleanCustomRule] = []
    @State private var selection: Set<String> = []
    @State private var customMeasured: [String: Int64] = [:]
    @State private var cleanLog: [CacheCleanLogEntry] = []
    @State private var pendingCustomClean: CacheCleanCustomRule?
    @State private var confirmsCleanSelected = false
    /// W-23: scan checkpointing — throttled writer, the
    /// restored-from-last-session note, and scene-phase resume.
    @State private var checkpointWriter = CacheCleanCheckpointWriter()
    @State private var restoredNote: String?
    @State private var scanResumable = false
    @Environment(\.scenePhase) private var scenePhase
    /// T-18: scan-time (dev, ino) identities per app, handed
    /// back to the engine at clean time for re-validation,
    /// and the three-stage confirmation gate for batch cleans.
    @State private var scanIdentities:
        [String: [String: CleanerSafetyPolicy.FileIdentitySnapshot]] = [:]
    private let cleanGate = CleanerSafetyPolicy.ConfirmationGate()

    /// The batch-clean operation identifier the confirmation
    /// gate binds to: the sorted selected bundle IDs, so a
    /// changed selection is a different operation and an old
    /// acknowledgement can never authorize it.
    private var cleanOperationID: String {
        "batch:" + selection.sorted().joined(separator: ",")
    }

    init() {
        self.osBuild = SystemDeviceIdentitySource().osBuild
    }

    private var capability: CacheCleanCapability {
        CacheCleanEngine.capability(osBuild: osBuild)
    }

    private var rankedApps: [W6CrossAppTarget] {
        apps.filter { app in
            guard measured[app.bundleID] != nil else { return false }
            return CacheCleanPolicy.passesMinimumSize(
                totalBytes: total(of: app), minimumMB: Int64(minimumSizeMB))
        }.sorted {
            total(of: $0) > total(of: $1)
        }
    }

    /// Measured apps currently hidden by the minimum-size
    /// filter (shown as a count so the filter never looks
    /// like lost scan results).
    private var hiddenByMinimumSize: Int {
        apps.filter { app in
            measured[app.bundleID] != nil
                && !CacheCleanPolicy.passesMinimumSize(
                    totalBytes: total(of: app), minimumMB: Int64(minimumSizeMB))
        }.count
    }

    private var totalCleanable: Int64 {
        measured.values.reduce(0) { $0 + $1.caches + $1.tmp }
    }

    private func total(of app: W6CrossAppTarget) -> Int64 {
        guard let m = measured[app.bundleID] else { return 0 }
        return m.caches + m.tmp
    }

    var body: some View {
        Group {
            // Status only. The section renders solely when
            // there is a capability limit to
            // report, so a fully capable device shows no empty
            // header block.
            if capability.isExperimental {
                Section {
                    Label(L("Experimental on this iOS version"),
                          systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(L("On iOS 27.3 the container access channel is restricted: the primary channel is blocked and only the fallback channel remains, which is not verified on this version. Scanning and cleaning still run, but every result is verified by read-back and failures show the real reason."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } header: {
                    Text(L("Cache Cleanup & Storage Analysis"))
                }
            }

            Section {
                Button(L("Scan app caches")) { scanBatch(first: true) }
                    .disabled(isWorking)
                if let restoredNote {
                    Text(restoredNote)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if scanResumable && !isWorking {
                    Button(L("Resume scan")) { scanBatch(first: false) }
                }
                if hasScanned {
                    Text(String(format: L("Measured %d apps · %@ cleanable in total"),
                                measured.count, Self.byteText(totalCleanable)))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if apps.isEmpty {
                        Text(L("No installed apps could be listed on this device. The app inventory channel returned nothing — screenshot this page and send it back."))
                            .font(.caption).foregroundStyle(.orange)
                    } else if skippedNoContainer > 0 {
                        Text(String(format: L("%d apps were skipped because their containers could not be located (the container-resolution channel is restricted on this iOS version); they were not measured."),
                                    skippedNoContainer))
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Picker(L("Hide apps smaller than"), selection: $minimumSizeMB) {
                        ForEach(CacheCleanPolicy.minimumSizeOptionsMB, id: \.self) { option in
                            Text(option == 0 ? L("Off")
                                 : Self.byteText(option * 1024 * 1024)).tag(Int(option))
                        }
                    }
                    if minimumSizeMB > 0 && hiddenByMinimumSize > 0 {
                        Text(String(format: L("%d apps are hidden by the size filter and will not be cleaned."),
                                    hiddenByMinimumSize))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(rankedApps) { app in
                    appRow(app)
                }
                if scannedCount < apps.count {
                    Button(L("Scan more apps")) { scanBatch(first: false) }
                        .disabled(isWorking)
                }
                if !rankedApps.isEmpty {
                    HStack {
                        Button(L("Select All")) {
                            selection = CacheCleanSelection.selectAll(
                                ids: rankedApps.map(\.bundleID))
                        }
                        Button(L("Invert selection")) {
                            selection = CacheCleanSelection.invert(
                                ids: rankedApps.map(\.bundleID), selected: selection)
                        }
                        Button(L("Clear selection")) {
                            selection = CacheCleanSelection.selectNone()
                        }
                        Button(L("Large caches over 50 MB")) {
                            selection = CacheCleanSelection.largeCaches(
                                totals: Dictionary(uniqueKeysWithValues:
                                    rankedApps.map { ($0.bundleID, total(of: $0)) }))
                        }
                    }
                    .font(.subheadline)
                    .disabled(isWorking)
                    Button(L("Clean selected"), role: .destructive) {
                        // T-18 three-stage gate, stage 1: the
                        // operation presents its scope (the
                        // current selection) and the confirmation
                        // dialog opens only if the gate accepts.
                        if cleanGate.begin(operationID: cleanOperationID) {
                            confirmsCleanSelected = true
                        }
                    }
                    .disabled(isWorking || selection.isEmpty)
                }
                if isWorking { ProgressView() }
            } header: {
                Text(L("Storage Analysis"))
            } footer: {
                Text(L("tmp files cannot be recovered after cleaning. The app rebuilds its cache as needed."))
            }

            Section {
                if customRules.isEmpty {
                    Text(L("No custom cache folders yet. Long-press a folder in the cross-app browser to add one."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(L("Refresh")) { measureCustomRules() }
                    .disabled(isWorking || customRules.isEmpty)
                ForEach(customRules) { rule in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.appName).font(.subheadline)
                        Text(rule.relativePath)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        Text(rule.mode == .alwaysSelect ? L("Always select") : L("Select by hand"))
                            .font(.caption).foregroundStyle(.secondary)
                        if let bytes = customMeasured[rule.id] {
                            Text(Self.byteText(bytes))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            Button(L("Clean"), role: .destructive) {
                                pendingCustomClean = rule
                            }
                            .font(.subheadline)
                            .disabled(isWorking)
                            Button(L("Delete"), role: .destructive) {
                                customRules = CacheCleanCustomRuleStore.remove(id: rule.id)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(L("Custom cache folders"))
            }

            Section {
                if cleanLog.isEmpty {
                    Text(L("No activity yet."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(cleanLog.prefix(50)) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.appName).font(.subheadline)
                        if !entry.relativePath.isEmpty {
                            Text(entry.relativePath)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Text(String(format: L("Freed %@ (verified by read-back)."),
                                    Self.byteText(entry.freedBytes)))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(entry.date, style: .date)
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(L("Cleaning log"))
            }

            Section {
                if let crashLogBytes {
                    LabeledContent(L("Crash logs"),
                                   value: Self.byteText(crashLogBytes))
                }
                Button(L("Measure crash logs")) { measureCrashLogs() }
                    .disabled(isWorking)
                Button(L("Clean crash logs"), role: .destructive) { confirmsCrashLogs = true }
                    .disabled(isWorking || (crashLogBytes ?? 0) == 0)
                if let crashLogMessage {
                    Text(crashLogMessage).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Crash logs"))
            } footer: {
                Text(L("Crash logs are diagnostic records under Library/Logs/CrashReporter. Deleting them loses troubleshooting material and nothing else."))
            }

            Section {
                if let sysLogBytes {
                    LabeledContent(L("System logs"),
                                   value: Self.byteText(sysLogBytes))
                }
                Button(L("Measure system logs")) { measureSysLogs() }
                    .disabled(isWorking)
                Button(L("Clean system logs"), role: .destructive) { confirmsSysLogs = true }
                    .disabled(isWorking || (sysLogBytes ?? 0) == 0)
                if let sysLogMessage {
                    Text(sysLogMessage).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("System logs"))
            }

            Section {
                Button(L("Scan extension & group containers")) { scanOther() }
                    .disabled(isWorking)
                if hasScannedOther && otherContainers.isEmpty {
                    Text(L("No extension or group container over 64 KB of cache was found (smaller ones are not reported)."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(otherContainers, id: \.path) { container in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(container.identifier)
                            .font(.subheadline).lineLimit(2)
                        Text(String(format: L("Caches %@ · tmp %@"),
                                    Self.byteText(container.caches),
                                    Self.byteText(container.tmp)))
                            .font(.caption).foregroundStyle(.secondary)
                        if let message = otherMessages[container.path] {
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                        Button(L("Clean"), role: .destructive) {
                            pendingOtherClean = container
                        }
                        .font(.subheadline)
                        .disabled(isWorking || container.total == 0)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text(L("Extension & group containers"))
            }
        }
        .confirmationDialog(L("Clean this app's cache?"),
                            isPresented: Binding(get: { pendingClean != nil },
                                                 set: { if !$0 { pendingClean = nil } }),
                            titleVisibility: .visible) {
            if let app = pendingClean {
                Button(L("Clean"), role: .destructive) {
                    pendingClean = nil
                    clean(app)
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingClean = nil }
        } message: {
            Text(L("tmp files cannot be recovered after cleaning. The app rebuilds its cache as needed."))
        }
        .confirmationDialog(L("Clean crash logs?"),
                            isPresented: $confirmsCrashLogs, titleVisibility: .visible) {
            Button(L("Clean"), role: .destructive) { cleanCrashLogs() }
            Button(L("Cancel"), role: .cancel) {}
        }
        .confirmationDialog(L("Clean system logs?"),
                            isPresented: $confirmsSysLogs, titleVisibility: .visible) {
            Button(L("Clean"), role: .destructive) { cleanSysLogs() }
            Button(L("Cancel"), role: .cancel) {}
        }
        .confirmationDialog(L("Clean this container's cache?"),
                            isPresented: Binding(get: { pendingOtherClean != nil },
                                                 set: { if !$0 { pendingOtherClean = nil } }),
                            titleVisibility: .visible) {
            if let container = pendingOtherClean {
                Button(L("Clean"), role: .destructive) {
                    pendingOtherClean = nil
                    cleanOther(container)
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingOtherClean = nil }
        } message: {
            Text(L("tmp files cannot be recovered after cleaning. The app rebuilds its cache as needed."))
        }
        .confirmationDialog(L("Clean selected"),
                            isPresented: $confirmsCleanSelected, titleVisibility: .visible) {
            Button(L("Clean"), role: .destructive) {
                // Stages 2 + 3: acknowledge the scope shown,
                // then authorize this exact operation. Any
                // stage mismatch and nothing runs.
                if cleanGate.acknowledgeScope(operationID: cleanOperationID),
                   cleanGate.authorize(operationID: cleanOperationID) {
                    cleanSelected()
                }
                cleanGate.finish(operationID: cleanOperationID)
            }
            Button(L("Cancel"), role: .cancel) { cleanGate.cancel() }
        } message: {
            Text(L("tmp files cannot be recovered after cleaning. The app rebuilds its cache as needed."))
        }
        .confirmationDialog(L("Clean this app's cache?"),
                            isPresented: Binding(get: { pendingCustomClean != nil },
                                                 set: { if !$0 { pendingCustomClean = nil } }),
                            titleVisibility: .visible) {
            if let rule = pendingCustomClean {
                Button(L("Clean"), role: .destructive) {
                    pendingCustomClean = nil
                    cleanCustom(rule)
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingCustomClean = nil }
        }
        .task {
            customRules = CacheCleanCustomRuleStore.load()
            cleanLog = CacheCleanLogStore.load()
            restoreCheckpoint()
        }
        .refreshable {
            // Pull-to-refresh: a fresh scan from the top.
            scanBatch(first: true)
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning to the foreground with an unfinished
            // scan resumes it from the checkpoint instead of
            // starting over.
            if phase == .active, scanResumable, !isWorking {
                scanBatch(first: false)
            }
        }
    }

    // MARK: - W-23 checkpoint restore / write

    /// Restores the persisted scan, if any. Measurements and
    /// the scan position come back; the selection does NOT —
    /// a restored scan never pre-selects anything.
    private func restoreCheckpoint() {
        guard !hasScanned, let checkpoint = CacheCleanCheckpointStore.load()
        else { return }
        let all = W6CrossAppBrowser.installedApps()
        guard !all.isEmpty else { return }
        apps = all
        measured = checkpoint.measured.mapValues { (caches: $0.caches, tmp: $0.tmp) }
        // Only measurements for apps still installed count.
        measured = measured.filter { key, _ in all.contains { $0.bundleID == key } }
        scannedCount = min(checkpoint.scannedCount, all.count)
        hasScanned = true
        scanResumable = checkpoint.isResumable
        selection = CacheCleanSelection.selectNone()
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        restoredNote = String(format: L("Scan restored from the last session (measured %@)."),
                              formatter.string(from: checkpoint.updatedAt))
    }

    /// Writes a checkpoint through the ~1 s throttle; forced
    /// at batch boundaries and on completion.
    private func writeCheckpoint(force: Bool = false) {
        guard checkpointWriter.shouldWrite(now: Date(), force: force) else { return }
        let checkpoint = CacheCleanScanCheckpoint(
            measured: measured.mapValues {
                CacheCleanScanCheckpoint.Measurement(caches: $0.caches, tmp: $0.tmp)
            },
            scannedCount: scannedCount,
            totalCount: apps.count,
            updatedAt: Date(),
            completed: scannedCount >= apps.count)
        CacheCleanCheckpointStore.save(checkpoint)
        scanResumable = checkpoint.isResumable
    }

    @ViewBuilder
    private func appRow(_ app: W6CrossAppTarget) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(app.name).font(.subheadline)
                Spacer()
                Button {
                    if selection.contains(app.bundleID) {
                        selection.remove(app.bundleID)
                    } else {
                        selection.insert(app.bundleID)
                    }
                } label: {
                    Image(systemName: selection.contains(app.bundleID)
                          ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Clean selected"))
            }
            Text(app.bundleID).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if let m = measured[app.bundleID] {
                Text(String(format: L("Caches %@ · tmp %@"),
                            Self.byteText(m.caches), Self.byteText(m.tmp)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let message = messages[app.bundleID] {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Button(L("Clean"), role: .destructive) { pendingClean = app }
                .font(.subheadline)
                .disabled(isWorking || total(of: app) == 0)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Work

    private func scanBatch(first: Bool) {
        isWorking = true
        if first { restoredNote = nil }
        let snapshotApps = apps
        let snapshotScanned = scannedCount
        Task.detached(priority: .userInitiated) {
            let all = first ? W6CrossAppBrowser.installedApps() : snapshotApps
            let start = first ? 0 : snapshotScanned
            let batch = Array(all.dropFirst(start).prefix(Self.pageSize))
            await MainActor.run {
                if first {
                    apps = all
                    measured = [:]
                    messages = [:]
                    skippedNoContainer = 0
                    scannedCount = 0
                }
            }
            // Results merge per app (not per batch) so the
            // checkpoint writer sees fresh state continuously:
            // a checkpoint lands about once a second while the
            // scan runs, and switching pages or backgrounding
            // the app never loses more than the current app.
            for app in batch {
                // Counted, not silently dropped: an app whose
                // container cannot be located is reported in the
                // summary ("N apps skipped…") instead of the
                // scan quietly measuring fewer apps than exist.
                var result: (caches: Int64, tmp: Int64)?
                var identities: [String: CleanerSafetyPolicy.FileIdentitySnapshot] = [:]
                var skipped = false
                if let root = app.containerURL {
                    if let full = CacheCleanEngine.measureAppCacheWithIdentities(
                        containerRoot: root) {
                        result = (full.caches, full.tmp)
                        identities = full.identities
                    }
                } else {
                    skipped = true
                }
                await MainActor.run {
                    if skipped { skippedNoContainer += 1 }
                    if let result {
                        measured[app.bundleID] = result
                        scanIdentities[app.bundleID] = identities
                    }
                    scannedCount += 1
                    hasScanned = true
                    // W-22: apps with an Always Select custom
                    // folder join the batch selection on their
                    // own; Select by Hand folders never do.
                    if result != nil,
                       !CacheCleanCustomRuleStore.alwaysSelectedPaths(
                           forBundleID: app.bundleID, in: customRules).isEmpty {
                        selection.insert(app.bundleID)
                    }
                    writeCheckpoint()
                }
            }
            await MainActor.run {
                isWorking = false
                writeCheckpoint(force: true)
            }
        }
    }

    // MARK: - W-22 custom folders, selection, log

    private func measureCustomRules() {
        let rules = customRules
        let targets = apps
        isWorking = true
        Task.detached(priority: .userInitiated) {
            var sizes: [String: Int64] = [:]
            for rule in rules {
                // The rule follows the app: the container is
                // resolved from the bundle ID right now, never
                // from a stored absolute path.
                guard let app = targets.first(where: { $0.bundleID == rule.bundleID })
                        ?? W6CrossAppBrowser.installedApps()
                            .first(where: { $0.bundleID == rule.bundleID }),
                      let root = app.containerURL else { continue }
                let target = root.appendingPathComponent(rule.relativePath)
                sizes[rule.id] = W6FileBrowser.measureDirectory(target).byteCount
            }
            await MainActor.run {
                customMeasured = sizes
                isWorking = false
            }
        }
    }

    private func cleanCustom(_ rule: CacheCleanCustomRule) {
        guard let app = apps.first(where: { $0.bundleID == rule.bundleID })
                ?? W6CrossAppBrowser.installedApps()
                    .first(where: { $0.bundleID == rule.bundleID }),
              let root = app.containerURL else {
            messages[rule.bundleID] = L("The app container could not be opened; the access channel is unavailable on this device or iOS version.")
            return
        }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let result = CacheCleanEngine.cleanFolder(
                containerRoot: root, relativePath: rule.relativePath)
            await MainActor.run {
                if result.bytesAfter != nil {
                    cleanLog = CacheCleanLogStore.append(CacheCleanLogEntry(
                        bundleID: rule.bundleID, appName: rule.appName,
                        relativePath: rule.relativePath,
                        freedBytes: result.freedBytes, date: Date()))
                } else {
                    // A failed custom-folder clean used to
                    // vanish silently; the row now carries the
                    // reason like the single-app path does.
                    messages[rule.bundleID] = String(
                        format: L("Clean failed: %@"),
                        result.failures.first ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version."))
                }
                measureCustomRules()
                isWorking = false
            }
        }
    }

    private func cleanSelected() {
        let chosen = rankedApps.filter { selection.contains($0.bundleID) }
        guard !chosen.isEmpty else { return }
        isWorking = true
        let rules = customRules
        Task.detached(priority: .userInitiated) {
            var logEntries: [CacheCleanLogEntry] = []
            var failureMessages: [String: String] = [:]
            for app in chosen {
                guard let root = app.containerURL else {
                    failureMessages[app.bundleID] =
                        L("The app container could not be opened; the access channel is unavailable on this device or iOS version.")
                    continue
                }
                let result = CacheCleanEngine.cleanAppCache(
                    containerRoot: root,
                    expectedIdentities: scanIdentities[app.bundleID] ?? [:])
                if result.bytesAfter != nil {
                    logEntries.append(CacheCleanLogEntry(
                        bundleID: app.bundleID, appName: app.name,
                        relativePath: "", freedBytes: result.freedBytes,
                        date: Date()))
                } else {
                    failureMessages[app.bundleID] = String(
                        format: L("Clean failed: %@"),
                        result.failures.first ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version."))
                }
                for path in CacheCleanCustomRuleStore.alwaysSelectedPaths(
                    forBundleID: app.bundleID, in: rules) {
                    let folderResult = CacheCleanEngine.cleanFolder(
                        containerRoot: root, relativePath: path)
                    if folderResult.bytesAfter != nil {
                        logEntries.append(CacheCleanLogEntry(
                            bundleID: app.bundleID, appName: app.name,
                            relativePath: path,
                            freedBytes: folderResult.freedBytes, date: Date()))
                    } else if failureMessages[app.bundleID] == nil {
                        failureMessages[app.bundleID] = String(
                            format: L("Clean failed: %@"),
                            folderResult.failures.first ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version."))
                    }
                }
            }
            await MainActor.run {
                for entry in logEntries.reversed() {
                    cleanLog = CacheCleanLogStore.append(entry)
                }
                // Per-item outcomes are written back to the
                // rows: a batch clean that failed for one app
                // says so on that app's row instead of the
                // selection just clearing in silence.
                for (bundleID, message) in failureMessages {
                    messages[bundleID] = message
                }
                selection = []
                isWorking = false
                scanBatch(first: true)
            }
        }
    }

    private func clean(_ app: W6CrossAppTarget) {
        guard let root = app.containerURL else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let result = CacheCleanEngine.cleanAppCache(
                containerRoot: root,
                expectedIdentities: scanIdentities[app.bundleID] ?? [:])
            let remeasured = CacheCleanEngine.measureAppCache(containerRoot: root)
            await MainActor.run {
                if let remeasured {
                    measured[app.bundleID] = remeasured
                }
                if !result.reachable {
                    messages[app.bundleID] = result.failures.first
                        ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version.")
                } else if result.bytesAfter != nil && result.failures.isEmpty {
                    messages[app.bundleID] = String(
                        format: L("Freed %@ (verified by read-back)."),
                        Self.byteText(result.freedBytes))
                    cleanLog = CacheCleanLogStore.append(CacheCleanLogEntry(
                        bundleID: app.bundleID, appName: app.name,
                        relativePath: "", freedBytes: result.freedBytes,
                        date: Date()))
                } else {
                    messages[app.bundleID] = String(
                        format: L("Clean failed: %@"),
                        result.failures.first ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version."))
                }
                isWorking = false
            }
        }
    }

    private func measureCrashLogs() {
        isWorking = true
        Task.detached(priority: .userInitiated) {
            var total: Int64 = 0
            var anyReachable = false
            for path in CacheCleanEngine.crashLogPaths {
                if let bytes = CacheCleanEngine.measureDirectory(atPath: path) {
                    total += bytes
                    anyReachable = true
                }
            }
            await MainActor.run {
                crashLogBytes = anyReachable ? total : nil
                crashLogMessage = anyReachable ? nil
                    : L("The crash log directory could not be opened.")
                isWorking = false
            }
        }
    }

    private func cleanCrashLogs() {
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let results = CacheCleanEngine.cleanCrashLogs()
            let freed = results.reduce(Int64(0)) { $0 + $1.freedBytes }
            let firstFailure = results.flatMap(\.failures).first
            var remaining: Int64 = 0
            var anyReachable = false
            for path in CacheCleanEngine.crashLogPaths {
                if let bytes = CacheCleanEngine.measureDirectory(atPath: path) {
                    remaining += bytes
                    anyReachable = true
                }
            }
            await MainActor.run {
                crashLogBytes = anyReachable ? remaining : nil
                if firstFailure == nil && results.allSatisfy({ $0.bytesAfter != nil }) {
                    crashLogMessage = String(
                        format: L("Freed %@ (verified by read-back)."),
                        Self.byteText(freed))
                } else {
                    crashLogMessage = String(
                        format: L("Clean failed: %@"),
                        firstFailure ?? L("The crash log directory could not be opened."))
                }
                isWorking = false
            }
        }
    }

    private func measureSysLogs() {
        isWorking = true
        Task.detached(priority: .userInitiated) {
            var total: Int64 = 0
            var anyReachable = false
            for path in CacheCleanEngine.systemLogPaths {
                if let bytes = CacheCleanEngine.measureDirectory(atPath: path) {
                    total += bytes
                    anyReachable = true
                }
            }
            await MainActor.run {
                sysLogBytes = anyReachable ? total : nil
                sysLogMessage = anyReachable ? nil
                    : L("The system log directory could not be opened.")
                isWorking = false
            }
        }
    }

    private func cleanSysLogs() {
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let results = CacheCleanEngine.cleanSystemLogs()
            let freed = results.reduce(Int64(0)) { $0 + $1.freedBytes }
            let firstFailure = results.flatMap(\.failures).first
            var remaining: Int64 = 0
            var anyReachable = false
            for path in CacheCleanEngine.systemLogPaths {
                if let bytes = CacheCleanEngine.measureDirectory(atPath: path) {
                    remaining += bytes
                    anyReachable = true
                }
            }
            await MainActor.run {
                sysLogBytes = anyReachable ? remaining : nil
                if firstFailure == nil && results.allSatisfy({ $0.bytesAfter != nil }) {
                    sysLogMessage = String(
                        format: L("Freed %@ (verified by read-back)."),
                        Self.byteText(freed))
                } else {
                    sysLogMessage = String(
                        format: L("Clean failed: %@"),
                        firstFailure ?? L("The system log directory could not be opened."))
                }
                isWorking = false
            }
        }
    }

    private func scanOther() {
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let rows = CacheCleanEngine.scanOtherContainers()
            await MainActor.run {
                otherContainers = rows
                otherMessages = [:]
                hasScannedOther = true
                isWorking = false
            }
        }
    }

    private func cleanOther(_ container: CacheCleanEngine.OtherContainer) {
        isWorking = true
        let root = URL(fileURLWithPath: container.path, isDirectory: true)
        Task.detached(priority: .userInitiated) {
            let result = CacheCleanEngine.cleanAppCache(containerRoot: root)
            let remeasured = CacheCleanEngine.measureAppCache(containerRoot: root)
            await MainActor.run {
                if let remeasured {
                    if let index = otherContainers.firstIndex(where: { $0.path == container.path }) {
                        otherContainers[index] = CacheCleanEngine.OtherContainer(
                            identifier: container.identifier, path: container.path,
                            caches: remeasured.caches, tmp: remeasured.tmp)
                    }
                }
                if !result.reachable {
                    otherMessages[container.path] = result.failures.first
                        ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version.")
                } else if result.bytesAfter != nil && result.failures.isEmpty {
                    otherMessages[container.path] = String(
                        format: L("Freed %@ (verified by read-back)."),
                        Self.byteText(result.freedBytes))
                } else {
                    otherMessages[container.path] = String(
                        format: L("Clean failed: %@"),
                        result.failures.first ?? L("The app container could not be opened; the access channel is unavailable on this device or iOS version."))
                }
                isWorking = false
            }
        }
    }

    static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
