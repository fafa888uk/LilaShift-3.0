// SPDX-License-Identifier: GPL-3.0-only
//
//  AppGroupHub.swift
//  Line I1 / 2-42: the AppGroup hub page — shared-group
//  identification, proxy-client rule export and Safari bookmark
//  snapshot export gathered into one place.
//
//  Organisation follows Erosion-CN v1.0.19's AppGroupHubView
//  (Kianuni, GPL-3.0); every capability behind it is LilaShift's
//  existing parts: AppGroupDiscovery for group identification,
//  the Proxy Rules page for rule generation/injection, and
//  AppGroupBrowser's Safari Bookmarks.db snapshot parser for
//  the bookmark export. The hub itself writes nothing to any
//  shared container. See Licenses/ThirdPartyNotices.txt.

import SwiftUI

struct AppGroupHubView: View {
    @State private var groups: [AppGroupContainer] = []
    @State private var proxyGroups: [AppGroupContainer] = []
    @State private var isScanning = false
    @State private var bookmarks: [SafariBookmarkRecord] = []
    @State private var export: TemporaryExport?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(L("One place for everything shared-container: which App Groups exist on this device, which of them belong to proxy clients, the routing-rule tools, and a read-only export of Safari bookmarks from the shared snapshot."))
                    .font(.subheadline).foregroundStyle(.secondary)
                GlassCard(cornerRadius: GlassTokens.cardRadius) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Shared groups"))
                            .font(.headline)
                        if isScanning {
                            ProgressView(L("Scanning shared containers…"))
                        } else if groups.isEmpty {
                            Text(L("No shared AppGroup containers could be identified on this device."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            ForEach(groups) { group in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(group.clientName ?? group.groupID)
                                            .font(.subheadline)
                                        Text(group.groupID)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if group.clientName != nil {
                                        Text(L("Proxy client"))
                                            .font(.caption)
                                            .padding(.horizontal, 8).padding(.vertical, 2)
                                            .background(.quaternary, in: Capsule())
                                    }
                                }
                                Divider()
                            }
                        }
                        Button(L("Scan Again")) { scan() }
                            .buttonStyle(.plain)
                            .disabled(isScanning)
                    }
                    .padding(GlassTokens.cardPadding)
                }
                GlassCard(cornerRadius: GlassTokens.cardRadius) {
                    VStack(alignment: .leading, spacing: GlassTokens.rowSpacing) {
                        Text(L("Tools"))
                            .font(.headline)
                        NavigationLink { ProxyRulesView() } label: {
                            Label(L("Proxy Rules"), systemImage: "network")
                        }
                        .buttonStyle(.plain)
                        NavigationLink { AppGroupBrowserView() } label: {
                            Label(L("AppGroup Browser"), systemImage: "folder.badge.gearshape")
                        }
                        .buttonStyle(.plain)
                        Text(String(format: L("%d proxy clients detected."), proxyGroups.count))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(GlassTokens.cardPadding)
                }
                GlassCard(cornerRadius: GlassTokens.cardRadius) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Safari bookmarks"))
                            .font(.headline)
                        Text(L("Reads the Safari shared group's Bookmarks.db snapshot and exports the bookmark list as text. Read-only: the database is copied to a snapshot before parsing, never opened in place."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(L("Load bookmarks")) { loadBookmarks() }
                            .buttonStyle(GlassPrimaryButtonStyle())
                        if !bookmarks.isEmpty {
                            Text(String(format: L("%d bookmarks loaded."), bookmarks.count))
                                .font(.caption).foregroundStyle(.secondary)
                            Button(L("Export bookmarks")) { exportBookmarks() }
                                .buttonStyle(GlassPrimaryButtonStyle())
                        }
                    }
                    .padding(GlassTokens.cardPadding)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .background(GlassBackground())
        .navigationTitle(L("AppGroup Hub"))
        .navigationBarTitleDisplayMode(.large)
        .task { scan() }
        .sheet(item: $export) { ShareSheet(export: $0) }
    }

    private func scan() {
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let all = AppGroupDiscovery.scanSharedGroups()
            let proxies = all.filter { $0.clientName != nil }
            await MainActor.run {
                groups = all
                proxyGroups = proxies
                isScanning = false
            }
        }
    }

    private func loadBookmarks() {
        Task.detached(priority: .userInitiated) {
            let all = AppGroupDiscovery.scanSharedGroups()
            let safari = all.first {
                $0.groupID.lowercased() == "group.com.apple.mobilesafari"
                    || $0.groupID.lowercased() == "group.com.apple.safari"
            }
            let loaded: [SafariBookmarkRecord]
            if let safari {
                let dbPath = safari.url
                    .appendingPathComponent("Library/Safari/Bookmarks.db").path
                loaded = SafariBookmarks.read(at: dbPath)
            } else {
                loaded = []
            }
            await MainActor.run {
                bookmarks = loaded
                message = loaded.isEmpty
                    ? L("No Safari bookmarks could be read from the shared snapshot.")
                    : nil
            }
        }
    }

    private func exportBookmarks() {
        do {
            let html = SafariBookmarksExport.html(bookmarks)
            export = try TemporaryExport(data: Data(html.utf8),
                                         name: SafariBookmarksExport.fileName)
        } catch {
            message = error.localizedDescription
        }
    }
}
