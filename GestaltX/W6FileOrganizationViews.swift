// SPDX-License-Identifier: GPL-3.0-only
// Line G1 views — pages for the file-organisation set:
// favorites + recents on the browser's first screen (W-02/
// W-03/W-16), Go to Path (W-01), recursive search (W-14),
// Largest Files (W-15), Recently Deleted + safety backups
// (W-17), and the file/browser settings pages (W-24 / 2-17).
// Views never touch the file system directly; every read and
// write goes through the G1 engines.
import SwiftUI
import UIKit

// MARK: - First-screen favorites + recents (W-02/W-03/W-16)

/// Favorites and recent folders, shown at the top of the file
/// browser home so both are reachable from the first screen.
/// A favorite whose target cannot be resolved (app removed,
/// folder gone) is shown as unavailable instead of silently
/// opening the wrong place.
struct W6FavoritesRecentsSection: View {
    @State private var favorites: [W6Favorite] = []
    @State private var recents: [W6RecentItem] = []
    @State private var apps: [W6CrossAppTarget] = []

    var body: some View {
        Group {
            if !favorites.isEmpty {
                Section {
                    ForEach(favorites) { favorite in
                        if let resolved = W6FavoriteStore.resolve(favorite, apps: apps) {
                            NavigationLink {
                                W6FolderBrowserView(rootURL: URL(fileURLWithPath: resolved, isDirectory: true),
                                                    title: favorite.title)
                            } label: {
                                Label(favorite.title, systemImage: "star.fill")
                            }
                        } else {
                            Label(favorite.title, systemImage: "star.slash")
                                .foregroundStyle(.secondary)
                            Text(L("This favorite's folder could not be found. The app may have been removed."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { W6FavoriteStore.remove(id: favorites[index].id) }
                        favorites = W6FavoriteStore.load()
                    }
                } header: {
                    Text(L("Favorites"))
                }
            }
            if !recents.isEmpty {
                Section {
                    ForEach(recents.prefix(10)) { item in
                        NavigationLink {
                            W6FolderBrowserView(rootURL: URL(fileURLWithPath: item.path, isDirectory: true),
                                                title: (item.path as NSString).lastPathComponent)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text((item.path as NSString).lastPathComponent)
                                Text(item.path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { W6RecentStore.remove(path: recents[index].path) }
                        recents = W6RecentStore.load()
                    }
                } header: {
                    Text(L("Recent folders"))
                }
            }
        }
        .task {
            favorites = W6FavoriteStore.load()
            recents = W6RecentStore.recentDirectories()
            apps = await Task.detached { W6CrossAppBrowser.installedApps() }.value
        }
    }
}

/// A simple folder browser used by favorites/recents jumps:
/// lists one folder through the existing engine, records the
/// visit as a recent, and supports descending into subfolders.
struct W6FolderBrowserView: View {
    let rootURL: URL
    let title: String
    @State private var pathComponents: [String] = []
    @State private var entries: [W6FileEntry] = []

    private var currentURL: URL {
        pathComponents.reduce(rootURL) { $0.appendingPathComponent($1) }
    }

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView(L("This folder is empty."), systemImage: "folder",
                                       description: Text(L("Nothing was found here, or the folder could not be read.")))
            }
            ForEach(entries) { entry in
                Button {
                    if entry.isDirectory {
                        pathComponents.append(entry.name)
                        refresh()
                    }
                } label: {
                    HStack {
                        Image(systemName: entry.isDirectory ? "folder.fill" : "doc").foregroundStyle(.secondary)
                        Text(entry.name).lineLimit(1)
                        Spacer()
                        if entry.isDirectory { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(pathComponents.last ?? title)
        .task {
            W6RecentStore.record(path: rootURL.path, isDirectory: true)
            refresh()
        }
    }

    private func refresh() {
        let root = rootURL
        let relative = pathComponents.joined(separator: "/")
        Task.detached {
            let listed = W6FileBrowser.list(root: root, relativePath: relative)
            await MainActor.run { entries = listed }
        }
    }
}

// MARK: - W-01 Go to Path

struct W6GoToPathView: View {
    @State private var input = ""
    @State private var message: String?
    @State private var destination: URL?

    var body: some View {
        List {
            Section {
                TextField(L("Absolute path"), text: $input)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(L("Paste path from clipboard")) {
                    if let path = W6ClipboardPath.path(fromClipboardText: UIPasteboard.general.string) {
                        input = path
                        go()
                    } else {
                        message = L("The clipboard does not contain a path.")
                    }
                }
                Button(L("Go")) { go() }
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                if let message {
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                }
                if let destination {
                    NavigationLink {
                        W6FolderBrowserView(rootURL: destination,
                                            title: destination.lastPathComponent)
                    } label: {
                        Label(L("Open this folder"), systemImage: "folder")
                    }
                }
            } header: {
                Text(L("Go to Path"))
            } footer: {
                Text(L("Type or paste an absolute path. Folders outside this app are listed through the existing container access; a path that cannot be reached is reported, never faked."))
            }
        }
        .navigationTitle(L("Go to Path"))
    }

    private func go() {
        switch W6GoToPath.resolve(input) {
        case .found(let path, let isDirectory):
            let parts = W6GoToPath.parentAndName(of: path)
            let folder = isDirectory ? path : parts.directory
            destination = URL(fileURLWithPath: folder, isDirectory: true)
            W6RecentStore.record(path: folder, isDirectory: true)
            message = isDirectory ? nil : String(format: L("File found in %@."), parts.directory)
        case .notFound(let path):
            destination = nil
            message = String(format: L("No file or folder was found at %@."), path)
        case .notAbsolute:
            destination = nil
            message = L("Enter an absolute path starting with /.")
        }
    }
}

// MARK: - W-14 Recursive search

struct W6RecursiveSearchView: View {
    let rootURL: URL
    @State private var query = ""
    @State private var result: W6SearchResult?

    var body: some View {
        List {
            Section {
                TextField(L("Search file names in all subfolders"), text: $query)
                    .autocorrectionDisabled()
                Button(L("Search")) { run() }
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let result {
                Section {
                    if result.entries.isEmpty {
                        Text(L("No matching files were found."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(result.entries) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name)
                            Text(entry.id).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    if result.truncated {
                        Text(L("The search stopped at its limit; results are partial."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(L("Search Inside Folders"))
    }

    private func run() {
        let root = rootURL
        let needle = query
        Task.detached {
            let found = W6RecursiveSearch.search(in: root, query: needle)
            await MainActor.run { result = found }
        }
    }
}

// MARK: - W-15 Largest Files

struct W6LargestFilesView: View {
    let rootURL: URL
    @State private var result: W6SearchResult?

    var body: some View {
        List {
            if let result {
                if result.entries.isEmpty {
                    ContentUnavailableView(L("No files found"), systemImage: "doc",
                                           description: Text(L("Nothing measurable was found here, or the folder could not be read.")))
                }
                ForEach(result.entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).lineLimit(1)
                            Text(entry.id).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer()
                        Text(W6Format.bytes(entry.byteCount)).font(.subheadline)
                    }
                }
                if result.truncated {
                    Text(L("Only the largest 100 files are shown."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(L("Largest Files"))
        .task {
            let root = rootURL
            result = await Task.detached { W6LargestFiles.largest(in: root) }.value
        }
    }
}

// MARK: - W-17 Recently Deleted + safety backups

struct W6RecentlyDeletedView: View {
    @State private var items: [W6TrashedItem] = []
    @State private var feedback: String?

    var body: some View {
        List {
            if let feedback {
                Text(feedback).font(.subheadline).foregroundStyle(.secondary)
            }
            if items.isEmpty {
                ContentUnavailableView(L("Recently Deleted is empty"), systemImage: "trash",
                                       description: Text(L("Files you delete in the browser land here first and can be restored.")))
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.headline)
                    Text(item.originalPath).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    Text(String(format: L("%d files · %@ · deleted %@"),
                                item.fileCount, W6Format.bytes(item.byteCount),
                                item.deletedAt.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(L("Restore")) {
                            feedback = W6RecentlyDeleted.restore(item)
                                ? L("Restored to its original location.")
                                : L("The item could not be restored.")
                            items = W6RecentlyDeleted.load()
                        }
                        .buttonStyle(.bordered)
                        Button(L("Delete permanently"), role: .destructive) {
                            feedback = W6RecentlyDeleted.permanentlyDelete(item)
                                ? L("Permanently deleted.")
                                : L("The item could not be deleted.")
                            items = W6RecentlyDeleted.load()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle(L("Recently Deleted"))
        .task { items = W6RecentlyDeleted.load() }
    }
}

struct W6SafetyBackupsView: View {
    @State private var backups: [W6SafetyBackup] = []
    @State private var feedback: String?

    var body: some View {
        List {
            if let feedback {
                Text(feedback).font(.subheadline).foregroundStyle(.secondary)
            }
            if backups.isEmpty {
                ContentUnavailableView(L("No safety backups"), systemImage: "shield",
                                       description: Text(L("Files are copied here before they are overwritten, so the original can be restored.")))
            }
            ForEach(backups) { backup in
                VStack(alignment: .leading, spacing: 4) {
                    Text((backup.originalPath as NSString).lastPathComponent).font(.headline)
                    Text(backup.originalPath).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    Button(L("Restore original")) {
                        feedback = W6SafetyVault.restore(backup)
                            ? L("The original was restored.")
                            : L("The backup could not be restored.")
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle(L("Safety Backups"))
        .task { backups = W6SafetyVault.loadBackups() }
    }
}

// MARK: - W-24 + 2-17 Settings pages

struct W6FileSettingsView: View {
    @State private var settings = W6FileSettings.load()
    @State private var browser = W6BrowserSettings.load()
    @AppStorage(FileShortcutGate.readKey) private var fileGateRead = false
    @AppStorage(FileShortcutGate.writeKey) private var fileGateWrite = false
    @State private var newGroupID = ""

    var body: some View {
        List {
            Section {
                Toggle(L("Allow deleting"), isOn: $settings.allowDeleting)
                Toggle(L("Reopen last folder"), isOn: $settings.reopenLastFolder)
                // Removed from this page (full-source audit):
                // "Keep data before restore", "Show item
                // counts" and "Show folder sizes" were stored
                // but read by nothing — switches that change
                // nothing are not settings. Their stored
                // fields remain in W6FileSettings for data
                // compatibility only.
            } header: {
                Text(L("File settings"))
            } footer: {
                Text(L("Deleting always moves items to Recently Deleted first; permanent deletion only happens there, on request."))
            }
            Section {
                // One gate store only: these bind the same
                // FileShortcutGate keys the Shortcuts Actions
                // page shows (previously a second, disconnected
                // pair lived in W6FileSettings and governed
                // nothing). File actions are not provided yet,
                // so the gates are shown disabled, as there.
                Toggle(L("Shortcuts can read files"), isOn: $fileGateRead)
                    .disabled(true)
                Toggle(L("Shortcuts can write files"), isOn: $fileGateWrite)
                    .disabled(true)
            } header: {
                Text(L("Shortcuts access"))
            } footer: {
                Text(L("Not provided yet: shortcut file actions are reserved; the gates take effect when they land."))
            }
            Section {
                Toggle(L("Show inode"), isOn: $browser.showInode)
                // "List style" and "Font size" removed with
                // the same audit: stored, presented, and read
                // by nothing.
            } header: {
                Text(L("Browser settings"))
            }
            Section {
                TextField(L("Group identifier, e.g. group.com.example.app"), text: $newGroupID)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(L("Add system group")) {
                    let id = newGroupID.trimmingCharacters(in: .whitespaces)
                    if !id.isEmpty, !settings.customGroupIDs.contains(id) {
                        settings.customGroupIDs.append(id)
                        persist()
                    }
                    newGroupID = ""
                }
                ForEach(settings.customGroupIDs, id: \.self) { groupID in
                    Text(groupID).font(.caption)
                }
                .onDelete { offsets in
                    settings.customGroupIDs.remove(atOffsets: offsets)
                    persist()
                }
            } header: {
                Text(L("System groups"))
            } footer: {
                Text(L("Added groups appear in the browser's locations when the system resolves them."))
            }
        }
        .navigationTitle(L("File Settings"))
        .onChange(of: settings) { _, _ in persist() }
        .onChange(of: browser) { _, _ in persist() }
    }

    private func persist() {
        settings.save()
        browser.save()
    }
}
