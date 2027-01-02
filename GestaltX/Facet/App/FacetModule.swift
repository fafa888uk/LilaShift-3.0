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

    /// The module-level probe target (status-bar / icon tools).
    static let defaultProbePath = "/private/var/mobile/Library/SpringBoard"

    /// Per-tool probe results, keyed by the tool's own target
    /// path (60000009, F-08). The single SpringBoard probe used
    /// to open the gate for ALL tools: the wallet (Passes) and
    /// badges (FrontBoard) could then be "available" at the gate
    /// and fail inside the tool, with the failure point
    /// contradicting the gate's verdict. Each FacetToolHost now
    /// probes its own tool's target directory.
    @Published private(set) var toolAvailability: [String: FacetAvailability] = [:]
    private var toolProbeTasks: [String: Task<Void, Never>] = [:]

    private init() {}

    func availability(for probePath: String) -> FacetAvailability {
        if probePath == Self.defaultProbePath { return availability }
        return toolAvailability[probePath] ?? .checking
    }

    /// Probe one tool's own target path (see `toolAvailability`).
    func probeTool(path probePath: String, force: Bool = false) {
        if probePath == Self.defaultProbePath {
            probeIfNeeded(force: force)
            return
        }
        if case .available = toolAvailability[probePath] ?? .checking, !force { return }
        guard toolProbeTasks[probePath] == nil else { return }
        toolAvailability[probePath] = .checking
        toolProbeTasks[probePath] = Task { [weak self] in
            // Deadline (60000017): a probe that never returns
            // used to leave the tool gate on "checking" forever.
            let result = await WorkDeadline.run(
                stage: L("Checking access…"), seconds: 20) {
                FacetModuleModel.runProbe(probing: probePath)
            }
            guard case .success(let result) = result else {
                guard let self else { return }
                self.toolProbeTasks[probePath] = nil
                if case .failure(let error) = result {
                    self.toolAvailability[probePath] = .unavailable(
                        error.localizedDescription)
                }
                return
            }
            guard let self else { return }
            self.toolProbeTasks[probePath] = nil
            self.toolAvailability[probePath] = result
            switch result {
            case .available:
                FacetLog.shared.append("[facet] access tool probe \(probePath): available")
            case .unavailable(let reason):
                FacetLog.shared.append("[facet] access tool probe \(probePath): unavailable — \(reason)")
            case .checking:
                break
            }
        }
    }

    /// Present the WebKit-based NeoSpring respring.
    func respring() {
        guard !isRespringing else { return }
        FacetLog.shared.append("[springboard] respring requested")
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
            let result = await WorkDeadline.run(
                stage: L("Checking access…"), seconds: 20) {
                FacetModuleModel.runProbe()
            }
            guard case .success(let result) = result else {
                guard let self else { return }
                self.probeTask = nil
                if case .failure(let error) = result {
                    self.availability = .unavailable(error.localizedDescription)
                }
                return
            }
            guard let self else { return }
            self.probeTask = nil
            self.availability = result
            switch result {
            case .available:
                FacetLog.shared.append("[facet] access probe: available")
            case .unavailable(let reason):
                FacetLog.shared.append("[facet] access probe: unavailable — \(reason)")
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
            for path in Array(toolAvailability.keys) {
                probeTool(path: path, force: true)
            }
        }
        return (result.consumed, result.candidates, result.lastErrno)
    }

    /// Clipboard auto-import outcome. Success is silent by design
    /// (the user asked for background recognition); only failures
    /// surface a prompt telling them to mint or paste manually.
    enum TokenAutoImportOutcome: Equatable {
        case silent
        case imported(Int)
        case failed(String)
    }

    static let tokenAutoImportKey = "Facet.tokenAutoImport.v1"
    private static let tokenClipboardChangeKey =
        "Facet.tokenClipboardChangeCount.v1"

    var tokenAutoImportEnabled: Bool {
        get {
            UserDefaults.standard.object(forKey: Self.tokenAutoImportKey)
                as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue,
                                      forKey: Self.tokenAutoImportKey)
            objectWillChange.send()
        }
    }

    /// Recognise a token the user just copied in the helper app
    /// and import it without a dialog. iOS shows a paste banner /
    /// permission prompt when an app reads the clipboard, so this
    /// reads at most once per clipboard change (changeCount gate)
    /// and only from the token page or the unavailable gate —
    /// never on every foreground. The token itself is never
    /// logged or sent anywhere; storage reuses importTokens.
    func autoImportTokenFromClipboard() -> TokenAutoImportOutcome {
        guard tokenAutoImportEnabled else { return .silent }
        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount
        let lastSeen = UserDefaults.standard.integer(
            forKey: Self.tokenClipboardChangeKey)
        guard changeCount != lastSeen, pasteboard.hasStrings else {
            return .silent
        }
        UserDefaults.standard.set(changeCount,
                                  forKey: Self.tokenClipboardChangeKey)
        switch Hotd0g.clipboardTokenVerdict(
            pasteboard.string, saved: Hotd0g.savedTokenStrings) {
        case .none, .duplicate:
            return .silent
        case .invalid:
            return .failed(LilaCopy.localized(
                "剪贴板里的令牌不完整：请回紫序令牌助手重新生成，复制完整令牌后切回紫序，或在下方手动粘贴。",
                "The token on the clipboard is incomplete. In the LilaShift token helper generate a fresh token, copy it in full, then switch back — or paste it manually below."))
        case .ready(let tokens):
            let outcome = importSandboxTokens(
                tokens.joined(separator: "\n"))
            if outcome.consumed > 0 {
                return .imported(outcome.consumed)
            }
            return .failed(LilaCopy.localized(
                "令牌格式正确，但已被系统拒绝（错误 \(outcome.lastErrno)）：多半是重启前的旧令牌。回紫序令牌助手先重新生成，再复制新令牌切回紫序。",
                "The token is well-formed but the system rejected it (error \(outcome.lastErrno)): likely a stale token from before the last reboot. In the LilaShift token helper generate a fresh one, copy it, then switch back."))
        }
    }

    func clearSandboxTokens() {
        Hotd0g.clearImportedTokens()
        FacetLog.shared.append("[facet] saved sandbox tokens cleared")
        // The verdicts on screen were earned with the tokens
        // that just went away; reset and re-probe so the pages
        // stop claiming an availability the cleared state no
        // longer supports.
        availability = .checking
        probeIfNeeded(force: true)
        for path in Array(toolAvailability.keys) {
            probeTool(path: path, force: true)
        }
    }

    var hasSavedSandboxTokens: Bool {
        !Hotd0g.savedTokenStrings.isEmpty
    }

    private nonisolated static func runProbe(
        probing probePath: String = FacetModuleModel.defaultProbePath
    ) -> FacetAvailability {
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
            try Hotd0g.grant(probePath)
            return .available
        } catch {
            // Tokens are live but the probe's Library grant still
            // failed: the helper mints one token per root, and a
            // set without /private/var/mobile/Library can never
            // pass this probe. Name the missing root instead of
            // blaming the signature — the signature text sent
            // token holders on a re-signing detour that could not
            // change the outcome.
            if !Hotd0g.activeTokenPaths.isEmpty,
               !Hotd0g.hasTokenCoverage(for: "/private/var/mobile/Library") {
                return .unavailable(
                    L("The imported sandbox token does not cover /private/var/mobile/Library, which these tools need. In the token helper, also generate a token for /private/var/mobile/Library, then copy it back and import it here."))
            }
            if Hotd0g.activeTokenPaths.isEmpty, Hotd0g.bundleMismatch() {
                var text = L("This build is signed with an application-identifier that belongs to another app, so the helper service refuses the connection. Re-sign with a wildcard profile or one whose app id matches this app.")
                // The token remedy belongs only to the tier that
                // can use one (60000009, F-10): this branch used to
                // offer it to every tier, contradicting the direct
                // tiers' "never needs a token" gate text below.
                if FacetAccessTier.current == .tokenRequired {
                    text += "\n\n" + L("Or paste a blobswap sandbox token below — that works with any certificate.")
                }
                return .unavailable(text)
            }
            if FacetAccessTier.current.neverNeedsToken {
                // Direct tiers never involve a token; name the
                // real channel failure instead of the generic
                // "signature not accepted" text (FacetAccessTier).
                return .unavailable(FacetAccessTier.failureText(
                    underlying: error.localizedDescription,
                    target: probePath))
            }
            return .unavailable(
                L("Could not obtain access through the sandbox token channel. This iOS version may have patched it, or the app signature is not accepted by the helper service. LilaShift's other features are unaffected.")
                + "\n\n" + error.localizedDescription)
        }
    }
}

