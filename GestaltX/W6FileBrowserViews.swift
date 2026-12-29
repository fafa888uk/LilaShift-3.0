// SPDX-License-Identifier: GPL-3.0-only
// W6 file browser views (LilaShift 5.0.0 Wave 1, W6) — SwiftUI for
// the W6 engine (`W6FileBrowser.swift`). Views never touch the
// file system: every path, listing, measurement and copy comes
// from the engine. Cross-app pages are read-only, and no page
// offers any cleanup: the batch bar shares and packs only, and
// the cache page only measures. Batch delete and any cross-app
// cleanup are deliberately not in this workflow.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Entry page

/// The W6 entry page: one row per feature, each opening its own
/// page. The coordinator wires this page into the app; the
/// registration metadata lives in `W6Registration`.
struct W6FileBrowserHomeView: View {
    let osBuild: String?

    var body: some View {
        List {
            Section {
                NavigationLink {
                    W6FileBrowserView()
                } label: {
                    W6HomeRow(
                        title: L("File Browser"),
                        detail: L("Browse, multi-select and import folders."))
                }
                NavigationLink {
                    W6CrossAppBrowserView(osBuild: osBuild)
                } label: {
                    W6HomeRow(
                        title: L("Cross-App File Browser"),
                        detail: L("Read-only browsing of other apps' containers."))
                }
                NavigationLink {
                    W6SplashAdPathsView(osBuild: osBuild)
                } label: {
                    W6HomeRow(
                        title: L("Splash Ad Cache Paths"),
                        detail: L("Known splash-ad paths for 23 apps, pending verification."))
                }
                NavigationLink {
                    W6CrossAppCacheView(osBuild: osBuild)
                } label: {
                    W6HomeRow(
                        title: L("Cross-App Cache Usage"),
                        detail: L("Read-only cache statistics per app. No cleanup here."))
                }
                NavigationLink {
                    PathleakContainerScanView()
                } label: {
                    W6HomeRow(
                        title: L("Container Fallback Scan"),
                        detail: L("Scan fallback containers"))
                }
                NavigationLink {
                    FolderAnalysisView()
                } label: {
                    W6HomeRow(
                        title: L("Folder Analysis"),
                        detail: L("Top 100 largest files"))
                }
            } header: {
                Text(L("File Browser"))
            } footer: {
                Text(L("Cross-app access works through iOS 27.3 beta 1. It is blocked from iOS 27.3 beta 2 on."))
            }
        }
        .navigationTitle(L("File Browser"))
    }
}

private struct W6HomeRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - File browser (features 1 + 2)

/// The file browser: directory listing, multi-select with a
/// bottom batch bar (share, pack as ZIP), and file/folder import.
/// Import writes only into the directory currently shown, which
/// is always the app's own container or a directory the user
/// picked — never into another app's container.
struct W6FileBrowserView: View {
    @State private var roots: [W6BrowserRoot] = []
    @State private var selectedRootID: String?
    @State private var pathComponents: [String] = []
    @State private var entries: [W6FileEntry] = []
    @State private var selection = W6FileSelection()
    @State private var selecting = false
    @State private var showFileImport = false
    @State private var showFolderImport = false
    @State private var importResult: W6ImportResult?
    @State private var importError: String?
    @State private var shareURLs: [URL] = []
    @State private var viewerEntry: W6FileEntry?
    @State private var infoEntry: W6FileEntry?
    @State private var archiveError: String?
    @State private var isWorking = false
    /// Bumped by every roots/listing request: a slower earlier
    /// listing of the same folder must not overwrite a newer one.
    @State private var listingGeneration = 0

    private var selectedRoot: W6BrowserRoot? {
        roots.first { $0.id == selectedRootID } ?? roots.first
    }

    private var relativePath: String {
        pathComponents.joined(separator: "/")
    }

    private var currentDirectory: URL? {
        guard let root = selectedRoot else { return nil }
        return relativePath.isEmpty
            ? root.url
            : root.url.appendingPathComponent(relativePath)
    }

    private var summary: W6BatchSummary {
        selection.summary(for: entries)
    }

