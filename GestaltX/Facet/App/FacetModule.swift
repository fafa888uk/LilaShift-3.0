// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetModule.swift
//  LilaShift integration layer for the transplanted Facet v0.2.3
//  modules (status bar, custom icons, app badges, wallet card face,
//  unified backups). Facet is Copyright (C) 2026 huami, GPL-3.0;
//  see THIRD_PARTY_NOTICES.md.
//
//  The four tools are an OPTIONAL module: they depend on the hotd0g
//  sandbox escape, which Apple can patch in any iOS update. The host
//  probes access before showing a tool; when the escape is
//  unavailable the entry shows the concrete reason instead of a
//  broken tool, and nothing here is on LilaShift's core path (no
//  model is created and no probe runs until a Facet entry is opened).
//

import Combine
import Foundation
import SwiftUI
import UIKit

/// Result of the one-time hotd0g access probe.
enum FacetAvailability: Equatable {
    case checking
    case available
    /// Human-readable reason the module cannot run on this device.
    case unavailable(String)
}

/// Shared state for the Facet module: the availability probe, the
/// NeoSpring respring presentation, and the four tool models (shared
/// instances so the backups center aggregates the same state the
/// individual tools mutate).
@MainActor
final class FacetModuleModel: ObservableObject {
    static let shared = FacetModuleModel()

    @Published private(set) var availability: FacetAvailability = .checking
    @Published var isRespringing = false

    // Created lazily on first tool open: StatusBarModel's init reads
    // its in-place config through hotd0g, which must not happen at
    // app launch or before the availability probe passes.
    private(set) lazy var statusBar = StatusBarModel()
    private(set) lazy var iconTheme = IconThemeModel()
    private(set) lazy var badges = BadgeModel()
    private(set) lazy var wallet = FacetWalletModel()

    private var probeTask: Task<Void, Never>?

    private init() {}

    /// Present the WebKit-based NeoSpring respring.
    func respring() {
        guard !isRespringing else { return }
        FacetLog.shared.append("[springboard] respring requested (NeoSpring)")
        isRespringing = true
    }

    /// Probe hotd0g access once per launch (retryable after failure).
    /// The probe is a real grant of the SpringBoard directory — the
    /// same lease the status-bar and icon tools need — so "available"
    /// means the escape actually issued a sandbox extension, not
    /// merely that the XPC service answered.
    func probeIfNeeded(force: Bool = false) {
        if case .available = availability, !force { return }
        guard probeTask == nil else { return }
        availability = .checking
        probeTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                FacetModuleModel.runProbe()
            }.value
            guard let self else { return }
            self.probeTask = nil
            self.availability = result
            switch result {
            case .available:
                FacetLog.shared.append("[facet] hotd0g access probe: available")
            case .unavailable(let reason):
                FacetLog.shared.append("[facet] hotd0g access probe: unavailable — \(reason)")
            case .checking:
                break
            }
        }
    }

    /// Import blobswap sandbox tokens pasted by the user. This is the
    /// no-wildcard-certificate path: a helper app signed with a free
    /// Apple ID (SideStore / AltStore) mints the tokens, and this app
    /// consumes them regardless of its own signing identity. Returns
    /// how many tokens were accepted; re-probes on success.
    @discardableResult
    func importSandboxTokens(_ raw: String)
        -> (consumed: Int, candidates: Int, lastErrno: Int32) {
        let result = Hotd0g.importTokens(raw)
        FacetLog.shared.append("[facet] sandbox token import: \(result.consumed) accepted of \(result.candidates) candidate(s), errno \(result.lastErrno), paths \(result.paths.joined(separator: ", "))")
        if result.consumed > 0 {
            probeIfNeeded(force: true)
        }
        return (result.consumed, result.candidates, result.lastErrno)
    }

    func clearSandboxTokens() {
        Hotd0g.clearImportedTokens()
        FacetLog.shared.append("[facet] saved sandbox tokens cleared")
    }

    var hasSavedSandboxTokens: Bool {
        !Hotd0g.savedTokenStrings.isEmpty
    }

    private nonisolated static func runProbe() -> FacetAvailability {
        Hotd0g.installLogger()
        // Re-consume tokens imported in a previous launch before
        // probing; without this the saved tokens never take effect.
        Hotd0g.consumeSavedTokens()
        // Facet v0.2.3 supports iOS 16.0 – 27.3. LilaShift's deployment
        // target is iOS 26, so only the upper end can bite; a newer
        // system is not hard-blocked (the grant probe below decides),
        // it just is not a verified range.
        if Hotd0g.isUnsandboxed {
            return .available
        }
        do {
            try Hotd0g.grant("/private/var/mobile/Library/SpringBoard")
            return .available
        } catch {
            if Hotd0g.bundleMismatch() {
                return .unavailable(L("This build is signed with an application-identifier that belongs to another app, so the helper service refuses the connection. Re-sign with a wildcard profile or one whose app id matches this app.")
                    + "\n\n" + L("Or paste a blobswap sandbox token below — that works with any certificate."))
            }
            return .unavailable(
                L("Could not obtain access through the hotd0g sandbox escape. This iOS version may have patched it, or the app signature is not accepted by the helper service. LilaShift's other features are unaffected.")
                + "\n\n" + error.localizedDescription)
        }
    }
}

