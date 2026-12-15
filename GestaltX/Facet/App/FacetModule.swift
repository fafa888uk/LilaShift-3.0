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

    private nonisolated static func runProbe() -> FacetAvailability {
        Hotd0g.installLogger()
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
                return .unavailable(L("This build is signed with an application-identifier that belongs to another app, so the helper service refuses the connection. Re-sign with a wildcard profile or one whose app id matches this app."))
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
        .task { module.probeIfNeeded() }
        .fullScreenCover(isPresented: $module.isRespringing) {
            NeoSpringView()
        }
    }
}
