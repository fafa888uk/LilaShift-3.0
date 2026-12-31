// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct NotificationAudioPage: View {
    @AppStorage("aurora.audio.custom") private var custom = false
    @State private var selectingTarget = false
    @State private var picking = false
    @State private var input: SelectedFileVault.Document?
    @State private var target: SelectedFileVault.Document?
    @State private var backup: SelectedFileVault.Entry?
    @State private var confirmWrite = false
    @State private var busy = false
    @State private var status = ""
    private func copy(_ zh: String, _ en: String) -> String { LilaCopy.localized(zh, en) }

    var body: some View {
        Form {
            Section {
                Button {
                    selectingTarget = false
                    picking = true
                } label: { Label(copy("选择新声音", "Choose sound"), systemImage: "waveform") }
                if let input { Text(input.name).font(.footnote) }
                if busy { ProgressView() }
                if !status.isEmpty { Text(status).font(.footnote).textSelection(.enabled) }
            } footer: { Text(copy("音频应短于 30 秒。", "Audio must be shorter than 30 seconds.")) }
            Section(copy("紫序到期、续签和更新通知", "Expiry, renewal and update notifications")) {
                Button(copy("应用到紫序通知", "Use for LilaShift alerts")) {
                    if let input { setSound(input) }
                }.disabled(input == nil)
                Button(copy("恢复默认声音", "Restore default")) { setSound(nil) }.disabled(!custom)
                Button(copy("发送系统通知测试", "Send a test notification")) {
                    run {
                        try await NotificationAudio.send()
                        status = copy("已提交，锁屏后等待 6 秒并核对实际声音。", "Submitted. Lock the device and listen in 6 seconds.")
                    }
                }
            }
            Section {
                Button(copy("选择获授权的原音频文件", "Choose an authorized original sound file")) {
                    selectingTarget = true
                    picking = true
                }
                if let target {
                    Text(target.name).font(.footnote)
                    Button(copy("克隆并替换原文件", "Clone and replace original")) { confirmWrite = true }
                        .disabled(input == nil)
                    if let backup {
                        Button(copy("恢复上次原件", "Restore previous original")) { change(target, restore: backup) }
                    }
                }
            } footer: {
                Text(copy("只写入你在文件选择器中授权的文件。请让目标应用实际发送通知，核对它是否使用该文件。",
                          "Only the selected file is changed. Trigger an alert in the target app to check whether it uses this file."))
            }
            NavigationLink(copy("配对与声音捕获说明", "Pairing and sound capture")) {
                W12PairingGuideView(guide: W12PairingGuide.capture)
            }
        }
        .disabled(busy)
        .navigationTitle(copy("通知声音", "Notification sounds"))
        .scrollContentBackground(.hidden).background(LilaColors.lightBackground)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
            if case let .success(url) = result {
                let editing = selectingTarget
                run {
                    let file = try await Task.detached { try SelectedFileVault.shared.open(url) }.value
                    if editing { target = file; backup = nil } else { input = file }
                }
            } else if case let .failure(error) = result { status = error.localizedDescription }
        }
        .confirmationDialog(copy("用新声音替换文件？", "Replace the file?"), isPresented: $confirmWrite) {
            Button(copy("替换", "Replace"), role: .destructive) {
                if let target { change(target, restore: nil) }
            }
        } message: { Text(target?.name ?? "") }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        status = ""
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await operation() }
            catch { status = error is SigningLocalError ? signingDescription(error) : error.localizedDescription }
        }
    }

    private func setSound(_ file: SelectedFileVault.Document?) {
        run {
            try await Task.detached { try NotificationAudio.set(file) }.value
            try await NotificationAudio.refreshPending()
            status = copy("已保存，请发送通知验证。", "Saved. Send a notification to check the sound.")
        }
    }

    private func change(_ document: SelectedFileVault.Document, restore: SelectedFileVault.Entry?) {
        let source = input
        run {
            let snapshot = try await Task.detached {
                let vault = SelectedFileVault.shared
                if let restore { return try vault.restore(restore, to: document) }
                guard let source else { throw SelectedFileVault.Failure.invalidFile }
                return try vault.replaceSound(document, using: source)
            }.value
            backup = restore == nil ? snapshot : nil
            target = try await Task.detached { try SelectedFileVault.shared.open(document.url) }.value
            status = copy("文件已写入并回读。请验证实际通知。", "File read back. Check the actual notification.")
        }
    }
}
