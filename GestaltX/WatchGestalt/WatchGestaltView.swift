// SPDX-License-Identifier: GPL-3.0-only
import ClockKit
import SwiftUI
import UniformTypeIdentifiers

/// The system handles compatibility and confirmation. The app does not
/// modify the file, unpack third-party assets or simulate a watch write.
enum WatchFaceInput {
    static func accepted(_ url: URL, regular: Bool, symlink: Bool, bytes: Int) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == "watchface" && regular && !symlink &&
            bytes > 0 && bytes <= 64 * 1024 * 1024
    }
}

struct WatchGestaltView<Pairing: View>: View {
    @ViewBuilder var pairing: () -> Pairing
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var session = WatchGestaltTransport.shared
    @State private var chooseFace = false
    @State private var adding = false
    @State private var report: String?

    private var reading: String {
        switch session.status {
        case .checking: return LilaCopy.localized("正在检查配对", "Checking pairing")
        case .unavailable: return LilaCopy.localized("此设备不支持配对", "Pairing unsupported")
        case .failed: return LilaCopy.localized("状态未确认", "Pairing unconfirmed")
        case .unpaired: return LilaCopy.localized("未配对", "Not paired")
        case .paired: return LilaCopy.localized("已配对", "Paired")
        }
    }

    var body: some View {
        List {
            Section {
                LilaSignatureBanner(title: "Apple Watch", value: reading,
                                    detail: LilaCopy.localized("配对状态不代表手表当前在线。", "Pairing does not confirm a live connection."),
                                    symbol: "applewatch")
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("watch-pairing-state")
                Button { session.activate() } label: {
                    Label(LilaCopy.localized("重新检测配对", "Check pairing again"), systemImage: "arrow.clockwise")
                }.disabled(session.status == .checking)
                NavigationLink { pairing() } label: {
                    Label(LilaCopy.localized("手表跨版本配对", "Watch Cross-Version Pairing"), systemImage: "applewatch.radiowaves.left.and.right")
                }
                .accessibilityIdentifier("watch-pairing-tools")
            }
            Section {
                Button { chooseFace = true } label: {
                    Label(LilaCopy.localized("导入表盘文件", "Add a watch face"), systemImage: "clock.badge.plus")
                }
                .disabled(adding || session.status == .unavailable || session.status == .unpaired)
                .accessibilityIdentifier("watch-import-face")
                if adding { ProgressView() }
                if let report { Text(report).font(.footnote).textSelection(.enabled) }
            } header: {
                Text(LilaCopy.localized("表盘", "Watch faces"))
            } footer: {
                Text(LilaCopy.localized("选择从手表分享的 .watchface 文件（最多 64 MB）。表款兼容性由系统检查，请在“手表”App 中确认添加。",
                                        "Select a shared .watchface file (up to 64 MB). The system checks compatibility. Confirm in the Watch app."))
            }
            Section {
                NavigationLink { HealthCenterView() } label: {
                    Label(LilaCopy.localized("健康与手表数据", "Health & watch data"), systemImage: "heart")
                }
                if let display = URL(string: "https://support.apple.com/guide/watch/apd127ec93ac/watchos") {
                    Link(destination: display) {
                        Label(LilaCopy.localized("显示、文字与唤醒设置指南", "Display, text & wake settings guide"), systemImage: "textformat.size")
                    }
                }
                if let access = URL(string: "https://support.apple.com/102253") {
                    Link(destination: access) {
                        Label(LilaCopy.localized("辅助功能设置指南", "Accessibility settings guide"), systemImage: "accessibility")
                    }
                }
            } footer: {
                Text(LilaCopy.localized("系统设置请在 iPhone 的“手表”App → 我的手表，或手表上的“设置”中调整。本页不会代写系统配置。",
                                        "Use Watch → My Watch on iPhone, or Settings on your watch. This page does not rewrite system settings."))
            }
        }
        .navigationTitle(LilaCopy.localized("手表系统设置", "Watch Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(LilaBrandCanvas())
        .task(id: scenePhase) { if scenePhase == .active { session.activate() } }
        .fileImporter(isPresented: $chooseFace, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let file): Task { await addFace(file) }
            case .failure(let error): report = error.localizedDescription
            }
        }
    }

    @MainActor private func addFace(_ url: URL) async {
        guard !adding else { return }
        adding = true
        report = nil
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
            adding = false
        }
        do {
            let accepted = try await Task.detached(priority: .userInitiated) {
                let meta = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                return WatchFaceInput.accepted(url, regular: meta.isRegularFile == true,
                                               symlink: meta.isSymbolicLink != false, bytes: meta.fileSize ?? 0)
            }.value
            guard accepted else {
                report = LilaCopy.localized("请选择非空的 .watchface 文件，大小不超过 64 MB。", "Choose a nonempty .watchface file up to 64 MB.")
                return
            }
            try Task.checkCancellation()
            try await CLKWatchFaceLibrary().addWatchFace(at: url)
            report = LilaCopy.localized("系统已接收表盘，请在“手表”App 中核对。", "The system accepted the watch face. Check the Watch app.")
        } catch {
            report = LilaCopy.localized("添加表盘未完成：", "Watch face not added: ") + error.localizedDescription
        }
    }
}
