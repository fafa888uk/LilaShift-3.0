// SPDX-License-Identifier: GPL-3.0-only
// Camlo library views (LilaShift 5.0.0 Wave 2, W9 Camlo):
// installed lock-screen management and the `.tendies` X-Ray.
//
// Honest scope, stated in both views: the sandbox cannot list
// the system PosterBoard Lock Screens, so "installed" here
// means the wallpaper packs LilaShift itself imported
// (WallpaperLibraryStore). Deleting one only removes the local
// copy; a wallpaper already applied stays applied. The X-Ray
// is read-only: it inspects a package and shares the original
// file unchanged; it never extracts or installs anything.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Installed lock screens

@MainActor
struct CamloInstalledView: View {
    let store: WallpaperLibraryStore

    @State private var entries: [WallpaperLibraryEntry] = []
    @State private var selected: Set<UUID> = []
    @State private var isLoading = false
    @State private var isConfirmingDelete = false
    @State private var status: String?

    init(store: WallpaperLibraryStore = WallpaperLibraryStore(storage: AppDirectories.wallpaperLibraryStorage)) {
        self.store = store
    }

    private var totalBytes: Int {
        entries.reduce(0) { $0 + $1.byteCount }
    }

    var body: some View {
        List {
            Section {
                if entries.isEmpty {
                    Text(L("No imported wallpapers yet."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(entry.name)
                                Text("\(entry.category.title) · \(entry.resolutionText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected.contains(entry.id) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.accent)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selected.contains(entry.id) {
                                selected.remove(entry.id)
                            } else {
                                selected.insert(entry.id)
                            }
                        }
                    }
                }
            } footer: {
                Text(L("Only packs imported into LilaShift are listed here. The system Lock Screen cannot be listed from the sandbox, and deleting here only removes the local copy."))
            }

            Section {
                if isLoading { ProgressView() }
                LabeledContent(L("Total Size")) {
                    Text(ByteCountFormatter.string(
                        fromByteCount: Int64(totalBytes), countStyle: .file))
                }
                Button(role: .destructive) {
                    isConfirmingDelete = true
                } label: {
                    Label(L("Delete Selected"), systemImage: "trash")
                }
                .disabled(selected.isEmpty || isLoading)
                if let status { Text(status).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(L("已导入壁纸管理"))
        .task {
            await reload()
        }
        .confirmationDialog(
            L("Delete the selected wallpapers?"),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(L("Delete"), role: .destructive) {
                Task { await deleteSelected() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This only deletes the imported pack from LilaShift. Applied wallpapers will be kept."))
        }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            entries = try await store.list()
            selected = selected.intersection(entries.map(\.id))
        } catch {
            status = L("The wallpaper library could not be read.")
        }
    }

    private func deleteSelected() async {
        let ids = Array(selected)
        isLoading = true
        defer { isLoading = false }
        var removed = 0
        for id in ids {
            do {
                try await store.delete(id)
                removed += 1
            } catch {
                status = L("Some wallpapers could not be deleted.")
            }
        }
        selected.removeAll()
        await reload()
        if removed > 0, status == nil {
            status = L("Deleted.")
        }
    }
}

// MARK: - `.tendies` X-Ray

@MainActor
struct CamloXRayView: View {
    @State private var isChoosing = false
    @State private var request: CamloFileRequest?
    @State private var report: CamloTendiesReport?
    @State private var exportURL: URL?
    @State private var isWorking = false
    @State private var status: String?

    var body: some View {
        List {
            Section {
                Button { isChoosing = true } label: {
                    Label(L("Choose Package"), systemImage: "doc.badge.plus")
                }
            } footer: {
                Text(L("Read-only: the package is inspected, never extracted or installed."))
            }
            .disabled(isWorking || request != nil)

            if let report {
                Section {
                    LabeledContent(L("File")) { Text(report.fileName) }
                    LabeledContent(L("Size")) {
                        Text(ByteCountFormatter.string(
                            fromByteCount: Int64(report.fileSize), countStyle: .file))
                    }
                    LabeledContent(L("SHA-256")) {
                        Text(report.sha256)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(2)
                    }
                    LabeledContent(L("Entries")) {
                        Text(String(format: "%d", report.entryCount))
                    }
                    LabeledContent(L("Animation Files")) {
                        Text(String(format: "%d", report.caFileCount))
                    }
                    LabeledContent(L("Images")) {
                        Text(String(format: "%d", report.imageFileCount))
                    }
                    LabeledContent(L("Property Lists")) {
                        Text(String(format: "%d", report.plistFileCount))
                    }
                    if let appearanceAware = report.appearanceAware {
                        LabeledContent(L("Appearance Aware")) {
                            Text(appearanceAware ? L("Yes") : L("No"))
                        }
                    }
                    if !report.manifestKeys.isEmpty {
                        LabeledContent(L("Manifest Keys")) {
                            Text(report.manifestKeys.joined(separator: ", "))
                                .font(.caption)
                        }
                    }
                } header: {
                    Text(L("X-Ray Report"))
                }

                Section {
                    if report.hasUnsafePaths {
                        Text(L("Unsafe paths found in this package."))
                            .foregroundStyle(.red)
                        ForEach(report.unsafePaths, id: \.self) { path in
                            Text(path)
                                .font(.system(.caption, design: .monospaced))
                        }
                    } else {
                        Text(L("No unsafe paths."))
                    }
                }
            }

            Section {
                if request != nil || isWorking { ProgressView() }
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label(L("Export Original Package"), systemImage: "square.and.arrow.up")
                    }
                }
                if let status { Text(status).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(L("X-Ray 透视/导出"))
        .fileImporter(
            isPresented: $isChoosing,
            allowedContentTypes: [.zip, .data]
        ) { result in
            switch result {
            case .success(let url):
                request = .init(url: url, slot: "package")
                report = nil
                exportURL = nil
                status = nil
            case .failure:
                status = L("This package could not be opened.")
            }
        }
        .task(id: request?.id) {
            guard let selected = request else { return }
            isWorking = true
            let result = await Task.detached(priority: .userInitiated) {
                Result { try CamloTendiesInspector.inspect(url: selected.url) }
            }.value
            guard !Task.isCancelled, request?.id == selected.id else { return }
            request = nil
            isWorking = false
            switch result {
            case .success(let inspected):
                report = inspected
                exportURL = CamloTendiesInspector.exportCopy(of: selected.url)
            case .failure(let error):
                switch error as? CamloStudioFailure {
                case .packageTooLarge:
                    status = L("This package exceeds the 50 MiB limit.")
                default:
                    status = L("This package could not be opened.")
                }
            }
        }
    }
}