/// 钱包扫描失败的分类（60000038）：页面按真实原因显示标题。
/// 此前页面对任何错误都写死「未连接」，枚举失败与无卡也被误标。
enum WalletScanErrorKind {
    case lease, list, io, noCards, other
}

/// Wallet card state, trimmed from Facet's AppModel (the self-test
/// hooks and the other tools' state were not transplanted; respring
/// moved to FacetModuleModel).
@MainActor
final class FacetWalletModel: ObservableObject {
    @Published var cards: [WalletCard] = []
    @Published var backups: [BackupEntry] = []
    @Published var errorText: String?
    @Published var errorKind: WalletScanErrorKind?
    @Published var alertMessage: String?
    @Published var log: [String] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var diagnostics = ""

    /// Decoded card thumbnails, filled once per scan (see
    /// `rescan()`). List rows and the detail hero read the
    /// decoded image back from here; their bodies must never
    /// run `UIImage(data:)` on the thumbnail bytes again —
    /// that re-decoded the same bytes on every render.
    let thumbnailCache = PreviewImageCache(maxCount: 48, maxDecodedBytes: 32 * 1024 * 1024)

    /// The decoded thumbnail for a card, or nil when the scan
    /// produced no thumbnail for it (placeholder territory).
    func thumbnailImage(for card: WalletCard) -> UIImage? {
        thumbnailCache.image(for: WalletThumbnailKey(card))
    }

