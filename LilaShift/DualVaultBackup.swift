// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

enum DualVaultBackup {
    typealias State = GestaltFileStore.VaultInspection.State

    struct Audit: Equatable, Sendable {
        var local: State
        var system: State
        var localBytes = 0
        var systemBytes = 0
        var sourceDate: Date?
        var provenance = BackupProvenance.unknown
        var sameCopy: Bool?
        var matchesRead: Bool?
        var sourceCompatible: Bool?
        var readAt: Date?

        var redundant: Bool {
            local == .verified && system == .verified && sameCopy == true && matchesRead == true
        }
        var canMirror: Bool {
            local == .verified && system == .missing && sourceCompatible == true
        }
    }

    static func audit(store: GestaltFileStore, installation: String, read: DocumentSnapshot?) async -> Audit {
        let system = await store.systemVaultStatus()
        let live = read.flatMap { $0.source == .device && !$0.writeRequiresReview ? $0 : nil }
        var result = Audit(local: .unreadable, system: system.state)
        result.provenance = system.provenance
        result.readAt = live?.openedAt
        if let bytes = system.bytes {
            result.systemBytes = bytes.count
            result.matchesRead = live.map { GestaltFileStore.vaultMatchesLive(vaultData: bytes, live: $0.document) }
        }
        guard let records = try? await store.backups() else { return result }
        guard let source = GestaltFileStore.vaultSource(in: records, installation: installation) else {
            result.local = .missing
            return result
        }
        result.sourceDate = source.date
        guard source.sha256 != nil else { result.local = .noDigest; return result }
        do {
            let local = try await store.verifiedVaultSource(source)
            result.local = .verified
            result.localBytes = local.count
            result.sameCopy = system.bytes.map { $0 == local }
            result.sourceCompatible = live.map { GestaltFileStore.vaultMatchesLive(vaultData: local, live: $0.document) }
        } catch {
            result.local = (error as? CocoaError)?.code == .fileReadCorruptFile ? .invalid : .unreadable
        }
        return result
    }
}

struct DualVaultBackupView: View {
    @EnvironmentObject private var model: GestaltManager
    @State private var audit: DualVaultBackup.Audit?
    @State private var isWorking = false
    @State private var message: String?
    @State private var confirm = false