/// Wallet card state, trimmed from Facet's AppModel (the self-test
/// hooks and the other tools' state were not transplanted; respring
/// moved to FacetModuleModel).
@MainActor
final class FacetWalletModel: ObservableObject {
    @Published var cards: [WalletCard] = []
    @Published var backups: [BackupEntry] = []
    @Published var errorText: String?
    @Published var alertMessage: String?
    @Published var log: [String] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var diagnostics = ""

    var cardsRoot: String? { CardStore.shared.cardsRoot }
    var accessMethod: String { CardStore.shared.accessMethod }

    func rescan(showSpinner: Bool = true) async {
        if showSpinner { busy = true; busyTitle = L("Scanning Wallet…") }
        defer { busy = false }
        let store = CardStore.shared
        let result: Result<[WalletCard], Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try store.scan()) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let cards):
            self.cards = cards
            self.errorText = nil
            FacetLog.shared.append("[wallet] scan: \(cards.count) cards via \(store.accessMethod)")
        case .failure(let error):
            self.errorText = error.localizedDescription
            FacetLog.shared.append("[wallet] scan failed: \(error.localizedDescription)")
        }
        backups = await Task.detached { store.backups() }.value
    }

    func apply(pngData: Data, to card: WalletCard) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Writing") + " \(card.displayName)…"
        log = []
        let collector = LineCollector(tag: "wallet")
        let store = CardStore.shared
        let result: Result<CardStore.ApplyResult, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try store.apply(pngData: pngData, to: card, log: { collector.add($0) }))
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let applied):
            alertMessage = String(format: L("Wrote %d files (sha256 %@…). Force-quit Wallet and reopen it to refresh the artwork."), applied.written, String(applied.artworkHash.prefix(12)))
        case .failure(let error):
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
        await rescan(showSpinner: false)
    }

    func restore(_ entry: BackupEntry) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring") + " \(entry.cardName)…"
        log = []
        let collector = LineCollector(tag: "backups")
        let store = CardStore.shared
        let result: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try store.restore(backupID: entry.id, log: { collector.add($0) })) }
            catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let count):
            alertMessage = String(format: L("Restored %d files. Force-quit Wallet and reopen it to apply."), count)
        case .failure(let error):
            alertMessage = L("Restore failed:") + " " + error.localizedDescription
        }
        await rescan(showSpinner: false)
    }

    func deleteBackup(_ entry: BackupEntry) {
        CardStore.shared.deleteBackup(backupID: entry.id)
        backups = CardStore.shared.backups()
    }

    func runDiagnostics() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Running diagnostics…")
        let text = await Task.detached(priority: .userInitiated) {
            CardStore.shared.diagnostics()
        }.value
        diagnostics = text
        busy = false
    }
}