    var body: some View {
        VStack(spacing: 0) {
            if roots.isEmpty {
                ContentUnavailableView(
                    L("No browsable folders"),
                    systemImage: "folder",
                    description: Text(L("The app container could not be opened.")))
            } else {
                Picker(L("Location"), selection: $selectedRootID) {
                    ForEach(roots) { root in
                        Text(root.title).tag(Optional(root.id))
                    }
                }
                .pickerStyle(.menu)
                .padding(.horizontal, GlassTokens.pageMargin)
                .onChange(of: selectedRootID) { _, _ in
                    pathComponents = []
                    selection.deselectAll()
                    refresh()
                }
                List {
                    if entries.isEmpty {
                        ContentUnavailableView(
                            L("This folder is empty."),
                            systemImage: "folder",
                            description: Text(L("Nothing was found here, or the folder could not be read.")))
                    }
                    ForEach(entries) { entry in
                        W6EntryRow(
                            entry: entry, selecting: selecting,
                            selected: selection.contains(entry),
                            onToggle: { selection.toggle(entry) },
                            onOpen: {
                                if entry.isDirectory {
                                    pathComponents.append(entry.name)
                                    selection.deselectAll()
                                    refresh()
                                } else {
                                    viewerEntry = entry
                                }
                            },
                            onInfo: { infoEntry = entry })
                    }
                }
                .refreshable { refresh() }
            }
            if selecting {
                W6BatchBar(
                    summary: summary,
                    onSelectAll: { selection.selectAll(in: entries) },
                    onDeselectAll: { selection.deselectAll() },
                    onInvert: { selection.invert(in: entries) },
                    onShare: { shareURLs = selection.selected(in: entries).map(\.url) },
                    onPack: packSelection)
            }
        }
        .navigationTitle(pathComponents.last ?? selectedRoot?.title ?? L("File Browser"))
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button(selecting ? L("Done") : L("Select…")) { selecting.toggle() }
                    Button(L("Import Files…")) { showFileImport = true }
                    Button(L("Import Folder…")) { showFolderImport = true }
                    if !pathComponents.isEmpty {
                        Button(L("Up One Level")) {
                            pathComponents.removeLast()
                            selection.deselectAll()
                            refresh()
                        }
                    }
                } label: {
                    Label(L("Actions"), systemImage: "ellipsis.circle")
                }
            }
        }
        .task { loadRoots() }
        .fileImporter(
            isPresented: $showFileImport,
            allowedContentTypes: [UTType.item],
            allowsMultipleSelection: true
        ) { result in importPickedFiles(result) }
        .fileImporter(
            isPresented: $showFolderImport,
            allowedContentTypes: [UTType.folder],
            allowsMultipleSelection: false
        ) { result in importPickedFolder(result) }
        .sheet(isPresented: Binding(
            get: { !shareURLs.isEmpty },
            set: { if !$0 { shareURLs = [] } }
        )) {
            W6ShareSheet(urls: shareURLs)
        }
        .sheet(item: $viewerEntry) { entry in
            NavigationStack {
                W6FileViewerHubView(entry: entry)
            }
        }
        .sheet(item: $infoEntry) { entry in
            NavigationStack {
                W6FileInfoView(url: entry.url)
            }
        }
        .alert(
            L("Import finished"),
            isPresented: Binding(
                get: { importResult != nil },
                set: { if !$0 { importResult = nil } }
            ),
            presenting: importResult
        ) { _ in
            Button(L("OK"), role: .cancel) {}
        } message: { result in
            Text(W6ImportReportText.text(for: result))
        }
        .alert(
            LilaCopy.localized("导入未执行", "Import not run"),
            isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            ),
            presenting: importError
        ) { _ in
            Button(L("OK"), role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .alert(
            L("Could not pack the selection"),
            isPresented: Binding(
                get: { archiveError != nil },
                set: { if !$0 { archiveError = nil } }
            ),
            presenting: archiveError
        ) { _ in
            Button(L("OK"), role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .overlay {
            if isWorking {
                ProgressView().padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: GlassTokens.smallRadius))
            }
        }
    }

    private func loadRoots() {
        // Stage 6, TASKBOOK §7.1: `roots()` scans the shared app
        // groups, and `list()` stats every entry in the folder —
        // both used to run synchronously on the main thread. They
        // now run in detached tasks; only the state assignment
        // stays on the main actor.
        listingGeneration += 1
        let generation = listingGeneration
        Task.detached(priority: .userInitiated) {
            let loaded = W6FileBrowser.roots()
            await MainActor.run {
                guard generation == listingGeneration else { return }
                roots = loaded
                selectedRootID = loaded.first?.id
                refresh()
            }
        }
    }

    private func refresh() {
        guard let root = selectedRoot else {
            entries = []
            return
        }
        // Stage 6, TASKBOOK §7.1: the listing stats every entry
        // (one attributesOfItem per file) — it used to run
        // synchronously on the main thread. It now runs in a
        // detached task; a listing that arrives after the user has
        // navigated elsewhere is dropped, so a stale folder never
        // overwrites the current one.
        let rootURL = root.url
        let path = relativePath
        listingGeneration += 1
        let generation = listingGeneration
        Task.detached(priority: .userInitiated) {
            let listed = W6FileBrowser.list(root: rootURL, relativePath: path)
            await MainActor.run {
                guard generation == listingGeneration,
                      selectedRoot?.url == rootURL, relativePath == path else { return }
                entries = listed
                selection.prune(to: listed)
            }
        }
    }

    private func packSelection() {
        let chosen = selection.selected(in: entries)
        guard !chosen.isEmpty else { return }
        isWorking = true
        Task.detached {
            do {
                let url = try W6BatchArchive.archive(
                    entries: chosen, to: W6FileBrowser.temporaryExportDirectory())
                await MainActor.run {
                    isWorking = false
                    shareURLs = [url]
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    archiveError = error.localizedDescription
                }
            }
        }
    }

    private func importPickedFiles(_ result: Result<[URL], Error>) {
        let urls: [URL]
        switch result {
        case .failure(let error):
            if let message = PickedFileFeedback.failureMessage(
                error, chineseAction: "选择要导入的文件", englishAction: "Picking files to import") {
                importError = message
            }
            return
        case .success(let picked):
            urls = picked
        }
        guard !urls.isEmpty else {
            importError = PickedFileFeedback.singleSelectionMessage(
                count: 0, chineseAction: "导入文件", englishAction: "File import")
            return
        }
        guard !isWorking else {
            importError = LilaCopy.localized(
                "上一项还在处理中，请等它完成后再导入，本次所选文件未处理。",
                "The previous item is still processing; import after it finishes. The picked files were not processed.")
            return
        }
        guard let destination = currentDirectory else {
            importError = LilaCopy.localized(
                "当前没有可导入到的文件夹，请先打开一个文件夹再导入；本次未处理任何文件。",
                "No destination folder is open; open a folder first. Nothing was imported.")
            return
        }
        // Pre-flight every pick: unreadable / iCloud-pending /
        // folder picks and same-name multi-selection conflicts
        // are reported per item instead of silently skipped or
        // overwriting each other; the rest still import.
        var preflightFailures: [W6ImportFailure] = []
        var accepted: [URL] = []
        var nameCounts: [String: Int] = [:]
        for url in urls { nameCounts[url.lastPathComponent, default: 0] += 1 }
        for url in urls {
            if (nameCounts[url.lastPathComponent] ?? 0) > 1 {
                preflightFailures.append(W6ImportFailure(
                    path: url.lastPathComponent,
                    reason: LilaCopy.localized(
                        "多选中有同名文件，为避免互相覆盖已跳过，请改名或分开导入",
                        "same name picked more than once; skipped to avoid overwriting — rename or import separately")))
            } else if let message = PickedFileFeedback.validate(
                url, chineseAction: "导入文件", englishAction: "File import",
                allowsEmpty: true) {
                preflightFailures.append(W6ImportFailure(
                    path: url.lastPathComponent, reason: message))
            } else {
                accepted.append(url)
            }
        }
        isWorking = true
        Task.detached {
            var combined = W6ImportResult(copied: [], skipped: [], failed: preflightFailures,
                                          copiedBytes: 0, copiedFiles: 0)
            for url in accepted {
                let opened = url.startAccessingSecurityScopedResource()
                defer { if opened { url.stopAccessingSecurityScopedResource() } }
                let single = W6FolderImport.copyFile(source: url, into: destination)
                combined = W6ImportResult(
                    copied: combined.copied + single.copied,
                    skipped: combined.skipped + single.skipped,
                    failed: combined.failed + single.failed,
                    copiedBytes: combined.copiedBytes + single.copiedBytes,
                    copiedFiles: combined.copiedFiles + single.copiedFiles)
            }
            let finalResult = combined
            await MainActor.run {
                isWorking = false
                importResult = finalResult
                refresh()
            }
        }
    }

    private func importPickedFolder(_ result: Result<[URL], Error>) {
        let url: URL
        switch result {
        case .failure(let error):
            if let message = PickedFileFeedback.failureMessage(
                error, chineseAction: "选择要导入的文件夹", englishAction: "Picking a folder to import") {
                importError = message
            }
            return
        case .success(let urls):
            if let message = PickedFileFeedback.singleSelectionMessage(
                count: urls.count, chineseAction: "导入文件夹", englishAction: "Folder import") {
                importError = message
                return
            }
            if let message = PickedFileFeedback.validate(
                urls[0], chineseAction: "导入文件夹", englishAction: "Folder import",
                expectsDirectory: true) {
                importError = message
                return
            }
            url = urls[0]
        }
        guard !isWorking else {
            importError = LilaCopy.localized(
                "上一项还在处理中，请等它完成后再导入，本次所选文件夹未处理。",
                "The previous item is still processing; import after it finishes. The picked folder was not processed.")
            return
        }
        guard let destination = currentDirectory else {
            importError = LilaCopy.localized(
                "当前没有可导入到的文件夹，请先打开一个文件夹再导入；本次未处理任何文件。",
                "No destination folder is open; open a folder first. Nothing was imported.")
            return
        }
        isWorking = true
        Task.detached {
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            let outcome = W6FolderImport.copyFolder(source: url, into: destination)
            await MainActor.run {
                isWorking = false
                importResult = outcome
                refresh()
            }
        }
    }
}

