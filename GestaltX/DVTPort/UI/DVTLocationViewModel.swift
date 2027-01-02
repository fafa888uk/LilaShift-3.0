// SPDX-License-Identifier: GPL-3.0-only
// DVT destination-page view model (implementer two).
//
// Owns the UI state for the DVT route: the LocalDevVPN gate
// (M12), the iOS 27+ pairing flow (M7/M8), the DVT session
// (M6/M9–M13) and the per-mechanism four-state list (M16).
// The engine files (`GestaltX/DVTPort/Core/`) own the protocol;
// this file only drives them and renders their states — it
// never invents a state the engine did not report.
//
// DVT IS THE ONLY VIRTUAL-LOCATION ROUTE
// ---------------------------------------
// The Reloc MFi route retired in 5.1.2 stage 2, so there is no
// second session to coexist with and no coexistence check: this
// view model no longer reads any Reloc state, and the page no
// longer warns about a Reloc session running. The shared
// favorites list, GPX codec and place search it reuses live in
// `GestaltX/LocationShared/` (ported from Reloc, AGPL-3.0-only).
//
// HONESTY GAPS CARRIED FROM THE ENGINE
// ------------------------------------
// - G-1: every `accept` generates a FRESH host identity; a
//   re-pairing repeats the whole Settings flow. The pairing
//   sheet says so; nothing here implies "one-tap reconnect".
// - G-2: the RSD handshake UUID is only recorded to the
//   Keychain for future use; no FFI setter exists, so the
//   value on the wire today is the library's own default.
// - U-A (closed by fix14, 5.1.1): the pairing broadcast no
//   longer uses the Rust `mdns-sd` crate — the split accept
//   publishes with `NetService` (mDNSResponder), and the
//   listening port is Swift-owned, so the broadcast and the
//   port are both observable and logged (D1/D2).
// - U-B: the iOS 27.0.1 reset window is unverified; keep-alive
//   is the most conservative public precedent (5 s). The page
//   never presents 5 s as a measured value.
import Combine
import CoreLocation
import Foundation
import MapKit
import NetworkExtension
import SwiftUI

/// The DVT page's view model: one app-wide instance (see
/// `GestaltXApp`, which injects `.shared`).
@MainActor
final class DVTLocationViewModel: ObservableObject {
    static let shared = DVTLocationViewModel()

    // MARK: - VPN gate (M12)

    /// The tunnel state, as the double probe reports it.
    enum VPNState: Equatable {
        case unknown
        case checking
        case connected
        /// The probe ran and the tunnel is not up. The payload
        /// is the probe's own verdict, so the copy can say
        /// "interface up but RSD silent" instead of "VPN off".
        case notConnected(DVTVPNProbe.Result)
        /// `localdevvpn://` could not be opened at all. Weak
        /// signal (audit U-12): the copy must also tell the
        /// user to open LocalDevVPN by hand if it is installed.
        case notInstalled
    }

    @Published private(set) var vpnState: VPNState = .unknown
    @Published private(set) var vpnChecking = false
    /// True between "user tapped Go to LocalDevVPN" and the
    /// next foreground return: only then does the foreground
    /// hook run a probe.
    @Published private(set) var awaitingVPNReturn = false
    /// The launch-prompt card on the DVT page. The switch below
    /// only controls whether this prompt appears; it never
    /// fires the URL scheme or an App Intent by itself.
    @Published var showVPNPrompt = false
    @AppStorage("LilaShift.dvt.promptVPNOnLaunch") var promptVPNOnLaunch = false
    /// Selected tunnel-jump app (WrapPin-style picker). The
    /// picker writes the raw value through this storage; the
    /// effective provider is `tunnelApp`, which resolves a
    /// never-touched picker to the package default instead of
    /// a fixed one (see DVTTunnelApp.resolve).
    @AppStorage(DVTTunnelApp.defaultsKey) var tunnelAppRaw = DVTTunnelApp.localDevVPN.rawValue
    /// True when this package bundles the packet-tunnel
    /// extension (the Full package). Free packages strip the
    /// extension at packaging time, so its presence is the
    /// package-type signal — the same probe startBuiltInLoopback
    /// uses before it will start the tunnel.
    static var packageHasTunnelExtension: Bool { NetworkHubTunnelController.providerIdentifier != nil }
    var tunnelApp: DVTTunnelApp {
        DVTTunnelApp.effective(preferred: preferredTunnelApp, loopback: loopbackStatus)
    }
    private var preferredTunnelApp: DVTTunnelApp {
        DVTTunnelApp.resolve(
            storedRawValue: UserDefaults.standard.string(forKey: DVTTunnelApp.defaultsKey),
            hasTunnelExtension: Self.packageHasTunnelExtension)
    }
    @Published private(set) var tunnelMessage: String?
    /// One-line diagnostic summary of the last channel check:
    /// which stage stopped (probe / discovery / pair-verify),
    /// the ports involved, and the raw engine error when the
    /// verify stage produced one. Rendered under the "last
    /// checked" line so a real-device failure names its cause
    /// instead of repeating the generic hint. Non-secret by
    /// construction (ports and error codes only).
    @Published private(set) var lastCheckDetail: String?
    /// Stage progress of the check currently running: which
    /// probe stage is active and, for the port scan, how far
    /// it has got. The probe is hard-bounded (45 s) but a dead
    /// path legitimately spends much of it in the fallbacks;
    /// without this line the page showed one static "checking"
    /// text for the whole run and a bounded check read as an
    /// endless spinner (real-device report, 2027-01-03).
    /// Cleared when the check settles.
    @Published private(set) var probeProgress: String?
    @Published private(set) var loopbackStatus: NEVPNStatus?
    private var verifiedProvider: DVTTunnelApp?
    private var recheckAfterTransition = false
    private var observedLoopbackChange: Task<Void, Never>?

    var evidence: DVTChannelEvidence {
        DVTChannelEvidence.status(system: tunnelApp == .builtIn ? (loopbackStatus ?? .invalid) : nil,
                                  service: vpnState == .connected,
                                  verified: pairingConfirmedAt != nil && verifiedProvider == tunnelApp)
    }
    var channelReady: Bool {
        evidence == .ready && pairingState == .paired && !vpnChecking && !loopbackStarting && !pairingActive
    }

    var recoveryHint: String {
        guard tunnelApp == .builtIn else {
            return LilaCopy.localized("核对所选通道「\(tunnelApp.displayName)」，再点重新检查。",
                                      "Check the selected tunnel (\(tunnelApp.displayName)) and retry.")
        }
        if let tunnelMessage { return tunnelMessage }
        if vpnChecking || loopbackStarting { return LilaCopy.localized("正在验证内置回环和配对…", "Verifying loopback and pairing…") }
        switch evidence {
        case .off: return LilaCopy.localized("在本页启动紫序内置回环，再检查本机服务。", "Start built-in loopback here and check the local service.")
        case .changing: return LilaCopy.localized("请等待系统确认回环连接，再检查本机服务。", "Wait for iOS to finish connecting, then recheck.")
        case .needsService: return LilaCopy.localized("解锁设备，核对本地网络权限，点「重新检查」。无需再打开其他 VPN。",
                                                      "Unlock, check Local Network permission and recheck. No second VPN is needed.")
        case .needsPairing:
            if let lastError, lastError != .vpnUnreachable { return L(lastError.recoveryKey) }
            return LilaCopy.localized("请先完成本机配对，再重新检查。", "Pair this device, then check again.")
        case .ready: return LilaCopy.localized("内置回环与本机配对均已验证。", "Loopback and local pairing verified.")
        }
    }

    /// A route update or stop can fail between two status notifications.
    /// Never reuse the last ready label or name an unrelated VPN in this case.
    private func movementHint(for error: DVTError) -> String {
        guard error == .vpnUnreachable else { return L(error.messageKey) }
        setMechanism(error.status())
        return tunnelApp.serviceInterruption
    }

    private func updateLoopbackStatus(_ status: NEVPNStatus?) {
        loopbackStatus = status
        localTunnelActive = status.map { HubVPNProfiles.running($0) } ?? false
        if status != .connected { pairingConfirmedAt = nil; verifiedProvider = nil }
    }

    func selectTunnel(_ app: DVTTunnelApp) {
        guard !vpnChecking, !sessionPhase.isLive, !sessionPhase.isBusy, !loopbackStarting, !pairingActive else { return }
        if localTunnelActive && app != .builtIn {
            tunnelMessage = LilaCopy.localized("切换前请先断开内置回环。", "Disconnect the built-in loopback before switching.")
            return
        }
        DVTTunnelApp.noteUserSelection()
        tunnelAppRaw = app.rawValue
        updateLoopbackStatus(nil)
        vpnState = .unknown
        tunnelMessage = nil
        lastCheckDetail = nil
        awaitingVPNReturn = false
        showVPNPrompt = false
        mechanisms.removeAll { $0.mechanism == .m12VPNReturnRecheck || $0.mechanism == .m6PairVerify }
        if lastError == .vpnUnreachable { lastError = nil }
        Task { await checkVPN() }
    }