    var cardsRoot: String? { CardStore.shared.cardsRoot }
    var accessMethod: String { CardStore.shared.accessMethod }

    func rescan(showSpinner: Bool = true) async {
        // Entry .task, toolbar refresh and post-write rescans can
        // overlap; two detached scans racing the shared store
        // crashed the page on entry. One scan at a time.
        guard !busy else { return }
        if showSpinner { busy = true; busyTitle = L("Scanning Wallet…") }
        defer { busy = false }
        let store = CardStore.shared
        // Deadline discipline (60000017): the wallet page is the
        // shape that first hung on a stalled channel call; every
        // detached wait here now has an overall deadline.
        let result: Result<[WalletCard], Error> = await WorkDeadline.runResult(
            stage: L("Scanning Wallet…"), seconds: 30) {
            do { return .success(try store.scan()) } catch { return .failure(error) }
        }
        switch result {
        case .success(let cards):
            // Decode every thumbnail once, off the main thread,
            // and store the decoded images BEFORE publishing the
            // cards (the CustomizationModel.loadPreviews pattern):
            // the render that follows always finds the image in
            // the cache, so no view body ever decodes.
            let decoded = await Task.detached(priority: .userInitiated) {
                cards.compactMap { card -> (WalletThumbnailKey, UIImage)? in
                    guard let data = card.thumbnailPNG,
                          let image = UIImage(data: data) else { return nil }
                    return (WalletThumbnailKey(card), image)
                }
            }.value
            for (key, image) in decoded {
                thumbnailCache.store(image, for: key)
            }
            self.cards = cards
            self.errorText = nil
            self.errorKind = nil
            FacetLog.shared.append("[wallet] scan: \(cards.count) cards via \(store.accessMethod)")
        case .failure(let error):
            self.errorText = error.localizedDescription
            if let storeError = error as? CardStoreError {
                switch storeError {
                case .lease: self.errorKind = .lease
                case .list: self.errorKind = .list
                case .io: self.errorKind = .io
                case .noCards: self.errorKind = .noCards
                }
            } else {
                self.errorKind = .other
            }
            FacetLog.shared.append("[wallet] scan failed: \(error.localizedDescription)")
        }
        if case .success(let list) = await WorkDeadline.run(
            stage: L("Scanning Wallet…"), seconds: 30, { store.backups() }) {
            backups = list
        } else if errorText == nil {
            // The backups sub-scan failing must not look like
            // "this card has no backups": say the list itself
            // could not be read (an existing card-scan error
            // takes precedence and already explains more).
            errorText = LilaCopy.localized("备份列表读取失败或超时，暂时无法确认这张卡有没有备份。",
                                           "The backup list failed to load or timed out, so whether this card has backups is unknown right now.")
            errorKind = .io
        }
    }