private struct W6EntryRow: View {
    let entry: W6FileEntry
    let selecting: Bool
    let selected: Bool
    let onToggle: () -> Void
    let onOpen: () -> Void
    let onInfo: () -> Void

    var body: some View {
        Button {
            if selecting { onToggle() } else { onOpen() }
        } label: {
            HStack {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.gestaltAccent : .secondary)
                }
                Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).lineLimit(1)
                    if !entry.isDirectory {
                        Text(W6Format.bytes(entry.byteCount))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if entry.isDirectory {
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !entry.isDirectory {
                Button(L("Open As…")) { onOpen() }
            }
            Button(L("Get Info")) { onInfo() }
        }
    }
}

private struct W6BatchBar: View {
    let summary: W6BatchSummary
    let onSelectAll: () -> Void
    let onDeselectAll: () -> Void
    let onInvert: () -> Void
    let onShare: () -> Void
    let onPack: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text(W6BatchBarText.summary(summary))
                .font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button(L("Select All"), action: onSelectAll)
                Button(L("Deselect All"), action: onDeselectAll)
                Button(L("Invert"), action: onInvert)
            }
            .font(.subheadline)
            HStack(spacing: 12) {
                Button(L("Share"), action: onShare)
                    .buttonStyle(.bordered)
                    .disabled(summary.count == 0)
                Button(L("Pack as ZIP"), action: onPack)
                    .buttonStyle(.borderedProminent)
                    .disabled(summary.count == 0)
            }
            Text(L("Batch delete is not in this workflow."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, GlassTokens.pageMargin)
        .background(.thinMaterial)
    }
}

