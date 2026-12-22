// SPDX-License-Identifier: GPL-3.0-only
//
//  AdLockView.swift
//  开屏广告缓存精准锁死 (Erosion-CN port, 58000061): pick an
//  installed app from the dedicated splash-ad path table, check
//  which targets exist in its container, then lock or restore
//  each target with read-back verification via `AdLockEngine`.
//
//  Capability honesty: the container lease is the worse_query
//  channel, blocked from iOS 27.3 beta 2. On a blocked or
//  unconfirmable build this page shows the sentinel state and
//  offers no actions at all — no fake switches, no empty list
//  pretending there is nothing to lock. Locking only stops
//  locally cached splash ads; ads fetched live over the network
//  can still appear (pair with a proxy ad-blocking ruleset).
//  Restoring a target needs the same channel: if access is gone
//  after a reboot, restore reports the real reason and the
//  target stays locked.

import SwiftUI

struct AdLockView: View {
    let osBuild: String?

    @State private var installedTableApps: [W6CrossAppTarget] = []
    @State private var selectedAppID: String?
    @State private var rows: [AdLockRow] = []
    @State private var containerReachable = false
    @State private var hasChecked = false
    @State private var isWorking = false
    @State private var pendingLockAll = false
    @State private var pendingUnlockAll = false

    struct AdLockRow: Identifiable {
        let entry: W6SplashAdPathEntry
        var status: AdLockTargetStatus
        var message: String?
        var id: String { entry.relativePath }
    }

    private var sentinel: VersionSentinelState {
        VersionSentinel.state(forBuild: osBuild)
    }

    private var gated: Bool { VersionSentinel.gatesFunction(sentinel) }

    private var lockableRows: [AdLockRow] {
        rows.filter { $0.status.exists && !$0.status.isLocked }
    }

    private var lockedRows: [AdLockRow] {
        rows.filter { $0.status.exists && $0.status.isLocked }
    }