    func apply(pngData: Data, to card: WalletCard) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Writing") + " \(card.displayName)…"
        log = []
        let collector = LineCollector(tag: "wallet")
        let store = CardStore.shared
        let result: Result<CardStore.ApplyResult, Error> = await WorkDeadline.runResult(
            stage: busyTitle, seconds: 60) {
            do {
                return .success(try store.apply(pngData: pngData, to: card, log: { collector.add($0) }))
            } catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }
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

    /// Applies one artwork to EVERY scanned card, one at a time
    /// (each card keeps its own backup + cache invalidation via
    /// the normal single-card path). Failures are counted and
    /// named, never hidden behind a blanket success.
    func applyToAll(pngData: Data) async {
        guard !busy, !cards.isEmpty else { return }
        busy = true
        busyTitle = L("Writing") + "…"
        log = []
        let collector = LineCollector(tag: "wallet")
        let store = CardStore.shared
        let targets = cards
        let result: Result<(applied: Int, failed: [String]), Error> = await WorkDeadline.runResult(
            stage: busyTitle, seconds: 120) {
            var applied = 0
            var failed: [String] = []
            for card in targets {
                do {
                    _ = try store.apply(pngData: pngData, to: card, log: { collector.add($0) })
                    applied += 1
                } catch {
                    failed.append(card.displayName)
                    collector.add("[Err] \(card.displayName): \(error.localizedDescription)")
                }
            }
            return .success((applied, failed))
        }
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let outcome):
            if outcome.failed.isEmpty {
                alertMessage = LilaCopy.localized(
                    "已把卡面应用到全部 \(outcome.applied) 张卡。强退钱包重开即可刷新。",
                    "Applied the card face to all \(outcome.applied) cards. Force-quit Wallet and reopen it to refresh.")
            } else {
                alertMessage = LilaCopy.localized(
                    "已应用 \(outcome.applied) 张；失败 \(outcome.failed.count) 张：\(outcome.failed.joined(separator: "、"))。",
                    "Applied to \(outcome.applied) card(s); failed on \(outcome.failed.count): \(outcome.failed.joined(separator: ", ")).")
            }
        case .failure(let error):
            alertMessage = L("Failed:") + " " + error.localizedDescription
        }
        await rescan(showSpinner: false)
    }

    /// Decoded backup thumbnails, keyed by backup id (backup
    /// contents never change once written).
    private var backupThumbnailCache: [String: UIImage] = [:]

    func backupThumbnailImage(for entry: BackupEntry) -> UIImage? {
        if let cached = backupThumbnailCache[entry.id] { return cached }
        guard let data = entry.thumbnailPNG, let image = UIImage(data: data) else { return nil }
        backupThumbnailCache[entry.id] = image
        return image
    }

    /// Full-size artwork stored in one backup, for the backups
    /// page preview (line H, GAP-A1). Loaded off the main
    /// thread with a deadline, like the live-card variant.
    func loadBackupFullArtwork(for entry: BackupEntry) async -> UIImage? {
        let store = CardStore.shared
        let result = await WorkDeadline.run(
            stage: L("Scanning Wallet…"), seconds: 30) {
            store.backupFullArtwork(for: entry)
        }
        guard case .success(let data?) = result else { return nil }
        return UIImage(data: data)
    }

    /// Full-size current artwork for one card (preview / export),
    /// loaded off the main thread with a deadline.
    func loadFullArtwork(for card: WalletCard) async -> UIImage? {
        let store = CardStore.shared
        let result = await WorkDeadline.run(
            stage: L("Scanning Wallet…"), seconds: 30) {
            store.fullArtwork(for: card)
        }
        guard case .success(let data?) = result else { return nil }
        return Skins.image(fromArt: data)
    }

    func restore(_ entry: BackupEntry) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring") + " \(entry.cardName)…"
        log = []
        let collector = LineCollector(tag: "backups")
        let store = CardStore.shared
        let result: Result<Int, Error> = await WorkDeadline.runResult(
            stage: busyTitle, seconds: 60) {
            do { return .success(try store.restore(backupID: entry.id, log: { collector.add($0) })) }
            catch {
                collector.add("[Err] \(error.localizedDescription)")
                return .failure(error)
            }
        }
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
        if case .success(let text) = await WorkDeadline.run(
            stage: busyTitle, seconds: 30, { CardStore.shared.diagnostics() }) {
            diagnostics = text
        }
        busy = false
    }
}

