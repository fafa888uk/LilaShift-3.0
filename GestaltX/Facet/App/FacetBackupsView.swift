// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetBackupsView.swift
//  Unified center for the in-place system backups of the four
//  transplanted Facet modules (wallet card face, custom icons, app
//  badges, status bar), cropped from Facet v0.2.3 BackupsView —
//  the AI organizer / system tweaks / camera / call-tone sections
//  were not transplanted. Because backups live inside their
//  original /private/var/mobile/Library/... directories, they
//  remain intact and restorable even if the app is deleted and
//  reinstalled.
//
//  LilaShift changes: backup presence is snapshotted on appear /
//  pull-to-refresh instead of being probed from the view body
//  (the upstream computed properties migrate legacy backups and
//  take hotd0g grants as a side effect), and the aggregated alert
//  offers a SpringBoard refresh only when the module that produced
//  the displayed alert asked for one — after an iOS 27 status-bar
//  restore a refresh must never be offered, or SpringBoard writes
//  the cached override back to disk.
//

import SwiftUI

struct FacetBackupsView: View {
    @EnvironmentObject private var module: FacetModuleModel
    @EnvironmentObject private var model: FacetWalletModel
    @EnvironmentObject private var statusBar: StatusBarModel
    @EnvironmentObject private var iconTheme: IconThemeModel
    @EnvironmentObject private var badges: BadgeModel