    var body: some View {
        List {
            if let audit {
                Section {
                    LilaSignatureBanner(title: L("Dual-Vault Backup"),
                        value: headline(audit),
                        detail: detail(audit),
                        symbol: audit.redundant ? "checkmark.shield.fill" : "lock.shield")
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    vaultRow(LilaCopy.localized("本机原始备份", "Local original"), state: audit.local,
                             bytes: audit.localBytes, detail: audit.sourceDate?.formatted(date: .abbreviated, time: .shortened))
                    vaultRow(L("System vault"), state: audit.system, bytes: audit.systemBytes,
                             detail: audit.system == .verified ? audit.provenance.displayLabel : nil)
                } header: { Text(LilaCopy.localized("文件完整性 · SHA-256", "File integrity · SHA-256")) }
                Section {
                    LabeledContent(LilaCopy.localized("两份内容相同", "Identical contents"), value: verdict(audit.sameCopy))
                    LabeledContent(LilaCopy.localized("镜像与设备配置兼容", "Mirror compatible with device"), value: verdict(audit.matchesRead))
                    if let read = audit.readAt {
                        LabeledContent(LilaCopy.localized("设备读取时间", "Device read"), value: read.formatted(date: .abbreviated, time: .shortened))
                    }
                } footer: {
                    Text(LilaCopy.localized("兼容性按最近一次设备读取核对，不等于设置完全一致。两份文件同源、完整且兼容时，才显示双份保护。",
                                            "Compatibility uses the last device read, not identical settings. Two-copy protection requires matching, verified copies and a compatible read."))
                }
            }
            Section {
                if isWorking {
                    ProgressView(LilaCopy.localized("核对备份中…", "Checking copies…"))
                } else {
                    Button { Task { await run(mirror: false, refreshDevice: true) } } label: {
                        Label(LilaCopy.localized("重新读取并检查", "Re-read and check"), systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isBusy || model.readGatePending)
                    if audit?.canMirror == true {
                        Button { confirm = true } label: {
                            Label(LilaCopy.localized("创建缺少的镜像", "Create missing mirror"), systemImage: "externaldrive.badge.plus")
                        }.disabled(model.isBusy || model.readGatePending)
                    }
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(L("Dual-Vault Backup"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await run(mirror: false) }
        .confirmationDialog(LilaCopy.localized("将已核对的本机原始备份复制到系统金库？", "Copy the verified original to the system vault?"),
                            isPresented: $confirm, titleVisibility: .visible) {
            Button(LilaCopy.localized("创建镜像", "Create mirror")) { Task { await run(mirror: true) } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(LilaCopy.localized("保留现有副本。操作后会重新核对完整性，不会恢复或改写当前设备设置。",
                                    "Existing copies are preserved. Integrity is rechecked. Current settings are not restored or changed."))
        }
    }

    private func headline(_ value: DualVaultBackup.Audit) -> String {
        if value.redundant { return LilaCopy.localized("双份保护", "Two copies verified") }
        if value.local == .invalid || value.system == .invalid { return LilaCopy.localized("完整性异常", "Integrity issue") }
        if value.local == .missing { return LilaCopy.localized("缺少原始备份", "Original missing") }
        if value.system == .missing { return LilaCopy.localized("尚无系统镜像", "Mirror missing") }
        if value.matchesRead == false || value.sameCopy == false { return LilaCopy.localized("副本需核对", "Review copies") }
        return LilaCopy.localized("核对未完成", "Checks incomplete")
    }

    private func detail(_ value: DualVaultBackup.Audit) -> String {
        if value.redundant { return LilaCopy.localized("原始备份与镜像内容一致。", "The original and mirror match.") }
        if value.local == .unreadable || value.system == .unreadable {
            return LilaCopy.localized("访问未完成。请解锁设备并重新检查，不把读取失败当作缺失。", "Unlock and retry. A read failure is not a missing file.")
        }
        if value.local == .missing { return LilaCopy.localized("先读取本机，核对原始备份记录。", "Read this device to check the original.") }
        if value.canMirror { return LilaCopy.localized("本机原始备份已核对，可补建镜像。", "Original verified. You can create a mirror.") }
        if value.matchesRead == false || value.sourceCompatible == false {
            return LilaCopy.localized("配置代际或设备不匹配，保留原有副本。", "Different configuration or device. Earlier copies are preserved.")
        }
        if value.readAt == nil { return LilaCopy.localized("请读取设备后检查兼容性。", "Read the device to check compatibility.") }
        return LilaCopy.localized("现有文件已保留，不自动覆盖。", "Existing files are preserved, not overwritten.")
    }

    private func verdict(_ answer: Bool?) -> String {
        guard let answer else { return LilaCopy.localized("未核对", "Not checked") }
        return answer ? L("Yes") : L("No")
    }

    private func stateText(_ state: DualVaultBackup.State) -> String {
        switch state {
        case .missing: return L("Missing")
        case .unreadable: return LilaCopy.localized("读取失败", "Read failed")
        case .noDigest: return LilaCopy.localized("摘要未读到", "Digest unavailable")
        case .invalid: return LilaCopy.localized("校验失败", "Check failed")
        case .verified: return LilaCopy.localized("文件完整", "File intact")
        }
    }

    private func vaultRow(_ title: String, state: DualVaultBackup.State, bytes: Int, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(title) {
                Text(stateText(state)).font(.subheadline.weight(.medium))
                    .foregroundStyle(state == .verified ? Color.green : Color.orange)
            }
            if let detail {
                Text(bytes > 0 ? detail + " · " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : detail)
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func run(mirror: Bool, refreshDevice: Bool = false) async {
        guard !isWorking, let journal = model.changeJournal else { return }
        isWorking = true
        message = nil
        defer { isWorking = false }
        if refreshDevice {
            if model.changeCount == 0 && (!model.hasDocument || model.sourceIsDevice) {
                await model.connect(showErrorAlert: false)
            } else {
                message = LilaCopy.localized("已保留编辑和本地文档，仅检查现有副本。", "Edits and local files preserved. Checking existing copies only.")
            }
        }
        let read = PostModificationAcceptance.readback(snapshot: model.snapshot, successfulRead: model.lastLiveReadAt,
                                                       lastReadFailed: model.lastLiveReadError != nil, records: [])
        let store = GestaltFileStore.live()
        if mirror {
            guard !model.isBusy, !model.readGatePending, audit?.canMirror == true, read != nil,
                  audit?.readAt == read?.openedAt, !Task.isCancelled else {
                message = LilaCopy.localized("设备状态已变，请重新检查。", "Device state changed. Check again.")
                return
            }
            await store.ensureSystemVaultMirror()
        }
        let result = await DualVaultBackup.audit(store: store, installation: journal.deviceID, read: read)
        guard !Task.isCancelled else { return }
        audit = result
        if mirror && !result.redundant {
            message = LilaCopy.localized("镜像尚未通过核对。请保留本机备份，检查设备访问状态后再试。", "Mirror not verified. Keep the local backup and check device access.")
        } else if refreshDevice, let error = model.lastLiveReadError { message = error }
    }
}