/// Aurora host for one Facet tool page: availability gate first,
/// then the tool with the shared models injected, plus the NeoSpring
/// respring cover the tools request through FacetModuleModel.
struct FacetToolHost<Content: View>: View {
    let title: String
    /// The tool's own target directory, probed for THIS tool's
    /// gate (60000009, F-08). Defaults to the module probe path
    /// (status-bar / icon tools); the badge and wallet hosts pass
    /// their own targets (FrontBoard / Passes).
    var probePath: String = FacetModuleModel.defaultProbePath
    @ViewBuilder var content: () -> Content

    @ObservedObject private var module = FacetModuleModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showTokenImport = false
    @State private var autoImportHint: String?
    @AppStorage(RefreshSpringBoardRequest.key) private var respringRequest = ""

    var body: some View {
        Group {
            // UI tests run where no Facet channel can exist
            // (simulator, no hotd0g): the gate would replace the
            // tool with its unavailable state and the page's own
            // controls could never be exercised. Render the tool
            // there, the same precedent as the popup suppression
            // via LilaUITesting; the availability logic itself
            // stays covered by the module's unit tests, and real
            // devices keep the gate.
            if LilaUITesting.isActive {
                content()
                    .environmentObject(module)
                    .environmentObject(module.statusBar)
                    .environmentObject(module.iconTheme)
                    .environmentObject(module.badges)
                    .environmentObject(module.wallet)
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
            switch module.availability(for: probePath) {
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
                    Text(autoImportHint ?? reason)
                } actions: {
                    Button(L("Retry")) { module.probeTool(path: probePath, force: true) }
                        .buttonStyle(.borderedProminent)
                    // The paste-a-token remedy only exists for
                    // the random-bundle tier. Direct signings
                    // (wildcard / bound-bundle / free-dev) grant
                    // through the shim itself — offering them a
                    // token import as the fix sends them on a
                    // detour that cannot change the outcome.
                    // 60000009 (F-17): the .unread tier no longer
                    // gets the button either — its own failure
                    // text says the tier cannot be determined and
                    // points at the Signing Checkup page; showing
                    // a token remedy next to it contradicted that.
                    if FacetAccessTier.current == .tokenRequired {
                        Button(L("Paste Sandbox Token (blobswap)")) { showTokenImport = true }
                            .buttonStyle(.bordered)
                    }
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
        }
        .lilaPageBackground()
        .sheet(isPresented: $showTokenImport) {
            FacetTokenImportView()
                .environmentObject(module)
        }
        .task { module.probeTool(path: probePath) }
        .onAppear { autoImportIfNeeded() }
        // The probe usually finishes after onAppear: when the
        // verdict lands on unavailable, the clipboard
        // auto-import gets its chance then, not only on the
        // next foreground.
        .onChange(of: module.toolAvailability[probePath]) { _, _ in
            autoImportIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { autoImportIfNeeded() }
        }
        .onChange(of: respringRequest) { _, newValue in
            // Refresh SpringBoard / Clear Badges & Respring shortcut
            // intents post this request; NeoSpring is a presented
            // view technique, so the host performs it here.
            if !newValue.isEmpty { module.respring() }
        }
        .fullScreenCover(isPresented: $module.isRespringing) {
            NeoSpringView()
        }
    }

    /// Silent background recognition: only while access is
    /// unavailable (no usable token yet). Success re-probes via
    /// importSandboxTokens and the gate flips to the tool with
    /// no dialog; failure replaces the hint with the reason.
    private func autoImportIfNeeded() {
        guard case .unavailable = module.availability(for: probePath) else { return }
        if case .failed(let message) =
            module.autoImportTokenFromClipboard() {
            autoImportHint = message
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
    @Environment(\.scenePhase) private var scenePhase

    @State private var tokenText = ""
    @State private var resultText: String?
    @State private var autoImportOn = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $autoImportOn) {
                        Text(LilaCopy.localized(
                            "自动识别剪贴板令牌",
                            "Auto-detect clipboard token"))
                    }
                    .onChange(of: autoImportOn) { _, on in
                        module.tokenAutoImportEnabled = on
                        if on { runAutoImport() }
                    }
                    // Direct download of the unsigned LilaShift token
                    // helper from its official release assets (same link
                    // as the tutorial at fafa888.uk/tutorial/#token).
                    Link(destination: URL(string: "https://fafa888.uk/assets/token-helper/LilaShiftTokenHelper-1.0.5-unsigned.ipa")!) {
                        Label(
                            LilaCopy.localized(
                                "下载紫序令牌助手（未签名）",
                                "Download the LilaShift token helper (unsigned)"),
                            systemImage: "arrow.down.circle")
                    }
                    Text(LilaCopy.localized(
                        "下载后用你自己的证书签名安装：包名改成证书绑定的包名，证书须带 Siri 权限，免费 Apple ID 不行。装好后打开助手生成令牌，点「复制全部令牌并打开紫序」，切回紫序后自动导入。",
                        "Sign it with your own certificate before installing: change the bundle ID to the one bound to your certificate, which must carry the Siri entitlement — a free Apple ID will not work. Then open the helper, generate the tokens, tap copy-all-and-open-LilaShift, and they import automatically when you switch back."))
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
                autoImportOn = module.tokenAutoImportEnabled
                runAutoImport()
            }
            .onChange(of: scenePhase) { _, phase in
                // User minted + copied in the helper, then
                // switched back: recognise silently.
                if phase == .active { runAutoImport() }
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
                                "令牌格式正确，但已被系统拒绝（错误 \(outcome.lastErrno)）：这是旧令牌，重启后已失效。回紫序令牌助手先重新生成，再复制新令牌导入，不要直接复制旧令牌。",
                                "The token is well-formed but the system rejected it (error \(outcome.lastErrno)): it is a stale token from before the last reboot. In the LilaShift token helper generate a fresh token first, then copy and import the new one.")
                        } else {
                            resultText = LilaCopy.localized("未找到有效令牌。请从紫序令牌助手复制完整令牌文本后重试。", "No valid token found. Copy the full token text from the LilaShift token helper and try again.")
                        }
                    }
                    .disabled(tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    /// Success stays quiet (one light line, no dialog); only a
    /// failed recognition prompts with the reason and next step.
    private func runAutoImport() {
        switch module.autoImportTokenFromClipboard() {
        case .silent:
            break
        case .imported(let count):
            resultText = LilaCopy.localized(
                "已自动识别并导入 \(count) 个令牌，正在重新检查访问…",
                "Auto-detected and imported \(count) token(s). Checking access again…")
        case .failed(let message):
            resultText = message
        }
    }
}
