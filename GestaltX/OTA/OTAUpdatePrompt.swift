// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Launch / foreground OTA prompt: when a newer signed manifest is
/// available, offer 立即更新 (existing download + verify + share-to-
/// signer flow) or 稍后 (snoozed per build for 24 hours).
struct OTAUpdatePrompt: ViewModifier {
    @ObservedObject private var center = OTAUpdateCenter.shared
    @State private var presentedBuild: Int?
    @State private var shareURL: URL?

    private var manifest: OTAReleaseManifest? {
        guard case .updateAvailable? = center.updateStatus else { return nil }
        return center.latestManifest
    }

    private var promptBinding: Binding<OTAReleaseManifest?> {
        Binding(
            get: { presentedBuild.flatMap { _ in manifest } },
            set: { if $0 == nil { presentedBuild = nil } }
        )
    }

    private var shareBinding: Binding<ShareItem?> {
        Binding(
            get: { shareURL.map(ShareItem.init) },
            set: { shareURL = $0?.url }
        )
    }

    func body(content: Content) -> some View {
        content
            .task { await check() }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didBecomeActiveNotification)) { _ in
                Task { await check() }
            }
            .sheet(item: promptBinding) { item in
                prompt(item)
            }
            .sheet(item: shareBinding) { item in
                OTAShareSheet(items: [item.url])
            }
    }

    private struct ShareItem: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private func check() async {
        guard center.store.autoCheckEnabled else { return }
        await center.checkForUpdates()
        guard let item = manifest else { return }
        let snoozeKey = "LilaShift.ota.promptSnooze.\(item.buildNumber)"
        if let until = UserDefaults.standard.object(forKey: snoozeKey) as? Date,
           until > Date() { return }
        presentedBuild = item.buildNumber
    }

    private func prompt(_ item: OTAReleaseManifest) -> some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent(LilaCopy.localized("新版本", "New version"),
                                   value: "\(item.version) (\(item.buildNumber))")
                    LabeledContent(LilaCopy.localized("当前版本", "Current"),
                                   value: "\(center.currentVersionString) (\(center.currentBuild))")
                    LabeledContent(LilaCopy.localized("大小", "Size"),
                                   value: ByteCountFormatter.string(
                                       fromByteCount: item.fileSize, countStyle: .file))
                }
                Section(LilaCopy.localized("更新说明", "What's new")) {
                    ForEach(item.changelog.zh.isEmpty ? item.changelog.en : item.changelog.zh,
                            id: \.self) { line in
                        Text(line)
                    }
                }
                if center.isDownloading {
                    Section {
                        ProgressView(value: center.downloadProgress?.fraction ?? 0)
                        Text(LilaCopy.localized("正在下载并校验…", "Downloading and verifying…"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error = center.lastError {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(LilaCopy.localized("发现新版本", "Update available"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LilaCopy.localized("稍后", "Later")) {
                        UserDefaults.standard.set(
                            Date().addingTimeInterval(24 * 3600),
                            forKey: "LilaShift.ota.promptSnooze.\(item.buildNumber)")
                        presentedBuild = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(LilaCopy.localized("立即更新", "Update now")) {
                        Task {
                            await center.downloadLatest()
                            if let url = center.downloadedFileURL {
                                presentedBuild = nil
                                shareURL = url
                            }
                        }
                    }
                    .disabled(center.isDownloading)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