private enum W6BatchBarText {
    static func summary(_ summary: W6BatchSummary) -> String {
        if summary.count == 0 {
            return L("Nothing selected.")
        }
        return String(format: L("%d selected (%d files, %@)"),
                      summary.count, summary.fileCount, W6Format.bytes(summary.fileBytes))
    }
}

private enum W6ImportReportText {
    static func text(for result: W6ImportResult) -> String {
        var parts: [String] = []
        parts.append(String(format: L("Copied %d files (%@)."),
                            result.copiedFiles, W6Format.bytes(result.copiedBytes)))
        if !result.skipped.isEmpty {
            parts.append(String(format: L("Skipped %d items."), result.skipped.count))
        }
        if !result.failed.isEmpty {
            parts.append(String(format: L("Failed: %d items."), result.failed.count))
            for failure in result.failed.prefix(3) {
                parts.append(failure.path + ": " + failure.reason)
            }
        }
        return parts.joined(separator: "\n")
    }
}

private struct W6ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Cross-app browser (feature 4)

/// Read-only cross-app browsing. The sentinel banner is shown
/// first: on a blocked or unknown build the list is replaced by
/// the version guidance, never by an empty list that looks like
/// "this app has no files".
struct W6CrossAppBrowserView: View {
    let osBuild: String?

    @State private var apps: [W6CrossAppTarget] = []
    @State private var loaded = false

