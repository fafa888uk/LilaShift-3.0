// SPDX-License-Identifier: GPL-3.0-only
//
//  JunkCleanView.swift
//  照片垃圾清理页面（page.funJunkClean）：扫描列出 → 用户勾选 →
//  二次确认 → 经 PHAssetChangeRequest 删除。
//
//  Nothing on this page deletes by itself: the delete button
//  is disabled until the user has hand-selected at least one
//  item, and tapping it only opens the confirmation dialog.
//  Without photo authorization the page shows a plain-language
//  Chinese explanation and a request button instead of an
//  empty, misleading list.

import SwiftUI

struct JunkCleanView: View {
    @StateObject private var store = JunkCleanStore()
    @State private var confirmsDelete = false

    var body: some View {
        List {
            if !store.canScan {
                Section {
                    Label(L("Photo Library Access Needed"),
                          systemImage: "photo.badge.exclamationmark")
                    Text(L("LilaShift needs photo library access to scan duplicates, screenshots and large videos. Grant access in Settings > Privacy & Security > Photos."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(L("Request Photo Access")) { store.requestAuthorization() }
                } header: {
                    Text(L("Photo Junk Cleaner"))
                }
            } else {
                if store.isLimited {
                    Section {
                        Text(L("Limited photo access: only the photos you allowed are scanned; results may be incomplete."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }

                Section {
                    Button(L("Scan Photos")) { store.scan() }
                        .disabled(store.isScanning || store.isDeleting)
                    if store.isScanning {
                        ProgressView(L("Scanning…"))
                    } else if !store.hasScanned {
                        Text(L("Not scanned yet. Tap Scan Photos to start."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L("Photo Junk Cleaner"))
                }

                if store.hasScanned {
                    duplicateSections
                    screenshotSections
                    largeVideoSection
                    deleteSection
                }
            }
        }
        .onAppear { store.refreshAuthorization() }
        .confirmationDialog(L("Delete selected photos?"),
                            isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button(L("Delete Selected"), role: .destructive) { store.deleteSelected() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Deleted photos go to Recently Deleted in the Photos app and can be recovered there for 30 days. This cannot be undone from LilaShift."))
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var duplicateSections: some View {
        Section {
            if store.groups(for: .duplicates).isEmpty {
                Text(L("No duplicates found."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.groups(for: .duplicates)) { group in
                groupHeader(group)
                ForEach(group.items) { item in itemRow(item) }
            }
        } header: {
            Text(L("Duplicate Photos (Approximate)"))
        } footer: {
            Text(L("Duplicates are an approximate match: same pixel size, same creation time and same file size. Check each item before deleting."))
        }
    }

    @ViewBuilder
    private var screenshotSections: some View {
        Section {
            if store.groups(for: .screenshots).isEmpty {
                Text(L("No screenshots found."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.groups(for: .screenshots)) { group in
                groupHeader(group)
                ForEach(group.items) { item in itemRow(item) }
            }
        } header: {
            Text(L("Screenshots by Day"))
        }
    }

    @ViewBuilder
    private var largeVideoSection: some View {
        Section {
            let groups = store.groups(for: .largeVideos)
            if groups.isEmpty {
                Text(L("No videos found."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(groups) { group in
                ForEach(group.items) { item in itemRow(item) }
            }
        } header: {
            Text(L("Large Videos"))
        }
    }

    @ViewBuilder
    private var deleteSection: some View {
        Section {
            if !store.selection.isEmpty {
                Text(String(format: L("%d selected · %@"),
                            store.selection.count,
                            Self.byteText(store.selectedKnownBytes)))
                    .font(.subheadline).foregroundStyle(.secondary)
                if store.selectedUnknownCount > 0 {
                    Text(String(format: L("%d selected item(s) have an unknown size and are not counted in the total."),
                                store.selectedUnknownCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message = store.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Button(L("Delete Selected"), role: .destructive) { confirmsDelete = true }
                .disabled(store.selection.isEmpty || store.isDeleting || store.isScanning)
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func groupHeader(_ group: JunkCleanGroup) -> some View {
        HStack {
            Text(groupTitle(group)).font(.subheadline).bold()
            Spacer()
            Text(String(format: L("%d items · %@"),
                        group.items.count, Self.byteText(group.knownBytes)))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func groupTitle(_ group: JunkCleanGroup) -> String {
        switch group.category {
        case .duplicates:
            guard let first = group.items.first else { return "" }
            return "\(first.pixelWidth)×\(first.pixelHeight)"
        case .screenshots:
            guard let day = group.day else { return L("Unknown date") }
            return Self.dayFormatter.string(from: day)
        case .largeVideos:
            return L("Large Videos")
        }
    }

    private func itemRow(_ item: JunkCleanItem) -> some View {
        Button {
            store.toggle(item)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: store.isSelected(item)
                        ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(store.isSelected(item) ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(itemDateText(item))
                        .font(.subheadline).foregroundStyle(.primary)
                    Text(itemDetailText(item))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(item.fileSize.map(Self.byteText) ?? L("Unknown size"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func itemDateText(_ item: JunkCleanItem) -> String {
        guard let date = item.creationDate else { return L("Unknown date") }
        return Self.dateFormatter.string(from: date)
    }

    private func itemDetailText(_ item: JunkCleanItem) -> String {
        var parts = ["\(item.pixelWidth)×\(item.pixelHeight)"]
        if item.duration > 0 {
            parts.append(String(format: "%.0f s", item.duration))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Formatting

    static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
}
