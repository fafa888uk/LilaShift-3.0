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
    @State private var knownApps: [W6CrossAppTarget] = []
    @State private var hasScannedKnown = false
    @State private var otherContainers: [CacheCleanEngine.OtherContainer] = []
    @State private var otherMessages: [String: String] = [:]
    @State private var hasScannedOther = false
    @State private var pendingOtherClean: CacheCleanEngine.OtherContainer?

    init() {
        self.osBuild = SystemDeviceIdentitySource().osBuild
    }

    private var capability: CacheCleanCapability {
        CacheCleanEngine.capability(osBuild: osBuild)
    }

    private var rankedApps: [W6CrossAppTarget] {
        apps.filter { measured[$0.bundleID] != nil }.sorted {
            total(of: $0) > total(of: $1)
        }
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
                Button(L("Scan WeChat & QQ caches")) { scanKnownApps() }
                    .disabled(isWorking)
                if hasScannedKnown && knownApps.isEmpty {
                    Text(L("WeChat and QQ are not installed on this device."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(knownApps) { app in
                    appRow(app)
                }
            } header: {
                Text(L("WeChat & QQ Quick Clean"))
            } footer: {
                Text(L("One-tap cache cleaning for the two biggest cache users. Only Library/Caches and tmp are cleaned; chats, login state and documents are never touched."))
            }

            Section {
                Button(L("Scan app caches")) { scanBatch(first: true) }
                    .disabled(isWorking)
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
                }
                ForEach(rankedApps) { app in
                    appRow(app)
                }
                if scannedCount < apps.count {
                    Button(L("Scan more apps")) { scanBatch(first: false) }
                        .disabled(isWorking)
                }
                if isWorking { ProgressView() }
            } header: {
                Text(L("Storage Analysis"))
            } footer: {
                Text(L("tmp files cannot be recovered after cleaning. The app rebuilds its cache as needed."))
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
            } footer: {
                Text(L("Everything under Library/Logs, crash reports included. Same material, wider sweep."))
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
            } footer: {
                Text(L("App-extension (PluginKitPlugin) and shared group (AppGroup) containers, measured with the same Caches + tmp rule as apps."))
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
    }

    @ViewBuilder
    private func appRow(_ app: W6CrossAppTarget) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(app.name).font(.subheadline)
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
        let snapshotApps = apps
        let snapshotScanned = scannedCount
        Task.detached(priority: .userInitiated) {
            let all = first ? W6CrossAppBrowser.installedApps() : snapshotApps
            let start = first ? 0 : snapshotScanned
            let batch = Array(all.dropFirst(start).prefix(Self.pageSize))
            var results: [String: (caches: Int64, tmp: Int64)] = [:]
            var skipped = 0
            for app in batch {
                // Counted, not silently dropped: an app whose
                // container cannot be located is reported in the
                // summary ("N apps skipped…") instead of the
                // scan quietly measuring fewer apps than exist.
                guard let root = app.containerURL else { skipped += 1; continue }
                if let m = CacheCleanEngine.measureAppCache(containerRoot: root) {
                    results[app.bundleID] = m
                }
            }
            let newScanned = start + batch.count
            await MainActor.run {
                if first {
                    apps = all
                    measured = [:]
                    messages = [:]
                    skippedNoContainer = 0
                }
                skippedNoContainer += skipped
                measured.merge(results) { _, new in new }
                scannedCount = newScanned
                hasScanned = true
                isWorking = false
            }
        }
    }

    /// One-tap entry for the cache-heavy apps: resolve the
    /// known bundle IDs against the installed-app inventory,
    /// measure only those containers, and reuse the same row +
    /// confirmation + read-back clean path as the full scan.
    /// Apps that are not installed produce no row at all.
    private func scanKnownApps() {
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let known = W6CrossAppBrowser.installedApps().filter {
                CacheCleanEngine.knownCacheHeavyBundleIDs.contains($0.bundleID)
            }
            var results: [String: (caches: Int64, tmp: Int64)] = [:]
            for app in known {
                guard let root = app.containerURL else { continue }
                if let m = CacheCleanEngine.measureAppCache(containerRoot: root) {
                    results[app.bundleID] = m
                }
            }
            await MainActor.run {
                knownApps = known
                measured.merge(results) { _, new in new }
                hasScannedKnown = true
                isWorking = false
            }
        }
    }

    private func clean(_ app: W6CrossAppTarget) {
        guard let root = app.containerURL else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let result = CacheCleanEngine.cleanAppCache(containerRoot: root)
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