/// Aurora host for one Facet tool page: availability gate first,
/// then the tool with the shared models injected, plus the NeoSpring
/// respring cover the tools request through FacetModuleModel.
struct FacetToolHost<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    @ObservedObject private var module = FacetModuleModel.shared
    @State private var showTokenImport = false

    var body: some View {
        Group {
            switch module.availability {
            case .checking:
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L("Checking access…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            case .unavailable(let reason):
                ContentUnavailableView {
                    Label(L("Not Available"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(reason)
                } actions: {
                    Button(L("Retry")) { module.probeIfNeeded(force: true) }
                        .buttonStyle(.borderedProminent)
                    Button(L("Paste Sandbox Token (blobswap)")) { showTokenImport = true }
                        .buttonStyle(.bordered)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
            case .available:
                content()
                    .environmentObject(module)
                    .environmentObject(module.statusBar)
                    .environmentObject(module.iconTheme)
                    .environmentObject(module.badges)
                    .environmentObject(module.wallet)
            }
        }
        .lilaPageBackground()
        .sheet(isPresented: $showTokenImport) {
            FacetTokenImportView()
                .environmentObject(module)
        }
        .task { module.probeIfNeeded() }
        .fullScreenCover(isPresented: $module.isRespringing) {
            NeoSpringView()
        }
    }
}

/// Paste-import sheet for blobswap sandbox tokens — the path for
/// builds signed with a certificate bound to another bundle id,
/// where no wildcard profile is available. The user mints tokens in
/// the blobswap helper app (signed with a profile that matches the
/// helper and carries the Siri entitlement), copies them, and
/// pastes them here; imported tokens persist and are re-consumed on
/// every launch by the availability probe.
struct FacetTokenImportView: View {
    @EnvironmentObject private var module: FacetModuleModel
    @Environment(\.dismiss) private var dismiss

    @State private var tokenText = ""
    @State private var resultText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L("If this build is signed with a certificate bound to another bundle id, install the blobswap helper, tap Active there to generate tokens, copy them, and paste them here. The tokens are saved on this device and reused on launch."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    // Direct download of the unsigned hotd0g helper from
                    // the LilaShift fork's release assets. Publish the
                    // fafa888uk/blobswap v1.1 release before shipping a
                    // build with this link, or it will 404.
                    Link(destination: URL(string: "https://github.com/fafa888uk/blobswap/releases/download/v1.1/hotd0g-unsigned-bc7e7de.ipa")!) {
                        Label(
                            LilaCopy.localized(
                                "下载 hotd0g 令牌助手（未签名）",
                                "Download the hotd0g token helper (unsigned)"),
                            systemImage: "arrow.down.circle")
                    }
                    Text(LilaCopy.localized(
                        "下载后用你自己的证书签名安装：包名改成证书绑定的包名，证书须带 Siri 权限，免费 Apple ID 不行。装好后打开助手点 Active 生成令牌，再复制回这里导入。",
                        "Sign it with your own certificate before installing: change the bundle ID to the one bound to your certificate, which must carry the Siri entitlement — a free Apple ID will not work. Then open the helper, tap Active to mint a token, and copy it back here."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    TextEditor(text: $tokenText)
                        .frame(minHeight: 120)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button(L("Paste from Clipboard")) {
                        if let pasted = UIPasteboard.general.string {
                            tokenText = pasted
                        }
                    }
                }
                if let resultText {
                    Section {
                        Text(resultText)
                            .font(.footnote)
                    }
                }
                if module.hasSavedSandboxTokens {
                    Section {
                        Button(L("Clear Saved Tokens"), role: .destructive) {
                            module.clearSandboxTokens()
                            resultText = nil
                        }
                    }
                }
            }
            .navigationTitle(L("Sandbox Token"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                // Auto-read: a token copied in the helper is
                // already on the clipboard when this sheet opens.
                if tokenText.isEmpty, let pasted = UIPasteboard.general.string,
                   pasted.contains("com.apple.app-sandbox") {
                    tokenText = pasted
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Import Tokens")) {
                        let outcome = module.importSandboxTokens(tokenText)
                        if outcome.consumed > 0 {
                            resultText = String(format: L("Imported %d token(s). Checking access again…"), outcome.consumed)
                            dismiss()
                        } else if outcome.candidates > 0 {
                            // Well-formed but kernel-rejected: the
                            // helper still shows a token minted
                            // before the last reboot under "Ready
                            // to Active"; it must be regenerated.
                            resultText = LilaCopy.localized(
                                "令牌格式正确，但已被系统拒绝（错误 \(outcome.lastErrno)）：这是旧令牌，重启后已失效。回 hotd0g 助手先点 Active 重新生成，再复制新令牌导入，不要直接复制旧令牌。",
                                "The token is well-formed but the system rejected it (error \(outcome.lastErrno)): it is a stale token from before the last reboot. In the hotd0g helper tap Active to mint a fresh token first, then copy and import the new one.")
                        } else {
                            resultText = L("No valid token found. Copy the full token text from blobswap and try again.")
                        }
                    }
                    .disabled(tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