    private var sentinel: VersionSentinelState {
        W6CrossAppBrowser.sentinelState(osBuild: osBuild)
    }

    var body: some View {
        List {
            W6SentinelBanner(state: sentinel)
            if apps.isEmpty {
                ContentUnavailableView(
                    L("No apps found"),
                    systemImage: "app.dashed",
                    description: Text(L("No installed apps could be listed on this device.")))
            }
            ForEach(apps) { app in
                NavigationLink {
                    W6CrossAppFolderView(app: app, osBuild: osBuild)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.headline)
                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                        Text(app.containerPath ?? L("Container not located"))
                            .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    .padding(.vertical, 4)
                }
                .disabled(sentinel != .supported)
            }
        }
        .navigationTitle(L("Cross-App File Browser"))
        .task {
            if !loaded {
                // Stage 6, TASKBOOK §7.1: installedApps() reads the
                // LaunchServices database — it used to run on the
                // main thread inside .task.
                let listed = await Task.detached(priority: .userInitiated) {
                    W6CrossAppBrowser.installedApps()
                }.value
                guard !Task.isCancelled else { return }
                apps = listed
                loaded = true
            }
        }
    }
}

private struct W6CrossAppFolderView: View {
    let app: W6CrossAppTarget
    let osBuild: String?

    @State private var pathComponents: [String] = []
    @State private var listing: W6CrossAppListing?
    @State private var addedNote: String?

    private var relativePath: String {
        pathComponents.joined(separator: "/")
    }