    /// One-shot snapshot of in-place backup presence, refreshed on
    /// appear, pull-to-refresh, and after an alert is dismissed.
    private struct Snapshot: Equatable {
        var loaded = false
        var iconHasLayoutBackup = false
        var iconBackupDate: Date?
        var iconRecordCount = 0
        var badgeSnapshot: BadgeBackupSnapshot?
        var statusBarHasBackup = false
        var statusBarBackupDate: Date?
    }
    @State private var snapshot = Snapshot()
    @State private var snapshotLoadFailed = false
    /// Backup whose card face is shown full-size (line H).
    @State private var previewEntry: BackupEntry?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private func formatDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        return Self.dateFormatter.string(from: date)
    }

    private var hasAnyBackup: Bool {
        !model.backups.isEmpty
            || snapshot.iconHasLayoutBackup
            || snapshot.badgeSnapshot != nil
            || snapshot.statusBarHasBackup
    }

    var body: some View {
        List {
            if !model.backups.isEmpty {
                Section(L("Wallet Card Face")) {
                    ForEach(model.backups) { entry in
                        BackupRow(
                            entry: entry,
                            dateText: Self.dateFormatter.string(from: entry.createdAt),
                            thumbnail: model.backupThumbnailImage(for: entry),
                            onPreview: { previewEntry = entry },
                            onRestore: {
                                Task { await model.restore(entry) }
                            },
                            onDelete: {
                                model.deleteBackup(entry)
                            }
                        )
                    }
                }
            }

            if snapshot.iconHasLayoutBackup {
                Section(L("Custom App Icons")) {
                    let countText = snapshot.iconRecordCount == 0
                        ? nil
                        : String(format: L("%d apps"), snapshot.iconRecordCount)
                    let sub = [formatDate(snapshot.iconBackupDate), countText]
                        .compactMap { $0 }
                        .joined(separator: " · ")
                    SystemBackupActionRow(
                        title: L("Remove All Custom Icons & Restore Layout"),
                        subtitle: sub.isEmpty ? nil : sub,
                        busy: iconTheme.busy
                    ) {
                        Task { await iconTheme.restoreAll() }
                    }
                }
            }

            if let snap = snapshot.badgeSnapshot {
                Section(L("App Badges")) {
                    let sub = [
                        formatDate(snap.createdAt),
                        String(format: L("%d apps"), snap.badges.count),
                    ].compactMap { $0 }.joined(separator: " · ")
                    SystemBackupActionRow(
                        title: L("Restore backed-up app badges"),
                        subtitle: sub.isEmpty ? nil : sub,
                        busy: badges.busy
                    ) {
                        Task { await badges.restoreBackup() }
                    }
                }
            }

            if snapshot.statusBarHasBackup {
                Section(L("Status Bar")) {
                    SystemBackupActionRow(
                        title: L("Restore original status bar"),
                        subtitle: formatDate(snapshot.statusBarBackupDate),
                        busy: statusBar.busy
                    ) {
                        Task { await statusBar.restoreOriginal() }
                    }
                }
            }

            if snapshotLoadFailed && !snapshot.loaded {
                Section {
                    Label(LilaCopy.localized("备份清单读取失败或超时，下面可能不是最新状态。", "The backup list failed to load or timed out; what follows may be stale."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                    Button {
                        Task { await reloadAllInPlaceBackups() }
                    } label: {
                        Label(LilaCopy.localized("重新载入", "Reload"), systemImage: "arrow.clockwise")
                    }
                }
            }

            if snapshot.loaded && !hasAnyBackup {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(L("No backups yet")).font(.headline)
                        Text(L("All backups are saved in-place inside the target system directories, so they can still be restored after reinstalling LilaShift."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                }
            } else if hasAnyBackup {
                Section {
                    EmptyView()
                }
            }
        }
        .navigationTitle(L("Personalization Backups"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $previewEntry) { entry in
            BackupArtworkPreview(entry: entry, model: model)
        }
        .task {
            await reloadAllInPlaceBackups()
        }
        .refreshable {
            await reloadAllInPlaceBackups()
        }
        .overlay {
            if let active = activeBusyState {
                BusyOverlay(title: active.title, log: active.log)
            }
        }
        .alert(L("LilaShift"), isPresented: Binding(
            get: { activeAlert != nil },
            set: { if !$0 { clearAllAlerts() } }
        )) {
            if activeAlert?.wantsRespring == true {
                Button(L("Refresh SpringBoard")) {
                    clearAllAlerts()
                    module.respring()
                }
                Button(L("Later"), role: .cancel) {
                    clearAllAlerts()
                }
            } else {
                Button(L("OK")) {
                    clearAllAlerts()
                }
            }
        } message: {
            Text(activeAlert?.message ?? "")
        }
    }

    private var activeBusyState: (title: String, log: [String])? {
        if model.busy { return (model.busyTitle, model.log) }
        if iconTheme.busy { return (iconTheme.busyTitle, iconTheme.log) }
        if badges.busy { return (badges.busyTitle, badges.log) }
        if statusBar.busy { return (statusBar.busyTitle, statusBar.log) }
        return nil
    }

    /// The displayed alert and whether ITS owner wants a respring.
    /// Status bar first: its iOS 27 restore alert ("reboot, do not
    /// respring") must not be masked by another module's pending
    /// refresh offer.
    private var activeAlert: (message: String, wantsRespring: Bool)? {
        if let message = statusBar.alertMessage {
            return (message, statusBar.offerRespring)
        }
        if let message = model.alertMessage {
            return (message, false)
        }
        if let message = iconTheme.alertMessage {
            return (message, iconTheme.offerRespring)
        }
        if let message = badges.alertMessage {
            return (message, badges.suggestRespring)
        }
        return nil
    }

    private func clearAllAlerts() {
        model.alertMessage = nil
        iconTheme.alertMessage = nil; iconTheme.offerRespring = false
        badges.alertMessage = nil; badges.suggestRespring = false
        statusBar.alertMessage = nil; statusBar.offerRespring = false
        Task { await reloadAllInPlaceBackups() }
    }

    private func reloadAllInPlaceBackups() async {
        await model.rescan(showSpinner: false)
        await iconTheme.refreshApps()
        // Deadline (60000017): the snapshot read joins the same
        // discipline as the models it aggregates; on timeout the
        // previous snapshot stays on screen.
        if case .success(let snap) = await WorkDeadline.run(
            stage: L("Personalization Backups"), seconds: 30, {
                var snap = Snapshot()
                snap.loaded = true
                snap.iconHasLayoutBackup = IconThemeStore.shared.hasLayoutBackup
                snap.iconBackupDate = IconThemeStore.shared.backupDate
                snap.iconRecordCount = IconThemeStore.shared.loadRecords().count
                snap.badgeSnapshot = BadgeStore.shared.loadBackupSnapshot()
                snap.statusBarHasBackup = StatusBarStore.shared.hasBackup
                snap.statusBarBackupDate = StatusBarStore.shared.backupDate
                return snap
            }) {
            snapshot = snap
            snapshotLoadFailed = false
        } else {
            snapshotLoadFailed = true
        }
    }
}

private struct SystemBackupActionRow: View {
    let title: String
    let subtitle: String?
    let busy: Bool
    let onConfirm: () -> Void
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .facetGlassSurface(cornerRadius: 8)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(L("Restore")) {
                confirm = true
            }
            .font(.footnote.weight(.medium))
            .facetGlassButton()
            .controlSize(.small)
            .disabled(busy)
            .confirmationDialog(title, isPresented: $confirm, titleVisibility: .visible) {
                Button(L("Restore"), action: onConfirm)
                Button(L("Cancel"), role: .cancel) {}
            }
        }
        .padding(.vertical, 2)
    }
}

struct BackupRow: View {
    let entry: BackupEntry
    let dateText: String
    /// Card-face thumbnail decoded from the backup itself
    /// (line H, GAP-A1); nil falls back to the system symbol.
    let thumbnail: UIImage?
    let onPreview: () -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 12) {
            if let thumbnail {
                Button(action: onPreview) {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Preview card face full size"))
            } else {
                Image(systemName: entry.direction == "flash" ? "creditcard" : "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 30, height: 30)
                    .facetGlassSurface(cornerRadius: 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.cardName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text("\(dateText) · " + String(format: L("%d files"), entry.fileCount))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("Restore")) {
                confirm = true
            }
            .font(.footnote.weight(.medium))
            .facetGlassButton()
            .controlSize(.small)
            .confirmationDialog(L("Restore this card?"), isPresented: $confirm, titleVisibility: .visible) {
                Button(L("Restore"), action: onRestore)
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                Text(L("Puts the original pre-write artwork files back."))
            }
        }
        .swipeActions {
            Button(role: .destructive, action: onDelete) {
                Label(L("Delete"), systemImage: "trash")
            }
        }
    }
}

/// Full-size preview of one backup's card face (line H,
/// GAP-A1): loads the backup's own artwork at native size —
/// not the list thumbnail — so the user sees exactly what a
/// restore would put back.
struct BackupArtworkPreview: View {
    let entry: BackupEntry
    @ObservedObject var model: FacetWalletModel
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    ScrollView([.vertical, .horizontal]) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    }
                } else if loaded {
                    ContentUnavailableView(
                        L("No preview available"),
                        systemImage: "photo",
                        description: Text(L("This backup holds no decodable card artwork.")))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(entry.cardName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
        .task {
            image = await model.loadBackupFullArtwork(for: entry)
            loaded = true
        }
    }
}