    var body: some View {
        List {
            if gated {
                Section {
                    Label(L("Splash ad locking is unavailable on this iOS version."),
                          systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(VersionSentinel.supportedRangeDescription(for: sentinel))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let guidance = VersionSentinel.guidance(for: sentinel) {
                        Text(guidance).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(L("This feature reaches other apps' containers through the same access channel as the cross-app browser. From iOS 27.3 beta 2 that channel is blocked, so locking cannot run here. This is an access-channel limit, not a MobileGestalt limit."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } header: {
                    Text(L("Unavailable on this device"))
                }
            } else {
                Section {
                    Text(L("Locking clears a splash-ad cache target, drops in a read-only placeholder and locks the folder so the ad SDK cannot rebuild it. Only locally cached splash ads are stopped; ads loaded live over the network can still appear — pair this with a proxy ad-blocking ruleset for both."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(L("Restore also needs this access channel. After a reboot, open LilaShift and let access re-establish before restoring. Restoring a config file only restores write access; the app rebuilds its own ad config."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } header: {
                    Text(L("How it works"))
                }

                Section {
                    if installedTableApps.isEmpty {
                        Text(L("None of the table apps are installed, or their containers could not be listed on this device."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Picker(L("App"), selection: $selectedAppID) {
                            Text(L("Choose an app")).tag(String?(nil))
                            ForEach(installedTableApps) { app in
                                Text(app.name).tag(Optional(app.bundleID))
                            }
                        }
                        .pickerStyle(.menu)
                        Button(L("Check this app's splash-ad targets")) { checkSelectedApp() }
                            .disabled(selectedAppID == nil || isWorking)
                        if isWorking { ProgressView() }
                    }
                } header: {
                    Text(L("Choose an app"))
                }

                if hasChecked {
                    Section {
                        if !containerReachable {
                            Text(L("The app container could not be opened on this device, so no target state can be read."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else if rows.isEmpty {
                            Text(L("No table paths were found in this container. The app may have moved them in a newer version."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(rows) { row in
                            rowView(row)
                        }
                        if !lockableRows.isEmpty {
                            Button(L("Lock all found targets")) { pendingLockAll = true }
                                .disabled(isWorking)
                        }
                        if !lockedRows.isEmpty {
                            Button(L("Restore all locked targets")) { pendingUnlockAll = true }
                                .disabled(isWorking)
                        }
                    } header: {
                        Text(L("Targets"))
                    } footer: {
                        Text(L("Every lock and restore is verified by reading the target back. A failure shows the real reason and changes nothing else."))
                    }
                }
            }
        }
        .navigationTitle(L("Splash Ad Cache Lock"))
        .task {
            guard !gated else { return }
            let wanted = Set(W6SplashAdPathTable.entries.map(\.bundleID))
            let listed = await Task.detached(priority: .userInitiated) {
                W6CrossAppBrowser.installedApps().filter { wanted.contains($0.bundleID) }
            }.value
            guard !Task.isCancelled else { return }
            installedTableApps = listed
        }
        .confirmationDialog(L("Lock all found targets?"),
                            isPresented: $pendingLockAll, titleVisibility: .visible) {
            Button(L("Lock all"), role: .destructive) { runBatch(lock: true) }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Each found target will be cleared and locked, then verified by read-back. Whitelisted or missing targets are skipped."))
        }
        .confirmationDialog(L("Restore all locked targets?"),
                            isPresented: $pendingUnlockAll, titleVisibility: .visible) {
            Button(L("Restore all")) { runBatch(lock: false) }
            Button(L("Cancel"), role: .cancel) {}
        }
    }

    @ViewBuilder
    private func rowView(_ row: AdLockRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.entry.relativePath).font(.subheadline).lineLimit(2)
            HStack(spacing: 8) {
                if !row.status.exists {
                    Text(L("Not found")).font(.caption).foregroundStyle(.secondary)
                } else if row.status.isLocked {
                    Text(L("Locked")).font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(.green.opacity(0.2), in: Capsule())
                } else {
                    Text(String(format: L("Found · %@"), Self.byteText(row.status.byteCount)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(row.entry.verification.title).font(.caption).foregroundStyle(.secondary)
            }
            if let message = row.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if row.status.exists {
                if row.status.isLocked {
                    Button(L("Restore")) { runSingle(row, lock: false) }
                        .font(.subheadline).disabled(isWorking)
                } else {
                    Button(L("Lock")) { runSingle(row, lock: true) }
                        .font(.subheadline).disabled(isWorking)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Work

    private func selectedContainer() -> (app: W6CrossAppTarget, root: URL)? {
        guard let bundleID = selectedAppID,
              let app = installedTableApps.first(where: { $0.bundleID == bundleID }),
              let root = app.containerURL else { return nil }
        return (app, root)
    }

    private func checkSelectedApp() {
        guard let (app, root) = selectedContainer() else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            let check = W6SplashAdPathTable.check(in: root, bundleID: app.bundleID)
            var built: [AdLockRow] = []
            if check.containerReachable {
                for match in check.matches where match.exists {
                    let status = AdLockEngine.status(containerRoot: root,
                                                     relativePath: match.entry.relativePath)
                    built.append(AdLockRow(entry: match.entry, status: status))
                }
            }
            let reachable = check.containerReachable
            await MainActor.run {
                rows = built
                containerReachable = reachable
                hasChecked = true
                isWorking = false
            }
        }
    }

    private func runSingle(_ row: AdLockRow, lock: Bool) {
        guard let (_, root) = selectedContainer() else { return }
        isWorking = true
        let relativePath = row.entry.relativePath
        Task.detached(priority: .userInitiated) {
            let outcome = lock
                ? AdLockEngine.lock(containerRoot: root, relativePath: relativePath)
                : AdLockEngine.unlock(containerRoot: root, relativePath: relativePath)
            let status = AdLockEngine.status(containerRoot: root, relativePath: relativePath)
            await MainActor.run {
                if let index = rows.firstIndex(where: { $0.id == relativePath }) {
                    rows[index].status = status
                    rows[index].message = outcome.detail
                }
                isWorking = false
            }
        }
    }

    private func runBatch(lock: Bool) {
        guard let (_, root) = selectedContainer() else { return }
        let targets = (lock ? lockableRows : lockedRows).map(\.id)
        guard !targets.isEmpty else { return }
        isWorking = true
        Task.detached(priority: .userInitiated) {
            var results: [String: (AdLockTargetStatus, String)] = [:]
            for path in targets {
                let outcome = lock
                    ? AdLockEngine.lock(containerRoot: root, relativePath: path)
                    : AdLockEngine.unlock(containerRoot: root, relativePath: path)
                let status = AdLockEngine.status(containerRoot: root, relativePath: path)
                results[path] = (status, outcome.detail)
            }
            await MainActor.run {
                for index in rows.indices {
                    if let (status, detail) = results[rows[index].id] {
                        rows[index].status = status
                        rows[index].message = detail
                    }
                }
                isWorking = false
            }
        }
    }

    static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