    func observeLoopbackChange() {
        guard Self.packageHasTunnelExtension, !loopbackStarting, !sessionPhase.isLive,
              !sessionPhase.isBusy, !pairingActive else { return }
        observedLoopbackChange?.cancel()
        observedLoopbackChange = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, !Task.isCancelled, !self.loopbackStarting,
                  let status = try? await BuiltInLoopback.status(),
                  !Task.isCancelled, !self.loopbackStarting, !self.sessionPhase.isBusy,
                  !self.sessionPhase.isLive, !self.pairingActive, status != self.loopbackStatus,
                  self.tunnelApp == .builtIn || HubVPNProfiles.running(status) else { return }
            // Notifications while verifying must not cancel the active check.
            self.observedLoopbackChange = nil
            if self.vpnChecking { self.recheckAfterTransition = true; return }
            await self.checkVPN()
        }
    }

    func endChannelObservation() {
        observedLoopbackChange?.cancel()
        observedLoopbackChange = nil
        recheckAfterTransition = false
    }

    @Published private(set) var loopbackStarting = false
    @Published private(set) var localTunnelActive = false
    @Published private(set) var pairingConfirmedAt: Date?
    @Published private(set) var lastTunnelCheck: Date?
    /// EMP responder state line (Shadowrocket/WireGuard route).
    @Published private(set) var empMessage: String?
    private var hasPromptedThisLaunch = false

    // MARK: - Pairing (M6/M7/M8)

    enum PairingState: Equatable {
        case unknown
        case none
        case paired
    }

    @Published private(set) var pairingState: PairingState = .unknown
    /// "Name · Model" of the paired peer, if known.
    @Published private(set) var pairedDeviceDescription: String?
    @Published private(set) var pairingCode: String?
    @Published private(set) var pairingSecondsRemaining: TimeInterval = 0
    @Published private(set) var pairingActive = false
    /// The pairing phase (fix14, F): waiting / connected /
    /// unresponsive / timed-out-with-stage. The sheet renders
    /// each with its own copy.
    @Published private(set) var pairingPhase: DVTPairingPhase = .idle
    /// True when notification banners were refused for this
    /// attempt (fix14, C): the sheet must say the banner is
    /// unavailable and point at the in-app code / clipboard.
    @Published private(set) var pairingNotificationUnavailable = false
    /// True while a retry is refused because the previous
    /// attempt's FFI accept has not returned yet (fix14, E).
    @Published private(set) var pairingRetryBlocked = false
    /// Snapshot of the pairing diagnostics for the sheet
    /// (fix14, D). Refreshed on every pairing event.
    @Published private(set) var pairingDiagnostics: [DVTPairingDiagnosticEvent] = []
    /// The exported diagnostics file, for the ShareLink in the
    /// pairing sheet (fix14, D).
    @Published var diagnosticsExportURL: URL?
    @Published var pairingSheetShown = false

    // MARK: - Session (M9–M13)

    /// The UI-visible session phase. Errors live in
    /// `lastError` so the phase enum stays `Equatable` and the
    /// mechanism list stays the single source for the reason.
    enum SessionPhase: Equatable {
        case idle
        case verifying
        case connecting
        case handshaking
        case openingChannel
        case simulating
        case clearing
        case disconnected
        case failed
        /// The session is rebuilding after a disconnect: the
        /// automatic once-only rebuild (M13) or a manual rebuild.
        /// A fresh start never shows this phase (see
        /// `startSimulation`, which clears
        /// `recoveringAfterDisconnect` first).
        case recovering

        var isLive: Bool { self == .simulating }

        // Confirmation is evidence for the live session only.
        // A late provider callback cannot make an ended session look verified.
        func visibleConfirmation(_ last: DVTSession.ConfirmationState?) -> DVTSession.ConfirmationState? {
            isLive ? last : nil
        }

        var isBusy: Bool {
            switch self {
            case .verifying, .connecting, .handshaking, .openingChannel, .clearing, .recovering:
                return true
            default:
                return false
            }
        }
    }

    @Published private(set) var sessionPhase: SessionPhase = .idle
    @Published private(set) var lastError: DVTError?
    @Published private(set) var confirmation: DVTSession.ConfirmationState?
    @Published private(set) var confirmedAt: Date?
    @Published private(set) var simulationStartedAt: Date?
    /// True after the session reported `.disconnected` (or a
    /// manual rebuild started) until the next terminal phase.
    /// While true, a busy engine state is a rebuild in flight,
    /// shown as `.recovering` instead of a fresh "verifying" /
    /// "connecting" pass (stage 7, §8.4: the §3.2 "定位恢复中"
    /// state). Cleared by a fresh start, a stop, and every
    /// terminal state, so a later fresh start never reads as a
    /// recovery.
    private var recoveringAfterDisconnect = false
    /// One entry per mechanism that has reported (M16). Kept
    /// in M1–M16 order for a stable list.
    @Published private(set) var mechanisms: [DVTMechanismStatus] = []

    // MARK: - Coordinate, search, favorites

    @Published var selectedCoordinate: CLLocationCoordinate2D?
    /// Altitude of the selected pin. A single-point GPX import
    /// carries its own elevation (e.g. 888 m); dropping it here
    /// silently rewrote the export to the 10 m default.
    @Published private(set) var selectedAltitude = 10.0
    @Published var selectedPlaceName: String = ""
    @Published private(set) var favorites: [FavoriteLocation] = []
    /// Stored favorites existed but failed to decode on the
    /// last refresh; the page shows the recovery note for it.
    @Published private(set) var favoritesCorrupted = false
    /// One private export per request. The map never shares a file
    /// prepared from a previous selection.
    @Published private(set) var gpxExport: TemporaryExport?
    @Published private(set) var gpxBusy = false
    @Published private(set) var importedGPXID: UUID?
    private var gpxTask: Task<Void, Never>?
    /// Bumped whenever the data behind a prepared export changes,
    /// so an export generated from older speed/mode/coordinate
    /// state is discarded instead of shared as current.
    private var gpxExportGeneration = 0
    /// Token of the latest GPX import; a superseded import's
    /// result is dropped instead of replacing the current route.
    private var gpxImportToken = UUID()
    /// Suppresses the mode-change handler while an invalid live
    /// switch is being reverted to the previous mode.
    private var revertingMotionMode = false
    /// Bumped by every route seek so an in-flight movement tick
    /// cannot overwrite the scrubbed position when it lands.
    private var routeSeekGeneration = 0
    private var routeWaypoints: [RouteWaypoint] = []
    private(set) var previewSegments: [RouteGeometry.PreviewSegment] = []
    private(set) var previewDistance = 0.0
    private(set) var previewIsPartial = false
    /// A short GPX import/export notice (route rejected, parse
    /// error). `nil` means no notice.
    @Published var gpxMessage: String?

    // MARK: - Engine handles

    private let pairingStore = DVTPairingStore()
    private lazy var pairableHost = DVTPairableHost(pairingStore: pairingStore)
    private var session: DVTSession?
    private var statePollTask: Task<Void, Never>?
    private var confirmationTask: Task<Void, Never>?
    private var pairingDisplayCountdown: DVTCountdown?

    init() {
        DVTTunnelApp.migrateLegacyDefaultIfNeeded(
            hasTunnelExtension: Self.packageHasTunnelExtension)
    }

    // MARK: - Refresh (called from the page's onAppear)

    func refreshAll() {
        if !sessionPhase.isLive && !sessionPhase.isBusy && !vpnChecking { refreshPairingState() }
        refreshFavorites()
    }

    /// Re-reads the stored pairing record only. A verification
    /// earned earlier (`pairingConfirmedAt`) is evidence, not a
    /// display cache: a plain refresh — the page reappearing —
    /// must not throw it away, or the channel drops from ready
    /// back to "verify pairing" every time the user leaves and
    /// returns. The evidence dies only with the record it was
    /// earned against, which is the one change this re-read can
    /// itself observe; every other invalidation (tunnel switch
    /// or drop, a fresh check, a new pairing, forgetting the
    /// record, a failed recheck) clears it at its own site.
    func refreshPairingState() {
        do {
            guard try pairingStore.hasPairingFile() else {
                pairingState = .none
                pairedDeviceDescription = nil
                pairingConfirmedAt = nil
                verifiedProvider = nil
                return
            }
            pairingState = .paired
            if let peer = try pairingStore.loadPeerDevice(), !peer.name.isEmpty {
                pairedDeviceDescription = peer.model.isEmpty
                    ? peer.name
                    : "\(peer.name) · \(peer.model)"
            } else {
                pairedDeviceDescription = nil
            }
        } catch {
            // A Keychain failure is infrastructure, not a
            // pairing state: report "unknown", never "invalid".
            pairingState = .unknown
            pairedDeviceDescription = nil
        }
    }

    func refreshFavorites() {
        switch FavoriteLocationStore().loadFavoritesResult() {
        case .stored(let stored):
            favorites = stored
            favoritesCorrupted = false
        case .firstUse:
            favorites = FavoriteLocationStore().loadFavorites()
            favoritesCorrupted = false
        case .corrupted:
            // Stored favorites exist but no longer decode:
            // show an empty list plus the failure, never the
            // starter examples posing as the user's own, and
            // never let a later save silently overwrite the
            // preserved corrupt copy without the user acting.
            favorites = []
            favoritesCorrupted = true
        }
    }

    // MARK: - VPN gate

    /// Runs the double probe (Layer A + B, 6 s budget) and,
    /// when it passes, the M12 pair-verify gate. Skipped while
    /// a session is live: probing must not disturb it.
    func checkVPN() async {
        guard !vpnChecking, !sessionPhase.isLive, !sessionPhase.isBusy, !pairingActive else { return }
        vpnChecking = true
        pairingConfirmedAt = nil
        verifiedProvider = nil
        tunnelMessage = nil
        lastCheckDetail = nil
        vpnState = .checking
        if lastError == .vpnUnreachable { lastError = nil }
        mechanisms.removeAll { $0.mechanism == .m12VPNReturnRecheck || $0.mechanism == .m6PairVerify }
        defer {
            if Task.isCancelled || vpnState == .checking {
                vpnState = .unknown
                pairingConfirmedAt = nil
                verifiedProvider = nil
            }
            vpnChecking = false
            probeProgress = nil
            if recheckAfterTransition {
                recheckAfterTransition = false
                if !Task.isCancelled { Task { [weak self] in await self?.checkVPN() } }
            }
        }
        // The user may have switched the already-saved profile on in Settings
        // while a previous version still remembers a third-party tunnel.
        if Self.packageHasTunnelExtension, preferredTunnelApp != .builtIn {
            let actual = try? await BuiltInLoopback.status()
            guard !Task.isCancelled else { return }
            updateLoopbackStatus(actual)
        }
        let provider = tunnelApp
        if tunnelApp == .shadowrocket {
            startEMPResponder()
        } else {
            // The responder only serves the Shadowrocket /
            // WireGuard-config routes; on any other tunnel app
            // it must not keep the 51820 listener alive.
            EMPServer.shared.stop()
            empMessage = nil
        }
        if provider == .builtIn {
            do {
                let state = try await BuiltInLoopback.settledStatus()
                guard !Task.isCancelled, tunnelApp == provider else { vpnState = .unknown; return }
                updateLoopbackStatus(state)
                if state != .connected {
                    lastTunnelCheck = Date()
                    vpnState = .notConnected(.noInterface)
                    return
                }
                showVPNPrompt = false
            } catch {
                updateLoopbackStatus(nil)
                vpnState = .unknown
                if !Task.isCancelled { tunnelMessage = BuiltInLoopback.describe(error) }
                return
            }
        } else { updateLoopbackStatus(nil) }
        let report = await DVTVPNProbe.probeCombinedDetailed(
            onProgress: makeProbeProgressHandler())
        let result = report.result
        guard !Task.isCancelled, provider == tunnelApp else { vpnState = .unknown; return }
        lastTunnelCheck = Date()
        if provider == .builtIn {
            do {
                let latest = try await BuiltInLoopback.status()
                guard !Task.isCancelled, provider == tunnelApp else { vpnState = .unknown; return }
                updateLoopbackStatus(latest)
                guard latest == .connected else { vpnState = .notConnected(.noInterface); return }
            } catch {
                updateLoopbackStatus(nil)
                vpnState = .unknown
                tunnelMessage = BuiltInLoopback.describe(error)
                return
            }
        }
        switch result {
        case .connected:
            tunnelMessage = nil
            vpnState = .connected
            setMechanism(DVTMechanismStatus(
                mechanism: .m12VPNReturnRecheck, outcome: .success,
                messageKey: "dvt.mechanism.vpn_ok",
                recoveryKey: "dvt.mechanism.vpn_ok", underlying: nil))
            showVPNPrompt = false
            await verifyPairingGate(provider: provider, probeReport: report)
        case let failure:
            vpnState = .notConnected(provider == .builtIn ? .interfaceOnly : failure)
            lastCheckDetail = Self.probeFailureDetail(report)
            setMechanism(DVTMechanismStatus(
                mechanism: .m12VPNReturnRecheck, outcome: .failed,
                messageKey: DVTStrings.Error.vpnUnreachable,
                recoveryKey: DVTStrings.Recovery.vpnUnreachable, underlying: nil))
        }
    }

    /// The probe's progress callback, bound to this view
    /// model: each stage update is rendered to its line and
    /// published on the main actor. The probe runs off-actor,
    /// so the hop is explicit; progress is cosmetic, so a
    /// slightly reordered line is acceptable.
    private func makeProbeProgressHandler() -> @Sendable (DVTVPNProbe.Progress) -> Void {
        { [weak self] progress in
            let text = Self.probeProgressText(progress)
            Task { @MainActor [weak self] in self?.probeProgress = text }
        }
    }

    /// The progress line for one probe stage, in the page's
    /// existing status wording: which stage is running and,
    /// for the two multi-port stages, how far it has got.
    /// Pure — a function of the stage and the copy constants
    /// only — so it is nonisolated: the probe's @Sendable
    /// progress handler renders the line off-actor and hops
    /// to the main actor only to publish it.
    private nonisolated static func probeProgressText(_ progress: DVTVPNProbe.Progress) -> String {
        switch progress {
        case .polling:
            return LilaCopy.localized(
                "正在尝试已存端口…", "Trying the saved port…")
        case .discovering:
            return LilaCopy.localized(
                "正在广播搜索本机服务…", "Browsing for the local service…")
        case let .probingDiscovered(done, total):
            return LilaCopy.localized(
                "正在验证发现的端口（\(done)/\(total)）…",
                "Verifying discovered ports (\(done)/\(total))…")
        case let .scanning(done, total):
            return LilaCopy.localized(
                "正在扫描端口（\(done)/\(total)）…",
                "Scanning ports (\(done)/\(total))…")
        }
    }

    /// The diagnostic line for a probe-stage failure: which
    /// ports were dialled and what the discovery round found,
    /// so "service not responding" stops being the whole story.
    private static func probeFailureDetail(_ report: DVTVPNProbe.ProbeReport) -> String {
        let ports = report.attemptedPorts.map { String($0) }.joined(separator: "、")
        var detail = LilaCopy.localized(
            "诊断：探测阶段 · 端口 \(ports) 无应答",
            "Diagnostics: probe stage · no answer on port(s) \(ports)")
        if report.discoveryRan {
            if report.discoveredCandidates.isEmpty {
                detail += LilaCopy.localized(
                    " · 服务发现未找到候选端口（本机服务可能未广播）",
                    " · discovery found no candidate port (the local service may not be advertising)")
            } else {
                let found = report.discoveredCandidates.map { String($0) }.joined(separator: "、")
                detail += LilaCopy.localized(
                    " · 服务发现候选 \(found) 均无应答",
                    " · discovery candidate(s) \(found) did not answer either")
            }
        }
        if let bounds = report.scanBounds {
            if report.deadlineExceeded {
                detail += LilaCopy.localized(
                    " · 端口扫描超时未完成（已覆盖 \(bounds.lowerBound)-\(bounds.upperBound)）",
                    " · the port scan ran out of time (covered \(bounds.lowerBound)-\(bounds.upperBound))")
            } else {
                detail += LilaCopy.localized(
                    " · 端口扫描 \(bounds.lowerBound)-\(bounds.upperBound) 均无应答",
                    " · port scan \(bounds.lowerBound)-\(bounds.upperBound) found no answer")
            }
        } else if report.deadlineExceeded {
            detail += LilaCopy.localized(
                " · 检查超时未完成", " · the check ran out of time")
        }
        return detail
    }

    /// M6 re-check without building a tunnel. Probe-OK +
    /// verify-OK means "developer services are reachable". A
    /// `.pairVerifyFailed` here means "re-pair"; a
    /// `.vpnUnreachable` here means the tunnel dropped between
    /// the probe and the verify — the two are never confused.
    ///
    /// A bare TCP probe only proves the listener accepted a
    /// connection; the verify that follows can still die at the
    /// socket layer when the service drops in between (the
    /// device locking mid-handshake is the common case). One
    /// automatic re-probe + re-verify cycle heals that
    /// transient drop inside the same check; deterministic
    /// pairing errors are never retried. Whatever still fails
    /// lands in `lastCheckDetail` with the stage and the raw
    /// engine error, so the next report shows the cause.
    private func verifyPairingGate(provider: DVTTunnelApp, probeReport: DVTVPNProbe.ProbeReport) async {
        var retried = false
        var answeredPort = probeReport.answeredPort
        while true {
            // Never reuse a file handle left over from an earlier import or pairing.
            let probe = DVTSession(transport: DVTFFITransport(pairingStore: pairingStore), pairingStore: pairingStore)
            do {
                _ = try await probe.verifyPairing()
                guard !Task.isCancelled, provider == tunnelApp else { return }
                if lastError?.mechanism == .m6PairVerify || lastError == .vpnUnreachable { lastError = nil }
                lastCheckDetail = nil
                setMechanism(DVTMechanismStatus(
                    mechanism: .m6PairVerify, outcome: .success,
                    messageKey: "dvt.mechanism.pair_verify_ok",
                    recoveryKey: "dvt.mechanism.pair_verify_ok", underlying: nil))
                refreshPairingState()
                if case .paired = pairingState { pairingConfirmedAt = Date(); verifiedProvider = provider }
                return
            } catch let error as DVTError {
                guard !Task.isCancelled, provider == tunnelApp else { return }
                if error == .vpnUnreachable, !retried {
                    retried = true
                    DVTLogger.info("pair-verify dropped after the probe passed; re-probing once before a single retry")
                    try? await Task.sleep(for: .milliseconds(800))
                    guard !Task.isCancelled, provider == tunnelApp else { return }
                    let reprobe = await DVTVPNProbe.probeCombinedDetailed(
                        onProgress: makeProbeProgressHandler())
                    guard !Task.isCancelled, provider == tunnelApp else { return }
                    if reprobe.result == .connected {
                        answeredPort = reprobe.answeredPort ?? answeredPort
                        continue
                    }
                    // The service itself is gone now: report the
                    // probe stage with the fresh report instead of
                    // blaming the verify.
                    vpnState = .notConnected(provider == .builtIn ? .interfaceOnly : reprobe.result)
                    // Keep the original verify failure in the
                    // detail: the probe report alone would hide
                    // that a verify was attempted and how it
                    // failed.
                    lastCheckDetail = Self.probeFailureDetail(reprobe) + LilaCopy.localized(
                        "；此前配对验证失败（\(error.pageDiagnosticLabel)）",
                        "; the earlier pair-verify failed (\(error.pageDiagnosticLabel))")
                    lastError = error
                    setMechanism(error.status())
                    refreshPairingState()
                    if provider == .builtIn {
                        tunnelMessage = LilaCopy.localized("回环已启动，但配对服务连接中断。请解锁本机后重新检查，仍失败再核对配对文件。",
                                                           "Loopback started, but the pairing service disconnected. Unlock and retry, then check the pairing file.")
                    }
                    return
                }
                lastError = error
                setMechanism(error.status())
                refreshPairingState()
                let port = answeredPort ?? DVTLoopbackEndpoint.effectivePort
                lastCheckDetail = LilaCopy.localized(
                    "诊断：配对验证阶段 · 端口 \(port) 已应答 · 验证失败（\(error.pageDiagnosticLabel)）\(retried ? " · 已自动重试 1 次" : "")",
                    "Diagnostics: pair-verify stage · port \(port) answered · verify failed (\(error.pageDiagnosticLabel))\(retried ? " · retried once automatically" : "")")
                if error == .vpnUnreachable {
                    vpnState = .notConnected(.interfaceOnly)
                    if provider == .builtIn {
                        tunnelMessage = LilaCopy.localized("回环已启动，但配对服务连接中断。请解锁本机后重新检查，仍失败再核对配对文件。",
                                                           "Loopback started, but the pairing service disconnected. Unlock and retry, then check the pairing file.")
                    }
                }
                return
            } catch {
                guard !Task.isCancelled, provider == tunnelApp else { return }
                // A non-DVT error has no FFI code: carry the
                // -1 unknown sentinel (rendered as "ffi
                // unknown" by pageDiagnosticLabel) instead of
                // a fabricated 0/0, and still surface the
                // mechanism status and a detail line — a bare
                // lastError left the page with no diagnosis.
                let wrapped = DVTError.underlying(code: -1, subCode: -1, message: String(describing: error))
                lastError = wrapped
                setMechanism(wrapped.status())
                refreshPairingState()
                lastCheckDetail = LilaCopy.localized(
                    "诊断：配对验证阶段 · 非预期错误（\(wrapped.pageDiagnosticLabel)）",
                    "Diagnostics: pair-verify stage · unexpected error (\(wrapped.pageDiagnosticLabel))")
                return
            }
        }
    }

    /// Called from `ContentView`'s existing `scenePhase →
    /// .active` hook and from the page's own foreground hook:
    /// when the user comes back from LocalDevVPN, re-probe.
    /// The bare app URL callback carries no parameters,
    /// so this is driven by the foreground transition, never
    /// by the callback itself. `nonisolated` so the hook can
    /// call it from any context; the work hops to the main
    /// actor inside.
    nonisolated func noteReturnedToForeground() {
        Task { @MainActor in
            if sessionPhase == .simulating { await recheckLocation(); return }
            guard !sessionPhase.isLive else { return }
            guard !loopbackStarting, awaitingVPNReturn || vpnState == .unknown ||
                    (Self.packageHasTunnelExtension && lastTunnelCheck != nil) else { return }
            awaitingVPNReturn = false
            await checkVPN()
        }
    }

    /// Opens `localdevvpn://enable?scheme=gestaltx`. Opening
    /// the URL is not connecting: the probe on return decides.
    func openLocalDevVPN() {
        if DVTVPNProbe.openEnableURL() {
            awaitingVPNReturn = true
        } else {
            vpnState = .notInstalled
        }
    }

    func openLocalDevVPNAppStorePage() {
        DVTVPNProbe.openAppStorePage()
    }

    /// Jump to the selected tunnel app. Opening is never
    /// connecting: the foreground probe decides. Manual just
    /// re-probes; built-in starts LilaShift's own loopback
    /// packet tunnel (Full only).
    func openTunnelApp() {
        tunnelMessage = nil
        switch tunnelApp {
        case .manual:
            Task { await checkVPN() }
        case .builtIn:
            Task { await startBuiltInLoopback() }
        case .localDevVPN:
            openLocalDevVPN()
        default:
            if tunnelApp == .shadowrocket { startEMPResponder() }
            if tunnelApp.open() {
                awaitingVPNReturn = true
            } else {
                tunnelMessage = LilaCopy.localized(
                    "打不开 \(tunnelApp.displayName)，可能未安装；请手动开启它的兼容隧道后回来重新检测。",
                    "Could not open \(tunnelApp.displayName); it may not be installed. Turn on its compatible tunnel manually, then return and re-check.")
            }
        }
    }

    /// Starts the in-app EMP responder on 127.0.0.1:51820 so
    /// Shadowrocket's include-route (or the WireGuard app with
    /// the standard config) has a peer to answer it — no
    /// SideStore/LocalDevVPN needed for the responder role.
    /// Port already taken means another app is answering;
    /// that is reported, not hidden.
    func startEMPResponder() {
        switch EMPServer.shared.start() {
        case .listening:
            empMessage = LilaCopy.localized(
                "紫序 EMP 应答端已启动（127.0.0.1:51820），小火箭开「包含路由 10.7.0.1/32」即可，不用 SideStore。",
                "LilaShift EMP responder is running on 127.0.0.1:51820; enable Shadowrocket Include Route 10.7.0.1/32. No SideStore needed.")
        case .portInUse:
            empMessage = LilaCopy.localized(
                "51820 已有其他应用在应答（如 SideStore），紫序 EMP 未启动；关掉它或继续用它都可以。",
                "Another app (e.g. SideStore) already answers on 51820, so the LilaShift EMP responder did not start; close it or keep using it.")
        case .stopped, .failed:
            empMessage = LilaCopy.localized(
                "紫序 EMP 应答端启动失败，请重试或改选其他隧道应用。",
                "LilaShift EMP responder failed to start; retry or pick another tunnel app.")
        }
    }

    /// Built-in loopback: reflect 10.7.0.1/32 through the
    /// app's own packet-tunnel extension. Full package only;
    /// Free has no extension/entitlement and says so. This
    /// has its own profile and never overwrites a proxy profile.
    func startBuiltInLoopback() async {
        guard !loopbackStarting, !vpnChecking, !pairingActive, !sessionPhase.isBusy, !sessionPhase.isLive,
              tunnelApp == .builtIn else { return }
        loopbackStarting = true
        tunnelMessage = nil
        defer { loopbackStarting = false }
        vpnState = .checking
        pairingConfirmedAt = nil
        do {
            try await BuiltInLoopback.activate()
            guard tunnelApp == .builtIn, !Task.isCancelled else { vpnState = .unknown; return }
            updateLoopbackStatus(.connected)
            await checkVPN()
        } catch {
            vpnState = .unknown
            if !Task.isCancelled { tunnelMessage = BuiltInLoopback.describe(error) }
        }
    }

    func closeBuiltInLoopback() async {
        guard !loopbackStarting, !vpnChecking, !pairingActive, !sessionPhase.isBusy, !sessionPhase.isLive,
              tunnelApp == .builtIn else { return }
        loopbackStarting = true
        defer { loopbackStarting = false }
        do {
            try await BuiltInLoopback.disconnect()
            updateLoopbackStatus(.disconnected)
            mechanisms.removeAll { $0.mechanism == .m12VPNReturnRecheck || $0.mechanism == .m6PairVerify }
            if lastError == .vpnUnreachable { lastError = nil }
            vpnState = .notConnected(.noInterface)
            tunnelMessage = LilaCopy.localized("内置回环已断开。", "Built-in loopback disconnected.")
        } catch { tunnelMessage = BuiltInLoopback.describe(error) }
    }

    /// The same manager lifecycle is used by device pairing, Maps and Network Hub.
    /// No provider choice is saved or changed here.
    @MainActor
    enum BuiltInLoopback {
        enum Issue: Error { case missingProvider, busy, dailyVPN, invalid, timeout, stillRunning }

        static func describe(_ error: Error) -> String {
            if let issue = error as? Issue {
                switch issue {
                case .missingProvider:
                    return LilaCopy.localized("当前包没有隧道扩展。Free 版可管理配对文件，使用内置回环需要 Full 版。", "No tunnel extension. Free can manage pairing records; built-in loopback requires Full.")
                case .busy:
                    return LilaCopy.localized("连接正在切换，请稍后再试。", "A VPN transition is in progress. Retry shortly.")
                case .dailyVPN:
                    return LilaCopy.localized("紫序 VPN 已连接或已开启按需连接。请先到网络中心关闭按需连接并断开 VPN。", "Disconnect VPN and disable On Demand in Network Hub first.")
                case .invalid:
                    return LilaCopy.localized("系统未确认紫序回环配置。请在系统 VPN 设置核对后重试。", "Loopback configuration not confirmed. Check VPN settings.")
                case .timeout:
                    return LilaCopy.localized("回环未按时就绪。请重新检测系统 VPN 状态和隧道签名。", "Loopback did not become ready. Recheck VPN status and tunnel signing.")
                case .stillRunning:
                    return LilaCopy.localized("系统尚未确认断开，请稍后复查。", "Disconnection not yet confirmed. Check again shortly.")
                }
            }
            if let cause = error as? NEVPNError {
                switch cause.code {
                case .configurationDisabled, .configurationInvalid, .configurationStale:
                    return describe(Issue.invalid)
                default: break
                }
            }
            let code = (error as NSError).code
            return LilaCopy.localized("系统 VPN 操作未完成（\(code)）。检查系统是否允许添加 VPN，以及主程序和扩展授权。", "VPN request incomplete (\(code)). Check system consent and entitlements for both app and extension.")
        }

        static func status() async throws -> NEVPNStatus {
            guard let identifier = NetworkHubTunnelController.providerIdentifier else { throw Issue.missingProvider }
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            return HubVPNProfiles.loopbacks(all, identifier: identifier).first?.connection.status ?? .disconnected
        }

        static func settledStatus() async throws -> NEVPNStatus {
            guard let identifier = NetworkHubTunnelController.providerIdentifier else { throw Issue.missingProvider }
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            guard let manager = HubVPNProfiles.loopbacks(all, identifier: identifier).first else { return .disconnected }
            // A foreground transition can race the NEVPNStatus update.
            for _ in 0..<12 {
                let state = manager.connection.status
                guard state == .connecting || state == .reasserting else { return state }
                try await Task.sleep(for: .milliseconds(250))
            }
            return manager.connection.status
        }

        static func disconnect() async throws {
            guard let identifier = NetworkHubTunnelController.providerIdentifier else { throw Issue.missingProvider }
            guard let token = HubVPNProfiles.reserve() else { throw Issue.busy }
            defer { HubVPNProfiles.release(token) }
            let all = try await NETunnelProviderManager.loadAllFromPreferences()
            try Task.checkCancellation()
            let active = HubVPNProfiles.loopbacks(all, identifier: identifier)
                .filter { HubVPNProfiles.running($0.connection.status) }
            for manager in active where manager.connection.status != .disconnecting {
                manager.connection.stopVPNTunnel()
            }
            for _ in 0..<32 {
                if !active.contains(where: { HubVPNProfiles.running($0.connection.status) }) { return }
                try await Task.sleep(for: .milliseconds(250))
            }
            if active.contains(where: { HubVPNProfiles.running($0.connection.status) }) { throw Issue.stillRunning }
        }

        static func activate() async throws {
            guard let identifier = NetworkHubTunnelController.providerIdentifier else { throw Issue.missingProvider }
            guard let token = HubVPNProfiles.reserve() else { throw Issue.busy }
            defer { HubVPNProfiles.release(token) }
            do {
                try await startOrJoin(identifier)
            } catch let cause as NEVPNError where cause.code == .configurationStale {
                // Re-read both profile families; never save a stale object or re-prompt after a denial.
                try Task.checkCancellation()
                try await startOrJoin(identifier)
            }
            // Starting the built-in loopback from Pairing / Signing is an explicit
            // provider selection too. A stored third-party preference must not win.
            UserDefaults.standard.set(DVTTunnelApp.builtIn.rawValue, forKey: DVTTunnelApp.defaultsKey)
        }

        private static func startOrJoin(_ identifier: String) async throws {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            try Task.checkCancellation()
            let proxies = HubVPNProfiles.proxies(managers, identifier: identifier)
            guard !proxies.contains(where: {
                ($0.isEnabled && $0.isOnDemandEnabled) || HubVPNProfiles.running($0.connection.status)
            }) else { throw Issue.dailyVPN }
            let manager = HubVPNProfiles.loopbacks(managers, identifier: identifier)
                .first(where: { HubVPNProfiles.isLoopback($0) }) ?? NETunnelProviderManager()
            let payload = Data("lilashift-loopback-v1".utf8)
            if manager.connection.status == .disconnecting { throw Issue.busy }
            if !HubVPNProfiles.running(manager.connection.status) {
                let current = manager.protocolConfiguration as? NETunnelProviderProtocol
                let marker = current?.providerConfiguration?["LilaShift.configuration"] as? Data
                if !manager.isEnabled || manager.isOnDemandEnabled || marker != payload ||
                    current?.disconnectOnSleep != false || manager.connection.status == .invalid {
                    let proto = NETunnelProviderProtocol()
                    proto.providerBundleIdentifier = identifier
                    proto.serverAddress = HubVPNProfiles.loopbackName
                    proto.providerConfiguration = ["LilaShift.configuration": payload as NSData]
                    proto.disconnectOnSleep = false
                    manager.protocolConfiguration = proto
                    manager.localizedDescription = "紫序 · LilaShift Loopback"
                    manager.isEnabled = true
                    manager.isOnDemandEnabled = false
                    manager.onDemandRules = []
                    try await manager.saveToPreferences()
                    try await manager.loadFromPreferences()
                }
                try Task.checkCancellation()
                guard manager.isEnabled, !manager.isOnDemandEnabled,
                      (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == identifier,
                      HubVPNProfiles.isLoopback(manager),
                      let session = manager.connection as? NETunnelProviderSession else { throw Issue.invalid }
                if !HubVPNProfiles.running(session.status) {
                    try session.startTunnel(options: ["LilaShift.configuration": payload as NSData])
                }
            }
            // Join an in-flight activation; .reasserting is not a completed service check.
            for _ in 0..<48 {
                if manager.connection.status == .connected { return }
                if manager.connection.status == .disconnecting { throw Issue.busy }
                try await Task.sleep(for: .milliseconds(250))
            }
            guard manager.connection.status == .connected else { throw Issue.timeout }
        }
    }

    func maybeShowLaunchPrompt() {
        guard promptVPNOnLaunch,
              vpnState != .connected, !localTunnelActive, !vpnChecking, !sessionPhase.isLive,
              !hasPromptedThisLaunch
        else { return }
        hasPromptedThisLaunch = true
        showVPNPrompt = true
    }

    // MARK: - Pairing (M7/M8)

    /// Starts one iOS 27+ device-initiated pairing attempt.
    /// The engine's 120 s countdown cancels the FFI accept at
    /// zero; the countdown here is display-only and mirrors it
    /// (the engine's own countdown is authoritative). The code
    /// is shown once, never logged, never persisted. Since
    /// fix14 (5.1.1) the code is a preset generated at the
    /// start, so it is shown before the user leaves the app;
    /// the phase, the notification-authorization outcome, and
    /// the diagnostics arrive through the engine's event
    /// callback.
    func startPairing() {
        guard !pairingActive, !vpnChecking, !loopbackStarting, !sessionPhase.isLive, !sessionPhase.isBusy else { return }
        session = nil
        pairingConfirmedAt = nil
        // E: refuse a retry while the previous accept is still
        // in flight — without starting anything, and say so.
        if pairableHost.isAcceptOutstanding {
            pairingRetryBlocked = true
            lastError = .pairingRetryBlocked
            setMechanism(DVTError.pairingRetryBlocked.status())
            refreshDiagnostics()
            return
        }
        pairingRetryBlocked = false
        pairingActive = true
        pairingCode = nil
        pairingPhase = .waitingForDevice
        pairingNotificationUnavailable = false
        pairingSecondsRemaining = DVTTimeouts.pairingCountdown
        lastError = nil
        let display = DVTCountdown(duration: DVTTimeouts.pairingCountdown)
        pairingDisplayCountdown = display
        display.start(
            onTick: { [weak self] left in self?.pairingSecondsRemaining = left },
            onExpire: {})
        Task { [self] in
            var timedOut = false
            defer {
                pairingDisplayCountdown?.cancel()
                pairingDisplayCountdown = nil
                pairingActive = false
                pairingCode = nil
                // A timeout phase must survive the attempt so
                // the sheet can say where it stopped; any other
                // ending resets to idle (success shows the
                // paired card).
                if !timedOut { pairingPhase = .idle }
                refreshDiagnostics()
            }
            do {
                let device = try await pairableHost.startPairing { [weak self] event in
                    guard let self else { return }
                    switch event {
                    case let .pin(code):
                        self.pairingCode = code.displayString
                    case let .phase(phase):
                        self.pairingPhase = phase
                        self.refreshDiagnostics()
                    case let .notificationAuthorization(granted):
                        self.pairingNotificationUnavailable = !granted
                    }
                }
                setMechanism(DVTMechanismStatus(
                    mechanism: .m7PairSetup, outcome: .success,
                    messageKey: "dvt.pairing.success",
                    recoveryKey: "dvt.pairing.success", underlying: nil))
                refreshPairingState()
                _ = device
                Task { await checkVPN() }
            } catch let error as DVTError {
                lastError = error
                setMechanism(error.status())
                if case .timedOut = error { timedOut = true }
                if error == .pairingRetryBlocked { pairingRetryBlocked = true }
            } catch {
                lastError = .underlying(code: 0, subCode: 0, message: String(describing: error))
            }
        }
    }

    /// Re-reads the retry gate (fix14, E): true while a
    /// previous attempt's FFI accept has not returned yet.
    /// Called when the pairing sheet opens and from the
    /// retry-blocked card's re-check button — the flag only
    /// clears when the old call actually returns.
    func refreshPairingGate() {
        pairingRetryBlocked = pairableHost.isAcceptOutstanding
        refreshDiagnostics()
    }

    /// Re-reads the diagnostics snapshot for the sheet
    /// (fix14, D).
    func refreshDiagnostics() {
        pairingDiagnostics = DVTPairingDiagnostics.shared.entries
    }

    /// Exports the diagnostics as a shareable text file
    /// (fix14, D). The text contains no secret material by
    /// construction (see `DVTPairingDiagnostics`).
    func exportDiagnostics() {
        let text = DVTPairingDiagnostics.shared.exportText()
        do {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("lilashift-dvt-diagnostics.txt")
            try text.write(to: url, atomically: true, encoding: .utf8)
            diagnosticsExportURL = url
        } catch {
            lastError = .underlying(code: 0, subCode: 0, message: String(describing: error))
        }
    }

    /// The localisation key for a pairing timeout's stage
    /// (fix14, F state 4). Nil unless the phase is a timeout.
    func pairingTimeoutMessageKey() -> String? {
        guard case let .timedOut(stage) = pairingPhase else { return nil }
        switch stage {
        case .noConnection: return DVTStrings.Pairing.timeoutNoConnection
        case .connectedNoHandshake: return DVTStrings.Pairing.timeoutConnected
        case .codeDeliveredIncomplete: return DVTStrings.Pairing.timeoutCodeDelivered
        }
    }

    /// Cancels the running pairing attempt (user pressed
    /// Cancel, or the sheet was dismissed). The engine reports
    /// it as `.userCancelled`, never as a timeout.
    func cancelPairing() {
        pairableHost.cancel()
    }

    /// Retries after a stalled handshake (fix14, F state 3):
    /// cancels the current attempt, waits for its Task to
    /// finish (prompt: the engine's cancel resumes the
    /// waiter at once), then starts a fresh attempt — unless
    /// the old FFI accept is still in flight, in which case
    /// the retry-blocked card explains instead of silently
    /// queueing behind it (fix14, E).
    func retryPairing() {
        cancelPairing()
        Task {
            let deadline = Date().addingTimeInterval(5)
            while pairingActive && Date() < deadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            refreshPairingGate()
            if !pairingRetryBlocked {
                startPairing()
            }
        }
    }

    /// Deletes the stored pairing identity (Keychain only).
    /// This does NOT unpair the device side: the device keeps
    /// its own record until the user removes it there.
    func forgetPairing() {
        guard !vpnChecking, !sessionPhase.isBusy, !sessionPhase.isLive, !pairingActive else { return }
        session = nil
        pairingConfirmedAt = nil
        verifiedProvider = nil
        do {
            try pairingStore.deleteAll()
        } catch {
            lastError = .underlying(code: 0, subCode: 0, message: String(describing: error))
        }
        refreshPairingState()
    }

    // MARK: - Session

    /// Starts simulating at the selected coordinate. The
    /// guards are checked here and on the Start button, so a
    /// tap can never start a session the page said was blocked.
    enum MotionMode: String, CaseIterable { case pin, joystick, route }
    @Published var motionMode: MotionMode = .pin
    @Published var joystick = CGSize.zero
    @Published var speedPreset: RouteSpeedPreset = .walk
    @Published var routeLoop: RouteLoopMode = .once
    @Published private(set) var routePoints: [RoutePoint] = []
    @Published private(set) var playbackProgress = 0.0
    @Published private(set) var paused = false
    @Published private(set) var routeEnded = false
    @Published private(set) var locationReport = ""
    @Published private(set) var movementError: String?
    /// Shown when the joystick is dragged before any pin is
    /// selected: preview movement needs a starting point, so
    /// the page asks for a pin instead of silently doing
    /// nothing (57000002 audit).
    @Published private(set) var joystickHint: String?
    @Published private(set) var liveReading: DVTSession.ConfirmationState?
    private let liveLocation = CLLocationManager()
    private var routeEngine: RoutePlaybackEngine?
    private var joystickMover: JoystickMover?
    private var movement: Task<Void, Never>?
    private var joystickPreviewTask: Task<Void, Never>?
    private var joystickPreviewToken = UUID()
    private var observation: Task<Void, Never>?
    private var runID = UUID()
    private var deployedPoint: RoutePoint?
    private var reportLines: [String] = []
    private var startedMotionAt = Date()

    var validMotion: Bool {
        if motionMode == .route {
            return routePoints.count > 1 && previewDistance > 0
        }
        return selectedCoordinate != nil
    }

    /// Joystick is always operable. Before a live session it moves
    /// the selected pin; while live the movement loop consumes the
    /// same vector and moves the simulated system location.
    /// `onChange` only fires while the thumb moves, so holding a
    /// deflection must be consumed by a 350 ms tick that keeps
    /// reading the current vector until it returns to the dead
    /// zone — otherwise a held joystick moved the pin once and
    /// stopped (57000002 audit).
    func joystickPreview(_ value: CGSize) {
        guard !gpxBusy, !sessionPhase.isLive, motionMode == .joystick else {
            stopJoystickPreview()
            return
        }
        guard hypot(Double(value.width), Double(value.height)) > JoystickMover.deadZone else {
            stopJoystickPreview()
            return
        }
        guard selectedCoordinate != nil else {
            stopJoystickPreview()
            joystickHint = LilaCopy.localized(
                "先在地图上选一个点，再拖动摇杆移动选点。",
                "Pick a point on the map first, then drag the joystick to move it.")
            return
        }
        joystickHint = nil
        guard joystickPreviewTask == nil else { return }
        let token = UUID()
        joystickPreviewToken = token
        joystickPreviewTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.joystickPreviewToken == token,
                      !self.sessionPhase.isLive,
                      self.motionMode == .joystick,
                      let pin = self.selectedCoordinate,
                      let next = JoystickPreview.step(
                        from: pin, vector: self.joystick,
                        speed: self.speedPreset.metersPerSecond)
                else { break }
                self.invalidateGPX()
                self.selectedCoordinate = next
                do { try await Task.sleep(for: .milliseconds(JoystickPreview.stepMilliseconds)) }
                catch { break }
            }
            if let self, self.joystickPreviewToken == token {
                self.joystickPreviewTask = nil
            }
        }
    }

    private func stopJoystickPreview() {
        joystickPreviewToken = UUID()
        joystickPreviewTask?.cancel()
        joystickPreviewTask = nil
    }

    /// Disappearing controls need not deliver a final onChange.
    /// Cancel the held-vector preview immediately on loss of focus.
    func endMapPreview() {
        stopJoystickPreview()
        joystick = .zero
    }

    /// Switching pin/joystick/route while live restarts motion in
    /// the new mode at the current coordinate instead of locking
    /// the picker for the whole session. A switch into an invalid
    /// mode (empty/single-point/zero-length route, or no pin) is
    /// refused: while live the previous mode keeps running and
    /// the picker reverts; before starting, the reason is shown
    /// and Start stays blocked by `validMotion`.
    func motionModeChanged(from previous: MotionMode) {
        guard !revertingMotionMode else { return }
        stopJoystickPreview()
        joystickHint = nil
        let invalidReason: String? = switch motionMode {
        case .route where routePoints.count < 2:
            LilaCopy.localized("路线至少需要两个点才能播放，请先添加路线点或导入 GPX。",
                               "A route needs at least two points to play. Add route points or import a GPX first.")
        case .route where previewDistance <= 0:
            LilaCopy.localized("路线总距离为 0，无法播放，请选择相距更远的路线点。",
                               "The route distance is zero and cannot play. Pick points farther apart.")
        case .joystick where selectedCoordinate == nil:
            LilaCopy.localized("先在地图上选一个点，再用摇杆移动。",
                               "Pick a point on the map first, then use the joystick.")
        case .pin where selectedCoordinate == nil && sessionPhase.isLive:
            LilaCopy.localized("还没有选点，无法切换到定点模式。",
                               "No point is selected yet, so pin mode is unavailable.")
        default:
            nil
        }
        if let invalidReason {
            movementError = invalidReason
            joystick = .zero
            if sessionPhase.isLive {
                revertingMotionMode = true
                motionMode = previous
                revertingMotionMode = false
                return
            }
            joystick = .zero
            return
        }
        movementError = nil
        joystick = .zero
        guard sessionPhase.isLive, let session, let coordinate = selectedCoordinate else { return }
        beginMotion(session, at: coordinate)
    }

    /// Scrub route playback. Works before starting (the start
    /// then begins at the scrubbed position), while paused and
    /// while playing (the new position is deployed immediately).
    func seekRoute(to progress: Double) {
        guard progress.isFinite else { return }
        guard motionMode == .route, routePoints.count > 1, previewDistance > 0 else {
            movementError = LilaCopy.localized(
                "路线至少需要两个相距大于 0 的点才能拖动进度。",
                "Route progress needs at least two points with non-zero distance.")
            return
        }
        guard !gpxBusy else {
            movementError = LilaCopy.localized(
                "GPX 处理中，完成后再拖动路线进度。",
                "GPX is processing; scrub the route after it finishes.")
            return
        }
        let clamped = min(1, max(0, progress))
        routeSeekGeneration += 1
        playbackProgress = clamped
        routeEnded = clamped >= 1 && routeLoop == .once
        if routeEnded { paused = true }
        routeEngine?.seek(progress: clamped)
        if routeEnded { routeEngine?.pause() }
        guard sessionPhase.isLive, let session,
              let point = routeEngine?.currentPoint else { return }
        let token = runID
        Task { [weak self] in
            do {
                try await session.move(latitude: point.latitude, longitude: point.longitude)
                guard let self, self.runID == token, self.sessionPhase.isLive else { return }
                self.deployedPoint = point
                self.selectedCoordinate = point.coordinate
                self.movementError = nil
            } catch {
                guard let self, self.runID == token else { return }
                self.paused = true
                self.joystick = .zero
                self.routeEngine?.pause()
                self.movementError = self.movementHint(for: error as? DVTError ?? .sessionLost)
                self.report(self.movementError ?? AL("route.pause"))
            }
        }
    }

    func appendPin() {
        guard !gpxBusy, !sessionPhase.isLive, !sessionPhase.isBusy, let pin = selectedCoordinate else { return }
        let point = RoutePoint(latitude: pin.latitude, longitude: pin.longitude, altitude: selectedAltitude)
        let previous = routePoints.last
        if let previous {
            guard previous.latitude != point.latitude || previous.longitude != point.longitude else { return }
            previewDistance += RouteGeometry.distanceMeters(from: previous, to: point)
        }
        // Incremental preview: appending after a large import must
        // not rescan the whole route on the main thread, and the
        // partial flag must stay in sync with the drawing.
        if let updated = RouteGeometry.appendingPreview(
            segments: previewSegments, isPartial: previewIsPartial,
            previous: previous, point: point, newIndex: routePoints.count) {
            previewSegments = updated.segments
            previewIsPartial = updated.isPartial
        } else {
            let preview = RouteGeometry.preview(of: routePoints + [point])
            previewSegments = preview.segments
            previewIsPartial = preview.isPartial
        }
        routePoints.append(point)
        revertingMotionMode = true
        motionMode = .route
        revertingMotionMode = false
        invalidateGPX()
    }

    func clearRoute() {
        guard !gpxBusy, !sessionPhase.isLive, !sessionPhase.isBusy else { return }
        routePoints = []
        routeWaypoints = []
        previewSegments = []
        previewDistance = 0
        previewIsPartial = false
        revertingMotionMode = true
        motionMode = .pin
        revertingMotionMode = false
        invalidateGPX()
        playbackProgress = 0
        routeEnded = false
        paused = false
        routeEngine = nil
    }

    private func report(_ text: String) {
        let elapsed = Int(Date().timeIntervalSince(startedMotionAt))
        reportLines.append("+\(elapsed)s · " + text)
        if reportLines.count > 360 { reportLines.removeFirst() }
        locationReport = reportLines.joined(separator: "\n")
    }

    private func beginObservation() {
        observation?.cancel()
        let token = runID
        observation = Task { [weak self] in
            let provider = DVTCoreLocationReadingProvider()
            while !Task.isCancelled, let self, token == self.runID {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, token == self.runID, let point = self.deployedPoint else { return }
                guard self.sessionPhase.isLive else { continue }
                if !self.liveLocation.allowsBackgroundLocationUpdates,
                   [.authorizedWhenInUse, .authorizedAlways].contains(self.liveLocation.authorizationStatus) {
                    self.liveLocation.allowsBackgroundLocationUpdates = true
                    self.liveLocation.showsBackgroundLocationIndicator = true
                    self.liveLocation.pausesLocationUpdatesAutomatically = false
                    self.liveLocation.startUpdatingLocation()
                }
                let reading = await DVTSessionConfirmation.confirm(requestedLatitude: point.latitude,
                    requestedLongitude: point.longitude, provider: provider, timeout: 4)
                guard !Task.isCancelled, self.runID == token, self.sessionPhase.isLive else { return }
                switch reading {
                case .confirmed:
                    FeatureReadings.shared.record("page.dvtLocation", LilaCopy.localized("系统定位已回读", "Location reported by iOS"), .enabled, seconds: 12)
                    self.liveReading = .confirmed
                    self.confirmedAt = Date()
                    self.report("Core Location · " + L(DVTStrings.Status.confirmationConfirmed))
                case .unconfirmed(let reason):
                    FeatureReadings.shared.record("page.dvtLocation", L(self.confirmationFailureKey(reason)), .needsVerification, seconds: 12)
                    self.liveReading = .unconfirmed(reason)
                    self.confirmedAt = nil
                    self.report("Core Location · " + L(self.confirmationFailureKey(reason)))
                }
            }
        }
    }

    private func endObservation() {
        observation?.cancel()
        observation = nil
        FeatureReadings.shared.clear("page.dvtLocation")
        liveLocation.stopUpdatingLocation()
        liveLocation.allowsBackgroundLocationUpdates = false
        liveReading = nil
    }

    func pauseMovement() {
        guard sessionPhase.isLive, motionMode != .pin else { return }
        paused = true
        joystick = .zero
        routeEngine?.pause()
        report(AL("route.pause"))
    }

    func resumeMovement() {
        guard sessionPhase.isLive, motionMode != .pin, let session else { return }
        if motionMode == .route {
            guard routePoints.count > 1, previewDistance > 0, routeEngine != nil else {
                paused = true
                movementError = LilaCopy.localized(
                    "路线至少需要两个相距大于 0 的点才能播放，未开始移动。",
                    "A route needs at least two points with non-zero distance to play; nothing moved.")
                return
            }
            if routeEnded {
                // Replay from the start, including when the end was
                // reached by scrubbing rather than by playing.
                routeEngine?.seek(progress: 0)
                playbackProgress = 0
            }
        }
        if motionMode == .joystick, joystickMover == nil, let coordinate = selectedCoordinate {
            joystickMover = JoystickMover(
                start: RoutePoint(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        routeEnded = false
        paused = false
        movementError = nil
        routeEngine?.play()
        report(AL("route.resume"))
        if movement == nil { startMovement(session) }
    }

    private func startMovement(_ session: DVTSession) {
        guard motionMode != .pin else { return }
        let token = runID
        movement = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled, let self, self.runID == token {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard token == self.runID, !Task.isCancelled else { return }
                let now = ContinuousClock.now
                let delta = last.duration(to: now).components
                last = now
                let dt = min(1, Double(delta.seconds) + Double(delta.attoseconds) / 1e18)
                guard self.sessionPhase.isLive, !self.paused else { continue }
                let seekGeneration = self.routeSeekGeneration
                var route = self.routeEngine
                var mover = self.joystickMover
                let candidate: RoutePoint?
                if self.motionMode == .route {
                    route?.speed = self.speedPreset.metersPerSecond
                    candidate = route?.tick(dt: dt)
                } else {
                    mover?.maxSpeed = self.speedPreset.metersPerSecond
                    candidate = mover?.tick(vectorX: Double(self.joystick.width),
                                            vectorY: Double(self.joystick.height), dt: dt)
                }
                guard let candidate, candidate != self.deployedPoint || route?.isFinished == true else { continue }
                do {
                    try await session.move(latitude: candidate.latitude, longitude: candidate.longitude)
                    guard !Task.isCancelled, self.runID == token else { return }
                    self.deployedPoint = candidate
                    self.selectedCoordinate = candidate.coordinate
                    self.joystickMover = mover
                    if seekGeneration == self.routeSeekGeneration {
                        self.routeEngine = route
                    }
                    if self.paused { self.routeEngine?.pause() }
                    if let route, seekGeneration == self.routeSeekGeneration {
                        self.playbackProgress = route.progress
                        if route.isFinished {
                            self.paused = true
                            self.routeEnded = true
                            self.report(AL("route.ended"))
                        }
                    }
                } catch {
                    guard !Task.isCancelled, token == self.runID else { return }
                    self.paused = true
                    self.joystick = .zero
                    self.movementError = self.movementHint(for: error as? DVTError ?? .sessionLost)
                    self.report(self.movementError ?? AL("route.pause"))
                    await self.syncSessionPhase(session: session)
                }
            }
        }
    }

    private func beginMotion(_ session: DVTSession, at coordinate: CLLocationCoordinate2D) {
        stopJoystickPreview()
        joystickHint = nil
        movement?.cancel()
        movement = nil
        runID = UUID()
        startedMotionAt = Date()
        reportLines = []
        report("DVT · " + AL("route." + motionMode.rawValue))
        movementError = nil
        paused = false
        routeEnded = false
        if motionMode != .route { playbackProgress = 0 }
        joystick = .zero
        liveReading = nil
        selectedCoordinate = coordinate
        let start = RoutePoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
        deployedPoint = motionMode == .route ? routePoints.first : start
        joystickMover = motionMode == .joystick ? JoystickMover(start: start) : nil
        routeEngine = motionMode == .route ? RoutePlaybackEngine(points: routePoints,
            speed: speedPreset.metersPerSecond, loopMode: routeLoop) : nil
        if motionMode == .route {
            if routePoints.count > 1, previewDistance > 0 {
                // Begin at the scrubbed position, not always at 0.
                routeEngine?.seek(progress: playbackProgress)
                if playbackProgress >= 1, routeLoop == .once {
                    routeEnded = true
                    paused = true
                } else {
                    routeEngine?.play()
                }
                deployedPoint = routeEngine?.currentPoint ?? deployedPoint
            } else {
                // Empty / single-point / zero-length routes never
                // enter playback.
                paused = true
                movementError = LilaCopy.localized(
                    "路线至少需要两个相距大于 0 的点才能播放，未开始移动。",
                    "A route needs at least two points with non-zero distance to play; nothing moved.")
            }
        }
        beginObservation()
        startMovement(session)
    }

    func startSimulation() async {
        // Never start the previous route while a GPX import is
        // still replacing it.
        guard !gpxBusy else {
            movementError = LilaCopy.localized(
                "GPX 处理中，完成后再开始，避免用旧路线启动。",
                "GPX is processing; start after it finishes so the old route is not used.")
            return
        }
        guard validMotion, (motionMode == .route ? routePoints.first?.coordinate : selectedCoordinate) != nil else {
            movementError = motionMode == .route
                ? LilaCopy.localized("路线至少需要两个相距大于 0 的点才能开始播放。",
                                     "A route needs at least two points with non-zero distance to start playback.")
                : LilaCopy.localized("先在地图上选一个点，再开始虚拟定位。",
                                     "Pick a point on the map before starting virtual location.")
            return
        }
        guard !vpnChecking, !loopbackStarting, !pairingActive else {
            movementError = LilaCopy.localized(
                "通道检查或配对正在进行，等它完成后再开始虚拟定位。",
                "A channel check or pairing is still running; start virtual location after it finishes.")
            return
        }
        if !channelReady { await checkVPN() }
        guard channelReady, !sessionPhase.isBusy, !sessionPhase.isLive, !Task.isCancelled,
              !gpxBusy, validMotion,
              let coordinate = (motionMode == .route ? routePoints.first?.coordinate : selectedCoordinate) else {
            movementError = !channelReady
                ? LilaCopy.localized("通道还没就绪：先完成上方的通道检查，确认回环与配对可用后再开始。",
                                     "The channel is not ready: finish the channel check above and confirm loopback and pairing work first.")
                : LilaCopy.localized("当前状态不能开始：已有会话在进行或路线已失效，先停止当前会话或重新选点。",
                                     "Cannot start in the current state: a session is already running or the route is no longer valid. Stop the current session or pick a point again.")
            return
        }
        lastError = nil
        session = nil
        // A fresh start is a new attempt, not a recovery: a
        // later busy state must read as verifying/connecting,
        // not as "recovering".
        recoveringAfterDisconnect = false
        let session = ensureSession()
        sessionPhase = .verifying
        do {
            let result = try await session.start(
                latitude: coordinate.latitude, longitude: coordinate.longitude)
            sessionPhase = .simulating
            lastError = nil
            pairingConfirmedAt = Date()
            confirmation = result.confirmation
            beginMotion(session, at: coordinate)
            startPolling(session: session)
            confirmationTask?.cancel()
            confirmationTask = Task {
                _ = await session.waitForConfirmation()
                guard !Task.isCancelled else { return }
                await syncSessionPhase(session: session)
            }
        } catch let error as DVTError {
            lastError = error
            setMechanism(error.status())
            await syncSessionPhase(session: session)
        } catch {
            lastError = .underlying(code: -1, subCode: -1, message: String(describing: error))
            sessionPhase = .failed
        }
    }

    func recheckLocation() async {
        guard let session, sessionPhase == .simulating else { return }
        confirmationTask?.cancel()
        confirmation = .pending
        await session.recheckLocation()
        await syncSessionPhase(session: session)
    }

    func stopSimulation() async {
        sessionPhase = .clearing
        runID = UUID()
        let stopID = runID
        movement?.cancel()
        movement = nil
        stopJoystickPreview()
        joystick = .zero
        joystickHint = nil
        routeEngine = nil
        joystickMover = nil
        paused = false
        routeEnded = false
        deployedPoint = nil
        endObservation()
        statePollTask?.cancel()
        statePollTask = nil
        confirmationTask?.cancel()
        confirmationTask = nil
        recoveringAfterDisconnect = false
        // Session over: the EMP responder's listener and
        // session state go down with it instead of lingering
        // until the process is killed.
        EMPServer.shared.stop()
        empMessage = nil
        let clearError = await session?.stop()
        movementError = clearError.map { movementHint(for: $0) }
        report(movementError ?? AL("route.cleared"))
        let clearedAt = Date()
        if [.authorizedWhenInUse, .authorizedAlways].contains(liveLocation.authorizationStatus) {
            observation = Task { [weak self] in
                let reader = DVTCoreLocationReadingProvider()
                for _ in 0..<3 {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, self?.runID == stopID else { return }
                    let value = try? await reader.currentReading(timeout: 4)
                    guard !Task.isCancelled, self?.runID == stopID else { return }
                    if let value, value.timestamp >= clearedAt, !value.isSimulatedBySoftware {
                        FeatureReadings.shared.record("page.dvtLocation", AL("route.real"), .notEnabled, seconds: 30)
                        self?.report(AL("route.real"))
                        return
                    }
                }
                self?.movementError = AL("route.unverified")
                self?.report(AL("route.unverified"))
            }
        }
        sessionPhase = .idle
        confirmedAt = nil
        simulationStartedAt = nil
        confirmation = nil
    }

    /// Manual retry after `.disconnected` / `.failed`: a full
    /// rebuild from M6 (never a silent resume). Returns true
    /// when the session is simulating again.
    func recoverSimulation() async {
        guard channelReady, !sessionPhase.isBusy, !sessionPhase.isLive else { return }
        if session == nil || deployedPoint == nil {
            await startSimulation()
        } else {
            _ = await rebuildSimulation()
        }
    }

    func rebuildSimulation() async -> Bool {
        guard !sessionPhase.isBusy, !sessionPhase.isLive, !vpnChecking, !loopbackStarting,
              !pairingActive, let session else { return false }
        if !channelReady { await checkVPN() }
        guard channelReady, !Task.isCancelled, !sessionPhase.isBusy, !sessionPhase.isLive else { return false }
        lastError = nil
        sessionPhase = .recovering
        // A manual rebuild is a recovery, not a fresh start:
        // busy states during it read as `.recovering`.
        recoveringAfterDisconnect = true
        do {
            guard let result = try await session.rebuild() else {
                // Nothing to rebuild (the session was not
                // disconnected/failed): back to idle, not
                // "recovering".
                recoveringAfterDisconnect = false
                sessionPhase = .idle
                await startSimulation()
                return sessionPhase.isLive
            }
            sessionPhase = .simulating
            confirmation = result.confirmation
            if deployedPoint != nil {
                beginObservation()
                if motionMode != .pin { paused = true }
            }
            startPolling(session: session)
            return true
        } catch let error as DVTError {
            lastError = error
            setMechanism(error.status())
            await syncSessionPhase(session: session)
            return false
        } catch {
            lastError = .underlying(code: 0, subCode: 0, message: String(describing: error))
            sessionPhase = .failed
            return false
        }
    }

    private func ensureSession() -> DVTSession {
        if let session { return session }
        let created = DVTSession(
            transport: DVTFFITransport(pairingStore: pairingStore),
            pairingStore: pairingStore)
        session = created
        return created
    }

    /// Polls the actor state every 2 s while a session is
    /// live, so a keep-alive disconnect (M13, auto-rebuild
    /// once inside the session) and its outcome reach the UI.
    private func startPolling(session: DVTSession) {
        statePollTask?.cancel()
        statePollTask = Task {
            while !Task.isCancelled {
                await syncSessionPhase(session: session)
                if sessionPhase == .idle || sessionPhase == .failed || sessionPhase == .disconnected { break }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func syncSessionPhase(session: DVTSession) async {
        let state = await session.state
        guard !Task.isCancelled else { return }
        switch state {
        case .idle:
            recoveringAfterDisconnect = false
            sessionPhase = .idle
            confirmation = nil
        case .pairing, .verifying:
            sessionPhase = recoveringAfterDisconnect ? .recovering : .verifying
        case .connecting:
            sessionPhase = recoveringAfterDisconnect ? .recovering : .connecting
        case .handshaking:
            sessionPhase = recoveringAfterDisconnect ? .recovering : .handshaking
        case .openingChannel:
            sessionPhase = recoveringAfterDisconnect ? .recovering : .openingChannel
        case let .simulating(location):
            recoveringAfterDisconnect = false
            if sessionPhase != .simulating { sessionPhase = .simulating }
            if lastError != nil { lastError = nil }
            if liveReading == nil { confirmedAt = location.confirmedAt }
            simulationStartedAt = location.startedAt
            confirmation = location.confirmation
        case .clearing:
            sessionPhase = .clearing
        case let .disconnected(error):
            recoveringAfterDisconnect = true
            sessionPhase = .disconnected
            lastError = error
            setMechanism(error.status())
        case let .failed(error):
            movement?.cancel()
            movement = nil
            stopJoystickPreview()
            joystick = .zero
            routeEngine = nil
            joystickMover = nil
            endObservation()
            recoveringAfterDisconnect = false
            sessionPhase = .failed
            lastError = error
            setMechanism(error.status())
        }
    }

    // MARK: - Coordinate, favorites, GPX

    func setPin(latitude: Double, longitude: Double, name: String, altitude: Double = 10.0) {
        guard !gpxBusy, !sessionPhase.isLive, !sessionPhase.isBusy else { return }
        joystickHint = nil
        invalidateGPX()
        selectedCoordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        selectedAltitude = altitude.isFinite ? altitude : 10.0
        selectedPlaceName = name
    }

    func addFavorite(name: String) {
        guard let coordinate = selectedCoordinate else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var all = favorites
        all.append(FavoriteLocation(
            name: trimmed, latitude: coordinate.latitude, longitude: coordinate.longitude,
            altitude: selectedAltitude))
        // The in-memory list only changes once the save is
        // verified on disk; a failed save says so instead of
        // showing a favorite that will be gone next launch.
        if FavoriteLocationStore().saveFavorites(all) {
            favorites = all
        } else {
            movementError = LilaCopy.localized(
                "收藏没有保存成功，列表未变更，请重试。",
                "The favorite could not be saved; the list was left unchanged. Try again.")
        }
    }

    func removeFavorite(_ favorite: FavoriteLocation) {
        let all = favorites.filter { $0.id != favorite.id }
        if FavoriteLocationStore().saveFavorites(all) {
            favorites = all
        } else {
            movementError = LilaCopy.localized(
                "删除收藏没有保存成功，列表未变更，请重试。",
                "Removing the favorite could not be saved; the list was left unchanged. Try again.")
        }
    }

    private enum GPXWorkResult: Sendable {
        case imported(GPXImportResult, [RouteGeometry.PreviewSegment], Bool)
        case exported(TemporaryExport)
    }

    func cancelGPXWork() {
        gpxExportGeneration += 1
        gpxImportToken = UUID()
        guard let task = gpxTask else { return }
        task.cancel()
        gpxTask = nil
        gpxBusy = false
    }

    /// The prepared export no longer matches current data. This
    /// must not cancel an in-flight import: changing speed or
    /// mode while importing previously killed the import.
    func invalidateGPX() {
        gpxExportGeneration += 1
        if let file = gpxExport {
            gpxExport = nil
            file.cleanUp()
        }
    }

    private func runGPX(importToken: UUID? = nil,
                        routedEntry: SharedRoutedInbox.Entry? = nil,
                        _ operation: @escaping @Sendable () throws -> GPXWorkResult) {
        cancelGPXWork()
        if let importToken { gpxImportToken = importToken }
        let generation = gpxExportGeneration
        gpxMessage = nil
        gpxBusy = true
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try operation()
        }
        gpxTask = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            // A later edit, file choice or page exit owns the current state.
            guard !Task.isCancelled, let self else {
                if case .success(.exported(let file)) = result { file.cleanUp() }
                return
            }
            self.gpxTask = nil
            self.gpxBusy = false
            guard !self.sessionPhase.isLive, !self.sessionPhase.isBusy else {
                if case .success(.exported(let file)) = result { file.cleanUp() }
                return
            }
            switch result {
            case .success(.imported(let parsed, let segments, let isPartial)):
                // A superseded import must not replace the route
                // the user has since chosen.
                guard importToken == nil || importToken == self.gpxImportToken else { return }
                self.applyGPX(parsed, segments: segments, isPartial: isPartial)
                if let routedEntry, !parsed.points.isEmpty, !SharedRoutedInbox.discard(routedEntry) {
                    let warning = LilaCopy.localized("路线已读取，但共享副本未删除。请丢弃副本，无需重复导入。",
                                                     "Route read, but the shared copy remains. Discard the copy instead of importing it again.")
                    self.gpxMessage = [self.gpxMessage, warning].compactMap { $0 }.joined(separator: " ")
                }
            case .success(.exported(let file)):
                guard generation == self.gpxExportGeneration else {
                    file.cleanUp()
                    return
                }
                self.gpxExport?.cleanUp()
                self.gpxExport = file
            case .failure(let error as GPXCodecError):
                self.gpxMessage = self.gpxFailureMessage(error.localizedDescription)
            case .failure:
                self.gpxMessage = self.gpxFailureMessage(LilaCopy.localized(
                    "处理 GPX 文件失败，请检查文件状态和可用空间。",
                    "Could not process the GPX file. Check the file and available storage."))
            }
        }
    }

    private func gpxFailureMessage(_ message: String) -> String {
        guard selectedCoordinate != nil || !routePoints.isEmpty else { return message }
        return message + LilaCopy.localized(
            "已保留上次有效数据。", " The last valid data was kept.")
    }

    func importGPX(from url: URL, routedEntry: SharedRoutedInbox.Entry? = nil) {
        guard !sessionPhase.isLive, !sessionPhase.isBusy else {
            gpxMessage = LilaCopy.localized(
                "虚拟定位进行中，未导入 GPX，当前路线保持不变；停止定位后再导入。",
                "Virtual location is running; the GPX was not imported and the current route is unchanged. Stop first, then import.")
            return
        }
        if let message = PickedFileFeedback.validate(
            url, chineseAction: "导入 GPX", englishAction: "GPX import",
            allowedExtensions: ["gpx", "xml"]) {
            gpxMessage = message + LilaCopy.localized(
                "已保留上次有效数据。", " The last valid data was kept.")
            return
        }
        endMapPreview()
        let token = UUID()
        gpxImportToken = token
        runGPX(importToken: token, routedEntry: routedEntry) {
            let parsed = try GPXCodec.parse(fileURL: url)
            let preview = RouteGeometry.preview(of: parsed.points)
            return .imported(parsed, preview.segments, preview.isPartial)
        }
    }

    private func applyGPX(_ parsed: GPXImportResult, segments: [RouteGeometry.PreviewSegment], isPartial: Bool) {
        guard let point = parsed.points.first else {
            gpxMessage = gpxFailureMessage(LilaCopy.localized(
                "GPX 文件里没有可用坐标，未替换当前数据。",
                "The GPX file has no usable coordinates; current data was not replaced."))
            return
        }
        if parsed.isSinglePoint {
            // A single point is a pin, never route playback.
            clearRoute()
            setPin(latitude: point.latitude, longitude: point.longitude,
                   name: parsed.name ?? parsed.waypoints.first?.name ?? L("dvt.map.gpx_point"),
                   altitude: point.altitude)
        } else {
            routePoints = parsed.points
            routeWaypoints = parsed.waypoints
            previewDistance = parsed.totalDistance
            previewSegments = segments
            previewIsPartial = isPartial
            playbackProgress = 0
            routeEnded = false
            paused = false
            movementError = nil
            revertingMotionMode = true
            motionMode = .route
            revertingMotionMode = false
            setPin(latitude: point.latitude, longitude: point.longitude, name: parsed.name ?? "GPX",
                   altitude: point.altitude)
            if parsed.totalDistance <= 0 {
                // Several identical points: keep the imported
                // route as-is (points retained for inspection /
                // editing) but it cannot play — validMotion
                // requires a non-zero preview distance, so Start
                // stays blocked instead of silently collapsing
                // the route into a playable pin.
                gpxMessage = LilaCopy.localized(
                    "GPX 路线总距离为 0，路线点已保留但无法播放，请选择相距更远的路线点。",
                    "The GPX route distance is zero; its points were kept but it cannot play. Pick points farther apart.")
            }
        }
        importedGPXID = UUID()
    }

    func exportGPX() {
        guard !gpxBusy, !sessionPhase.isLive, !sessionPhase.isBusy, let coordinate = selectedCoordinate else { return }
        let name = selectedPlaceName.isEmpty ? "LilaShift" : selectedPlaceName
        let points = motionMode == .route && routePoints.count > 1 && previewDistance > 0 ? routePoints : []
        let waypoints = routeWaypoints
        let speed = speedPreset.metersPerSecond
        let pin = TargetLocation(latitude: coordinate.latitude, longitude: coordinate.longitude,
                                 altitude: selectedAltitude)
        runGPX {
            let data: Data
            if points.isEmpty {
                data = try GPXCodec.exportWaypoint(name: name, location: pin)
            } else {
                data = try GPXCodec.exportRoute(
                    name: name, points: points, waypoints: waypoints, speedMetersPerSecond: speed)
            }
            try Task.checkCancellation()
            return .exported(try GPXCodec.temporaryExport(name: name, data: data))
        }
    }

    // MARK: - Mechanism list (M16)

    /// Records one mechanism's status, replacing any earlier
    /// entry for the same mechanism, kept in M1–M16 order.
    func setMechanism(_ status: DVTMechanismStatus) {
        if status.mechanism == .m12VPNReturnRecheck && status.outcome == .failed {
            pairingConfirmedAt = nil
            verifiedProvider = nil
            if vpnState == .connected { vpnState = .notConnected(.interfaceOnly) }
        }
        var list = mechanisms.filter { $0.mechanism != status.mechanism }
        list.append(status)
        let order = DVTMechanism.allCases
        list.sort { order.firstIndex(of: $0.mechanism) ?? 99 < order.firstIndex(of: $1.mechanism) ?? 99 }
        mechanisms = list
    }

    /// The localisation key for a session-confirmation failure
    /// (U-14). The page shows the reason, never "the map has
    /// moved" until `.confirmed`.
    func confirmationFailureKey(_ failure: DVTConfirmationFailure) -> String {
        switch failure {
        case .timedOut: return "dvt.confirmation.failure.timed_out"
        case .locationUnavailable: return "dvt.confirmation.failure.location_unavailable"
        case .notSimulated: return "dvt.confirmation.failure.not_simulated"
        case .coordinateMismatch: return "dvt.confirmation.failure.coordinate_mismatch"
        case .authorizationDenied: return "dvt.confirmation.failure.authorization_denied"
        }
    }
}
