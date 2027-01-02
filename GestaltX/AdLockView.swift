// SPDX-License-Identifier: GPL-3.0-only
//
//  AdLockView.swift
//  开屏广告缓存精准锁死 (Erosion-CN port, 58000061): pick an
//  installed app from the dedicated splash-ad path table, check
//  which targets exist in its container, then lock or restore
//  each target with read-back verification via `AdLockEngine`.
//
//  Capability honesty: the container lease is the worse_query
//  channel, blocked from iOS 27.3 beta 2 — but the engine also
//  reaches containers through the hotd0g channel (a consumed
//  read-write token, or the shim's own grant), which that
//  block does not cover. On a blocked or unconfirmable build
//  this page therefore shows the sentinel state as information
//  and still offers the check: access is measured on the
//  device, never assumed — no fake switches, and when no
//  channel reaches a container the page names the channel's
//  real failure instead of an empty list pretending there is
//  nothing to lock. Locking only stops locally cached splash
//  ads; ads fetched live over the network can still appear
//  (pair with a proxy ad-blocking ruleset). Restoring a target
//  needs the same channels: if access is gone after a reboot,
//  restore reports the real reason and the target stays
//  locked.

import SwiftUI

struct AdLockView: View {
    let osBuild: String?

    @State private var installedTableApps: [W6CrossAppTarget] = []
    @State private var inventoryCount = 0
    @State private var unresolvableTableApps = 0
    @State private var selectedAppID: String?
    @State private var rows: [AdLockRow] = []
    @State private var containerReachable = false
    @State private var channelFailureText: String?
    @State private var hasChecked = false
    @State private var isWorking = false
    @State private var pendingLockAll = false
    @State private var pendingSingleLock: AdLockRow?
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
                    Label(L("The legacy container channel is blocked on this iOS version."),
                          systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(VersionSentinel.supportedRangeDescription(for: sentinel))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let guidance = VersionSentinel.guidance(for: sentinel) {
                        Text(guidance).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(L("This page probes the token and helper channel on the device instead of refusing up front. Choose an app and run the check: if that channel reaches the container, locking works here; if it cannot, the result names the real reason."))
                        .font(.subheadline).foregroundStyle(.secondary)
                } header: {
                    Text(L("Access channel on this iOS version"))
                }
            }
            Section {
                NavigationLink {
                    AdLockScanAllView()
                } label: {
                    Label(L("Scan all apps & lock in one go"), systemImage: "checklist")
                }
                Text(L("One scan across every installed app — path table, generic names and the feature sniffer — with evidence and confidence on every row, one cross-app lock run, and a registry with one-tap restore-all."))
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(L("Across all apps"))
            }
            Section {
                NavigationLink {
                    AdSnifferView()
                } label: {
                    Label(L("Ad SDK Sniffer"), systemImage: "waveform.path.ecg")
                }
                Text(L("Finds splash-ad SDK folders that are not in the path table yet, and manages custom rules (JSON import/export)."))
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text(L("Not in the table?"))
            }
            Section {
                if installedTableApps.isEmpty {
                    // Three different facts used to share
                    // one two-way sentence; they are told
                    // apart now: nothing could be listed at
                    // all / the table apps are genuinely not
                    // installed / a table app is installed
                    // but its container cannot be located.
                    if inventoryCount == 0 {
                        Text(L("No installed apps could be listed on this device at all, so the table apps cannot be checked either. The app inventory channel returned nothing — screenshot this page and send it back."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if unresolvableTableApps > 0 {
                        Text(String(format: L("%d table apps are installed, but their containers could not be located on this device (the container-resolution channel is restricted on this iOS version), so their targets cannot be checked."),
                                    unresolvableTableApps))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(L("None of the apps in the splash-ad table are installed on this device."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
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
                    if unresolvableTableApps > 0 {
                        Text(String(format: L("%d table apps are installed, but their containers could not be located on this device, so they are not listed above."),
                                    unresolvableTableApps))
                            .font(.caption).foregroundStyle(.orange)
                    }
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
                        if let channelFailureText {
                            Text(channelFailureText)
                                .font(.subheadline).foregroundStyle(.orange)
                        }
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
                    Text(containerReachable || !gated ? L("Targets") : L("Unavailable on this device"))
                } footer: {
                    Text(L("Every lock and restore is verified by reading the target back. A failure shows the real reason and changes nothing else."))
                }
            }
        }
        .navigationTitle(L("Splash Ad Cache Lock"))
        .task {
            // Consume any saved sandbox tokens before the
            // inventory and the readability checks run: on the
            // random-bundle tier the consumed read-write
            // extension is what makes other apps' containers
            // directly reachable at all (the same order
            // FunContainers.scan uses). This is also what lets
            // the page work on builds where the lease channel
            // is blocked — the sentinel banner above is
            // information, not a refusal.
            Hotd0g.consumeSavedTokens()
            let wanted = Set(W6SplashAdPathTable.entries.map(\.bundleID))
            let listed = await Task.detached(priority: .userInitiated) {
                let all = W6CrossAppBrowser.installedApps()
                let table = all.filter { wanted.contains($0.bundleID) }
                return (total: all.count, table: table,
                        unresolvable: table.filter { $0.containerURL == nil }.count)
            }.value
            guard !Task.isCancelled else { return }
            inventoryCount = listed.total
            installedTableApps = listed.table.filter { $0.containerURL != nil }
            unresolvableTableApps = listed.unresolvable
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
        .confirmationDialog(L("Lock this target?"),
                            isPresented: Binding(get: { pendingSingleLock != nil },
                                                 set: { if !$0 { pendingSingleLock = nil } }),
                            titleVisibility: .visible) {
            Button(L("Lock"), role: .destructive) {
                if let row = pendingSingleLock { runSingle(row, lock: true) }
                pendingSingleLock = nil
            }
            Button(L("Cancel"), role: .cancel) { pendingSingleLock = nil }
        } message: {
            Text(pendingSingleLock?.entry.relativePath ?? "")
        }
    }

    @ViewBuilder
    private func rowView(_ row: AdLockRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.entry.relativePath).font(.subheadline).lineLimit(2)
            HStack(spacing: 8) {
                if !row.status.exists && !row.status.reachable {
                    // The status query could not reach the target
                    // at all (60000009, F-22): that is "cannot
                    // open", not "not found" — the first check may
                    // well have seen the file a moment ago.
                    Text(L("Cannot open")).font(.caption).foregroundStyle(.secondary)
                } else if !row.status.exists {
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
                    Button(L("Lock")) { pendingSingleLock = row }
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
            var check = W6SplashAdPathTable.check(in: root, bundleID: app.bundleID)
            var probeFailure: String?
            if !check.containerReachable {
                // The direct read and the lease both missed.
                // Probe the hotd0g channel for real — consume
                // the saved tokens and ask for the grant — then
                // check again under whatever access resulted.
                // This is the runtime measurement the sentinel
                // banner promises: on a lease-blocked build the
                // token/helper channel may still reach the
                // container, and only an actual attempt can
                // tell.
                Hotd0g.consumeSavedTokens()
                do {
                    try Hotd0g.grant(root.path)
                } catch {
                    probeFailure = error.localizedDescription
                }
                let retry = W6SplashAdPathTable.check(in: root, bundleID: app.bundleID)
                if retry.containerReachable {
                    check = retry
                } else if probeFailure == nil {
                    probeFailure = L("The access channel reported a grant, but the container still could not be opened.")
                }
            }
            var built: [AdLockRow] = []
            if check.containerReachable {
                for match in check.matches where match.exists {
                    let status = AdLockEngine.status(containerRoot: root,
                                                     relativePath: match.entry.relativePath)
                    built.append(AdLockRow(entry: match.entry, status: status))
                }
            }
            let reachable = check.containerReachable
            let failure = probeFailure.map {
                FacetAccessTier.failureText(underlying: $0, target: root.path)
            }
            await MainActor.run {
                rows = built
                containerReachable = reachable
                channelFailureText = reachable ? nil : failure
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