    var body: some View {
        List {
            if let addedNote {
                Section {
                    Text(addedNote).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let listing {
                if !listing.reachable {
                    ContentUnavailableView(
                        L("Cannot open this container"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(listing.note))
                } else if listing.entries.isEmpty {
                    ContentUnavailableView(
                        L("This folder is empty."),
                        systemImage: "folder",
                        description: Text(L("Nothing was found here.")))
                }
                ForEach(listing.entries) { entry in
                    Button {
                        if entry.isDirectory {
                            pathComponents.append(entry.name)
                            refresh()
                        }
                    } label: {
                        HStack {
                            Image(systemName: entry.isDirectory ? "folder.fill" : "doc")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).lineLimit(1)
                                if !entry.isDirectory {
                                    Text(W6Format.bytes(entry.byteCount))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if entry.isDirectory {
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!entry.isDirectory)
                    .contextMenu {
                        if entry.isDirectory {
                            // W-22: long-press any folder to add
                            // it to the cache cleaner, in either
                            // mode. The rule stores the app's
                            // bundle ID + this relative path, so
                            // it follows the app across container
                            // moves.
                            Menu(L("Add to Cache Cleaner")) {
                                Button(L("Always select")) {
                                    addToCacheCleaner(entry: entry, mode: .alwaysSelect)
                                }
                                Button(L("Select by hand")) {
                                    addToCacheCleaner(entry: entry, mode: .selectByHand)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(pathComponents.last ?? app.name)
        .toolbar {
            if !pathComponents.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("Up One Level")) {
                        pathComponents.removeLast()
                        refresh()
                    }
                }
            }
        }
        .task { refresh() }
        .refreshable { refresh() }
    }

    /// W-22 entry point: stores a cache-cleaner rule for this
    /// folder under the app's bundle ID (identity follows the
    /// app, not the current container UUID).
    private func addToCacheCleaner(entry: W6FileEntry, mode: CacheCleanCustomMode) {
        let relative = relativePath.isEmpty
            ? entry.name : relativePath + "/" + entry.name
        CacheCleanCustomRuleStore.add(CacheCleanCustomRule(
            bundleID: app.bundleID, appName: app.name,
            relativePath: relative, mode: mode))
        addedNote = L("Added to the cache cleaner.")
    }

    private func refresh() {
        // Stage 6, TASKBOOK §7.1: the listing stats every entry in
        // the container folder — it used to run synchronously on
        // the main thread. It now runs in a detached task; a
        // listing that arrives after the user has navigated
        // elsewhere is dropped.
        let target = app
        let path = relativePath
        let build = osBuild
        Task.detached(priority: .userInitiated) {
            let result = W6CrossAppBrowser.list(app: target, relativePath: path, osBuild: build)
            await MainActor.run {
                guard relativePath == path else { return }
                listing = result
            }
        }
    }
}

private struct W6SentinelBanner: View {
    let state: VersionSentinelState

    var body: some View {
        Section {
            switch state {
            case .supported:
                Label(
                    String(format: L("Supported through %@."), VersionSentinel.supportedThroughLabel),
                    systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
            case .blocked, .unknownBuild:
                VStack(alignment: .leading, spacing: 6) {
                    Label(L("Cross-app access is unavailable on this iOS version."), systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text(VersionSentinel.supportedRangeDescription(for: state))
                        .font(.subheadline).foregroundStyle(.secondary)
                    // 2-21 split route: cross-app containers are
                    // blocked, the MG line continues — say both.
                    Text(VersionSentinel.splorkRouteDescription(for: state))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let guidance = VersionSentinel.guidance(for: state) {
                        Text(guidance).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Splash-ad paths (feature 3)

/// The splash-ad path table, grouped by app, with each path's
/// verification state. A "核对" section checks the table against
/// a real installed app container when one is available — but
/// every path stays "待核实" until a maintainer confirms it on
/// a real device. This page never locks, clears or edits
/// anything: recognition only.
struct W6SplashAdPathsView: View {
    let osBuild: String?

    @State private var checkedAppID: String?
    @State private var matches: [W6SplashAdMatch] = []
    @State private var genericMatches: [W6SplashAdMatch] = []
    @State private var checkedContainerReachable = false
    @State private var isChecking = false
    /// The installed table apps, loaded once on appear (stage 6,
    /// TASKBOOK §7.1): the old computed property ran
    /// `installedApps()` — a LaunchServices database read — on
    /// every body evaluation. All bundle IDs in the table, not
    /// just `apps`: an app with two bundle IDs (携程旅行:
    /// ctrip.com / ctrip.wireless) must still be recognised when
    /// only the second one is installed.
    @State private var installedTableApps: [W6CrossAppTarget] = []
    @State private var inventoryCount = 0
    @State private var unresolvableTableApps = 0

    private var tableApps: [(bundleID: String, appName: String)] {
        W6SplashAdPathTable.apps
    }

    var body: some View {
        List {
            Section {
                Text(W6SplashAdPathTable.tableVersion)
                    .font(.caption).foregroundStyle(.secondary)
                Text(L("Paths change with app versions. Every path below is pending verification until it is confirmed on a real device. This page only recognises paths; it never locks or clears anything."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: {
                Text(L("About this table"))
            }
            ForEach(tableApps, id: \.bundleID) { app in
                Section(app.appName) {
                    ForEach(W6SplashAdPathTable.entries(for: app.bundleID), id: \.relativePath) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.relativePath).font(.subheadline).lineLimit(2)
                            HStack {
                                Text(entry.verification.title)
                                    .font(.caption)
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                                Text(entry.source).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            Section {
                if installedTableApps.isEmpty {
                    // Same three-way split as AdLockView: nothing
                    // listable at all / table apps genuinely not
                    // installed / installed but container not
                    // locatable — one sentence used to blur all
                    // three.
                    if inventoryCount == 0 {
                        Text(L("No installed apps could be listed on this device at all, so the table apps cannot be checked either. The app inventory channel returned nothing — screenshot this page and send it back."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if unresolvableTableApps > 0 {
                        Text(String(format: L("%d table apps are installed, but their containers could not be located on this device (the container-resolution channel is restricted on this iOS version), so their paths cannot be checked."),
                                    unresolvableTableApps))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(L("None of the apps in the splash-ad table are installed on this device."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    Picker(L("Check against app"), selection: $checkedAppID) {
                        Text(L("Choose an app")).tag(String?(nil))
                        ForEach(installedTableApps) { app in
                            Text(app.name).tag(Optional(app.bundleID))
                        }
                    }
                    .pickerStyle(.menu)
                    Button(L("Check paths in this app's container")) {
                        checkSelectedApp()
                    }
                    .disabled(checkedAppID == nil || isChecking)
                    if isChecking {
                        ProgressView()
                    }
                    if checkedAppID != nil {
                        if !checkedContainerReachable {
                            Text(L("The app container could not be opened on this device."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else if matches.isEmpty && genericMatches.isEmpty {
                            Text(L("No table paths were found in this container. The app may have moved them in a newer version."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        ForEach(matches, id: \.entry.relativePath) { match in
                            W6SplashMatchRow(match: match)
                        }
                        if !genericMatches.isEmpty {
                            Text(L("Generic ad SDK hints in this container:"))
                                .font(.subheadline).foregroundStyle(.secondary)
                            ForEach(genericMatches, id: \.entry.relativePath) { match in
                                W6SplashMatchRow(match: match)
                            }
                        }
                    }
                }
            } header: {
                Text(L("Check against a real container"))
            } footer: {
                Text(L("A found path is still pending verification until a maintainer confirms the app version on a real device."))
            }
        }
        .navigationTitle(L("Splash Ad Cache Paths"))
        .task {
            // Stage 6, TASKBOOK §7.1: see `installedTableApps` —
            // the LaunchServices read runs once, off the main
            // thread, instead of on every body evaluation.
            let wanted = Set(W6SplashAdPathTable.entries.map(\.bundleID))
            let listed = await Task.detached(priority: .userInitiated) {
                let all = W6CrossAppBrowser.installedApps()
                let table = all.filter { wanted.contains($0.bundleID) }
                return (total: all.count, table: table,
                        unresolvable: table.filter { $0.containerURL == nil }.count)
            }.value
            guard !Task.isCancelled else { return }
            inventoryCount = listed.total
            installedTableApps = listed.table
            unresolvableTableApps = listed.unresolvable
        }
    }

    private func checkSelectedApp() {
        guard let bundleID = checkedAppID,
              let app = installedTableApps.first(where: { $0.bundleID == bundleID }),
              let container = app.containerURL else {
            matches = []
            genericMatches = []
            checkedContainerReachable = false
            return
        }
        let sentinel = W6CrossAppBrowser.sentinelState(osBuild: osBuild)
        guard sentinel == .supported else {
            matches = []
            genericMatches = []
            checkedContainerReachable = false
            return
        }
        // Stage 6, TASKBOOK §7.1: the container walk (grant +
        // per-path checks) used to run synchronously on the main
        // thread on tap. It now runs in a detached task; the button
        // shows a spinner meanwhile, and a check that arrives after
        // the selection changed is dropped.
        isChecking = true
        Task.detached(priority: .userInitiated) {
            let check = W6SplashAdPathTable.check(in: container, bundleID: bundleID)
            await MainActor.run {
                isChecking = false
                guard checkedAppID == bundleID else { return }
                matches = check.matches
                genericMatches = check.genericMatches
                checkedContainerReachable = check.containerReachable
            }
        }
    }
}

private struct W6SplashMatchRow: View {
    let match: W6SplashAdMatch

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(match.entry.relativePath).font(.subheadline).lineLimit(2)
            HStack {
                Text(match.exists ? L("Found") : L("Not found"))
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                if match.exists {
                    Text(W6Format.bytes(match.byteCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(match.entry.verification.title)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Cross-app cache statistics (feature 5)

/// Read-only per-app cache statistics. The page measures on
/// demand and shows what was actually measured; an unreachable
/// container is shown as unreachable, never as zero cache. There
/// is no clear button on this page, by design: cleanup lives on
/// the cache-clean page, with per-app confirmation.
///
/// Scanning is batched with a per-app deadline (same pattern as
/// the cache-clean page): partial results appear after every
/// batch, an app whose measurement blocks past the deadline is
/// skipped and counted, and the scan can be stopped without
/// losing what was measured. The previous implementation ran a
/// single unbounded measureAll over every app and published only
/// at the very end — one blocked container stalled the whole
/// page forever on device.
struct W6CrossAppCacheView: View {
    let osBuild: String?

    @State private var stats: [W6AppCacheStat] = []
    @State private var measuredAt: Date?
    @State private var isMeasuring = false
    /// Batched-scan progress: partial results are published after
    /// every batch, so a slow container can never leave the page
    /// spinning with nothing to show (the pre-batch version ran
    /// one unbounded measureAll over every app and only reported
    /// when ALL of them finished — on device it never did).
    @State private var scannedCount = 0
    @State private var totalCount = 0
    @State private var timedOutCount = 0
    @State private var scanStopped = false
    @State private var scanGeneration = 0

    /// Apps measured per batch (same pattern as the cache-clean
    /// page's batched scan).
    private static let batchSize = 10
    /// Hard deadline per app: a container whose lease or walk
    /// blocks past this is skipped and counted, never waited on.
    private static let perAppTimeout: TimeInterval = 8

    private var sentinel: VersionSentinelState {
        W6CrossAppBrowser.sentinelState(osBuild: osBuild)
    }

    private var measuredTotal: Int64 {
        stats.filter(\.reachable).reduce(0) { $0 + $1.totalBytes }
    }

    var body: some View {
        List {
            W6SentinelBanner(state: sentinel)
            Section {
                if isMeasuring {
                    HStack {
                        ProgressView()
                        Text(String(format: L("Scanning %d of %d apps…"), scannedCount, totalCount))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Stop")) { stopMeasure() }
                    }
                } else {
                    Button {
                        measure()
                    } label: {
                        Text(L("Measure now")).frame(maxWidth: .infinity)
                    }
                    .disabled(sentinel != .supported)
                }
                if scannedCount > 0 || measuredAt != nil {
                    Text(String(format: L("Scanned %d of %d apps."), scannedCount, totalCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if timedOutCount > 0 {
                    Text(String(format: L("%d app(s) timed out and were skipped — results are partial."), timedOutCount))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if scanStopped {
                    Text(L("Scan stopped. Showing partial results."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let measuredAt {
                    Text(String(format: L("Measured at %@."), measuredAt.formatted(date: .abbreviated, time: .shortened)))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(String(format: L("Measured total: %@."), W6Format.bytes(measuredTotal)))
                        .font(.subheadline)
                }
                Text(L("Statistics only. This page never deletes anything."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: {
                Text(L("Cache usage by app"))
            }
            if !stats.isEmpty {
                Section {
                    ForEach(stats, id: \.bundleID) { stat in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(stat.appName).font(.headline)
                                Spacer()
                                Text(W6Format.bytes(stat.totalBytes)).font(.headline)
                            }
                            Text(stat.bundleID).font(.caption).foregroundStyle(.secondary)
                            if stat.reachable {
                                Text(String(format: L("Caches %@ (%d files) · Temporary %@ (%d files)."),
                                            W6Format.bytes(stat.cachesBytes), stat.cachesFiles,
                                            W6Format.bytes(stat.tmpBytes), stat.tmpFiles))
                                .font(.caption).foregroundStyle(.secondary)
                                if stat.splashAdPathsChecked > 0 {
                                    Text(String(format: L("Splash-ad paths found: %d of %d (%@)."),
                                                stat.splashAdPathsFound, stat.splashAdPathsChecked,
                                                W6Format.bytes(stat.splashAdBytes)))
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Text(L("Container could not be opened — not measured."))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle(L("Cross-App Cache Usage"))
    }

    private func stopMeasure() {
        // Bumping the generation makes the running scan drop its
        // next batch publish and exit at the next app boundary;
        // whatever partial results are on screen stay on screen.
        scanGeneration += 1
        scanStopped = true
        isMeasuring = false
    }

    private func measure() {
        scanGeneration += 1
        let generation = scanGeneration
        let build = osBuild
        isMeasuring = true
        scanStopped = false
        stats = []
        scannedCount = 0
        totalCount = 0
        timedOutCount = 0
        measuredAt = nil
        Task.detached(priority: .userInitiated) {
            let apps = W6CrossAppBrowser.installedApps()
            await MainActor.run {
                guard generation == scanGeneration else { return }
                totalCount = apps.count
            }
            var collected: [W6AppCacheStat] = []
            var timedOut = 0
            var index = 0
            while index < apps.count {
                let batch = Array(apps[index..<min(index + Self.batchSize, apps.count)])
                for app in batch {
                    // Stop request: bail between apps, keeping
                    // every partial result measured so far.
                    let cancelled = await MainActor.run { generation != scanGeneration }
                    if cancelled { return }
                    if let stat = W6CrossAppCacheStats.measureWithTimeout(
                        app: app, osBuild: build, seconds: Self.perAppTimeout) {
                        collected.append(stat)
                    } else {
                        timedOut += 1
                        collected.append(W6CrossAppCacheStats.unreachableStat(app: app, osBuild: build))
                    }
                }
                index += batch.count
                let snapshot = W6CrossAppCacheStats.sorted(collected)
                let scanned = index
                let skipped = timedOut
                await MainActor.run {
                    guard generation == scanGeneration else { return }
                    stats = snapshot
                    scannedCount = scanned
                    timedOutCount = skipped
                }
            }
            await MainActor.run {
                guard generation == scanGeneration else { return }
                measuredAt = Date()
                isMeasuring = false
            }
        }
    }
}
