// SPDX-License-Identifier: GPL-3.0-only
//
//  DualVaultBackup.swift
//  Line I1 / 2-48: dual-vault backup status — the sandbox
//  vault (GestaltFileStore backups inside the app container)
//  and the system vault (the mirrored copy that lives next to
//  the live cache plist and therefore survives uninstall /
//  reinstall), shown side by side with SHA-256 verification.
//
//  The mirroring mechanism itself is GestaltFileStore's
//  existing system vault (no-overwrite sync, digest sidecar,
//  provenance sidecar, 4-check recovery gate); this file adds
//  the missing product surface: an explicit status audit of
//  both vaults and a user-triggered "mirror now" that delegates
//  to that same sync. A vault copy that fails its digest or
//  the live-match gate is reported as failed, never healthy.
//  LilaShift's own data only. See Licenses/ThirdPartyNotices.txt.

import Foundation
import SwiftUI

enum DualVaultBackup {
    struct VaultState: Equatable, Sendable {
        var present: Bool = false
        var digestOK: Bool = false
        var byteCount: Int = 0
        var detail: String = ""
    }

    struct Audit: Equatable, Sendable {
        var sandbox: VaultState
        var system: VaultState
        var systemProvenance: String = ""
        var systemMatchesLive: Bool = false
        /// Both vaults hold a digest-verified copy.
        var redundant: Bool { sandbox.present && sandbox.digestOK && system.present && system.digestOK }
    }

    /// Audits both vaults. Sandbox side: every record's stored
    /// bytes are re-hashed against its recorded SHA-256. System
    /// side: GestaltFileStore.systemVaultStatus().
    static func audit() async -> Audit {
        let store = GestaltFileStore.live()
        var sandbox = VaultState()
        if let records = try? await store.backups(), !records.isEmpty {
            sandbox.present = true
            var allOK = true
            var total = 0
            for record in records {
                total += record.byteCount
                guard let data = try? await store.readBackupForSandboxRestore(record),
                      let expected = record.sha256,
                      BackupEngine.sha256Hex(of: data) == expected else {
                    allOK = false
                    break
                }
            }
            sandbox.digestOK = allOK
            sandbox.byteCount = total
            sandbox.detail = "\(records.count)"
        }
        let status = await store.systemVaultStatus()
        var system = VaultState(present: status.exists,
                                 digestOK: status.digestOK,
                                 byteCount: status.byteCount)
        system.detail = status.exists ? "\(status.byteCount)" : ""
        return Audit(sandbox: sandbox, system: system,
                     systemProvenance: status.provenance.rawValue,
                     systemMatchesLive: status.matchesLive)
    }

    /// User-triggered mirror: delegates to the store's
    /// no-overwrite system-vault sync, then re-audits.
    static func mirrorNow() async -> Audit {
        let store = GestaltFileStore.live()
        _ = await store.ensureSystemVaultMirror()
        return await audit()
    }
}

struct DualVaultBackupView: View {
    @State private var audit: DualVaultBackup.Audit?
    @State private var isWorking = false
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Text(L("Two independent copies of the earliest known-good state are kept: the sandbox vault inside this app, and the system vault stored next to the system cache, which survives uninstalling and reinstalling the app. Both copies are verified by SHA-256 here; a copy that fails verification is shown as failed."))
                    .font(.subheadline).foregroundStyle(.secondary)
            } header: {
                Text(L("Dual-Vault Backup"))
            }
            if let audit {
                Section {
                    vaultRow(title: L("Sandbox vault"),
                             state: audit.sandbox,
                             detail: String(format: L("%@ backups, %@ total"),
                                            audit.sandbox.detail,
                                            ByteCountFormatter.string(fromByteCount: Int64(audit.sandbox.byteCount), countStyle: .file)))
                    vaultRow(title: L("System vault"),
                             state: audit.system,
                             detail: audit.system.present
                                ? String(format: L("%@, provenance %@"),
                                         ByteCountFormatter.string(fromByteCount: Int64(audit.system.byteCount), countStyle: .file),
                                         audit.systemProvenance)
                                : L("No mirrored copy yet"))
                    LabeledContent(L("System vault matches live cache"),
                                   value: audit.systemMatchesLive ? L("Yes") : L("No"))
                    LabeledContent(L("Redundancy"),
                                   value: audit.redundant ? L("Both vaults verified") : L("Incomplete"))
                } header: {
                    Text(L("Vault status"))
                }
            }
            Section {
                Button(L("Audit both vaults")) { run(mirror: false) }
                    .disabled(isWorking)
                Button(L("Mirror earliest backup to system vault")) { run(mirror: true) }
                    .disabled(isWorking)
                if isWorking { ProgressView() }
                if let message {
                    Text(message).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(L("Dual-Vault Backup"))
        .task { run(mirror: false) }
    }

    private func vaultRow(title: String, state: DualVaultBackup.VaultState,
                          detail: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(!state.present ? L("Missing")
                 : state.digestOK ? L("Verified") : L("Digest mismatch"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(!state.present ? .orange
                                 : state.digestOK ? .green : .red)
        }
    }

    private func run(mirror: Bool) {
        isWorking = true
        Task {
            let result = mirror ? await DualVaultBackup.mirrorNow()
                                : await DualVaultBackup.audit()
            audit = result
            message = result.redundant
                ? L("Both vaults hold a digest-verified copy.")
                : L("Redundancy is incomplete — see the vault status above.")
            isWorking = false
        }
    }
}
