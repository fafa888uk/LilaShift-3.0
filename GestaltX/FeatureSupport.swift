// SPDX-License-Identifier: GPL-3.0-only
//
//  FeatureSupport.swift
//  全功能支持标记：单一事实源。
//
//  One source of truth for the per-feature support badge
//  every surface renders (home cards, the tool directory,
//  feature page headers). The badge is COMPUTED here from
//  the same inputs the rest of the app already trusts —
//  the CapabilityGate verdicts, the capability annotation
//  resolver (fed by the toggle support table's per-feature
//  rules), the device report, and the permission overview's
//  measured signing facts. No page writes its own label.
//
//  Everything is read from the device at runtime: model and
//  OS version/build from the process, channel availability
//  from the live access verdict, certificate state from the
//  measured signing snapshot. There is no manual model or
//  version picker anywhere, and a feature no signal can
//  judge lands on .unverified — never on .available.
//
//  Vocabulary: the badge states are the CapabilityGate
//  three states (available / blocked / needsPrerequisite)
//  plus the kernel-channel class the Terminus line uses.
//  An experimental annotation keeps its own state too:
//  experimental features are usable, but the badge never
//  lets them borrow the plain available label.
//  The kernel sub-states map onto the same words: channel
//  not opened yet is the prerequisite side, a live session
//  is the available side — one vocabulary, not two.
//

import Combine
import Foundation
import SwiftUI

enum FeatureSupportState: Equatable, Sendable {
    /// Whether the feature can be used on this device now —
    /// the single predicate the badge and the directory's
    /// "available only" filter share. Experimental counts as
    /// usable (its badge says so); before this existed the
    /// filter kept only .available and experimental features
    /// vanished from "available only" while their badges
    /// called them usable.
    var isUsable: Bool {
        switch self {
        case .available, .experimental: return true
        case .kernelChannel(let active): return active
        default: return false
        }
    }

    /// Usable on this device now.
    case available
    /// Usable on this device, but the feature itself is
    /// experimental (its annotation says so). Kept distinct
    /// from .available so the badge never presents an
    /// experimental feature as a settled one.
    case experimental
    /// The system itself does not support it here; the
    /// requirement names what would be needed (for example
    /// "需 iOS 27.0–27.2.1").
    case unsupported(requirement: String)
    /// A condition the user can fix on this device is unmet
    /// (token, certificate, a channel switch). Tappable:
    /// surfaces route it to the fix.
    case actionable(PrerequisiteAction)
    /// Kernel-channel feature (Terminus class) on a device
    /// inside the supported range; `active` distinguishes a
    /// live session from a channel that is not opened yet.
    case kernelChannel(active: Bool)
    /// No real signal could judge this feature on this
    /// device. Grey, honest, never upgraded to available.
    case unverified
}

enum FeatureSupportResolver {
    /// The kernel channel's supported range, stated once
    /// here and in the hard-line table (CapabilityHardLines'
    /// kernel-channel-window line): iOS 27.0–27.2.1.
    static let kernelRangeText = "iOS 27.0–27.2.1"

    /// Feature IDs riding the kernel channel, taken from the
    /// hard-line table so the registry lives in exactly one
    /// place: the kernel-channel-window line registers the
    /// lab entry (page.kernelLab); when another kernel-class
    /// surface registers its feature ID on that line, its
    /// badge follows with no change here.
    static var kernelFeatureIDs: Set<String> {
        guard let line = CapabilityHardLines.all.first(where: {
            $0.id == "kernel-channel-window"
        }) else { return [] }
        return Set(line.featureIDs)
    }

    static func isKernelRange(major: Int, minor: Int, patch: Int) -> Bool {
        // 27.0.0 ... 27.2.1 inclusive.
        guard major == 27 else { return false }
        if minor < 2 { return true }
        if minor == 2 { return patch <= 1 }
        return false
    }

    /// Pure resolution. Inputs are all measured readings;
    /// every parameter is optional in the same "nil means
    /// cannot judge" discipline as the annotation resolver.
    static func resolve(featureID: String,
                        annotation: FeatureCapabilityAnnotation?,
                        gate: CapabilityGateState?,
                        os: (major: Int, minor: Int, patch: Int),
                        kernelSessionActive: Bool?) -> FeatureSupportState {
        let id = LilaFeatureRegistry.canonicalID(featureID)

        // Kernel-channel class first: its range check is a
        // hard system line, and inside the range the channel
        // state is the whole story.
        if kernelFeatureIDs.contains(id) {
            guard isKernelRange(major: os.major, minor: os.minor, patch: os.patch) else {
                return .unsupported(requirement: LilaCopy.localized(
                    "需 \(kernelRangeText)", "Requires \(kernelRangeText)"))
            }
            return .kernelChannel(active: kernelSessionActive == true)
        }

        // The gate speaks first where it has a verdict (its
        // L1 signing veto outranks every softer signal).
        if let gate {
            switch gate {
            case .available:
                // Virtual location is the one feature whose
                // gate pass is not the whole story: with the
                // tunnel entitlement present (the only way its
                // gate reads .available), an unavailable
                // annotation can only be the pairing verdict —
                // no pairing record, or a verify that failed
                // its last check. The badge routes that to the
                // pairing step on the feature's own page instead
                // of claiming availability the page would
                // contradict.
                if id == "page.dvtLocation",
                   annotation?.availability == .unavailable {
                    return .actionable(.completePairing)
                }
                // A gate pass does not launder an experimental
                // feature into a plain one: when the annotation
                // marks it experimental, the badge keeps that
                // marking. (The gate's vetoes below still
                // outrank the annotation either way.)
                return annotation?.availability == .experimental
                    ? .experimental : .available
            case .blocked(let reason):
                return .unsupported(requirement: reason)
            case .needsPrerequisite(let action):
                return .actionable(action)
            }
        }

        guard let annotation else { return .unverified }
        switch annotation.availability {
        case .available:
            return .available
        case .experimental:
            // Experimental but not kernel-class (for example a
            // hotd0g-channel module): usable on this device,
            // and the badge says what it is — the experimental
            // state keeps it distinguishable from a plain
            // available feature instead of borrowing its label.
            return .experimental
        case .unavailable:
            return .unsupported(requirement: annotation.recommendationReason)
        case .undetermined:
            return .unverified
        }
    }

    /// Translates the Beautify evaluator's per-entry verdict
    /// into the shared support vocabulary. Preset anchors have
    /// no registry feature of their own (they land on the
    /// shared preset page), so no centre state exists for them;
    /// the Beautify page's rows still render the SAME badge
    /// from the SAME state type, with the evaluator's measured
    /// verdict — which the probe feeds this centre for every
    /// real feature — translated here, never re-worded locally.
    static func state(forBeautifyAvailability availability: BeautifyAvailability) -> FeatureSupportState {
        switch availability {
        case .available:
            return .available
        case .needsToken:
            return .actionable(.importToken)
        case .deviceUnsupported(let reason), .systemBlocked(let reason):
            return .unsupported(requirement: reason)
        }
    }
}

// MARK: - Live centre

/// Computes every catalog feature's badge once at launch
/// and recomputes when the inputs change: signing material
/// imported or replaced (SigningCenter overview), token or
/// channel state flips (UserDefaults-backed), or a fresh
/// device report lands. Surfaces only read `state(for:)`.
@MainActor
final class FeatureSupportCenter: ObservableObject {
    @Published private(set) var states: [String: FeatureSupportState] = [:]

    private var cancellables: Set<AnyCancellable> = []
    private let document: GestaltManager
    private let diagnostics: HomeDiagnosticsCache
    /// The Beautify Centre probe's measured channel verdicts,
    /// fed in by the Beautify page after each probe (see
    /// `noteBeautifyProbe`). Resolver inputs, held here so a
    /// recompute keeps them; nil until the first feed.
    private var beautifyFacetAccess: Bool?
    private var beautifyContainerAccess: Bool?

    init(document: GestaltManager, diagnostics: HomeDiagnosticsCache) {
        self.document = document
        self.diagnostics = diagnostics
        tokenDefaultsSnapshot = UserDefaults.standard
            .stringArray(forKey: Self.tokenDefaultsKey)
        recompute()
        SigningCenter.shared.$overview
            .sink { [weak self] _ in self?.scheduleRecompute() }
            .store(in: &cancellables)
        NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification)
            .sink { [weak self] _ in self?.noteDefaultsChange() }
            .store(in: &cancellables)
        diagnostics.objectWillChange
            .sink { [weak self] _ in self?.scheduleRecompute() }
            .store(in: &cancellables)
        // The DVT pairing verdict lives on the shared location
        // view model: a verify passing or failing, a pairing
        // completed or forgotten, all change the virtual
        // location badge without any other input moving.
        let dvt = DVTLocationViewModel.shared
        dvt.$pairingState
            .sink { [weak self] _ in self?.scheduleRecompute() }
            .store(in: &cancellables)
        dvt.$pairingConfirmedAt
            .sink { [weak self] _ in self?.scheduleRecompute() }
            .store(in: &cancellables)
        dvt.$lastTunnelCheck
            .sink { [weak self] _ in self?.scheduleRecompute() }
            .store(in: &cancellables)
    }

    func state(for featureID: String) -> FeatureSupportState {
        states[LilaFeatureRegistry.canonicalID(featureID)] ?? .unverified
    }

    /// Recompute debounce, the same shape as the root view's
    /// diagnostics refresh: a burst of input changes (an
    /// overview landing while defaults settle and a device
    /// report refreshes) restarts the window, and one
    /// recompute runs when it closes. Every trigger keeps its
    /// meaning — each still recomputes — only the redundant
    /// immediate re-runs merge.
    private static let recomputeDebounce: Duration = .milliseconds(250)
    private var recomputeTask: Task<Void, Never>?

    private func scheduleRecompute() {
        recomputeTask?.cancel()
        recomputeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.recomputeDebounce)
            guard !Task.isCancelled else { return }
            self?.recompute()
        }
    }

    /// The one UserDefaults-backed input a recompute reads:
    /// the token store's legacy defaults copy — the primary
    /// store is the Keychain, and `Hotd0g.savedTokenStrings`
    /// falls back to this key, so a token import lands in one
    /// or the other. `UserDefaults.didChangeNotification`
    /// names no key, so the subscription snapshots this one
    /// value and schedules a recompute only when it actually
    /// changed; the launch burst of unrelated defaults writes
    /// (usage recents, motion and appearance preferences,
    /// layout order) used to recompute the whole catalogue on
    /// every write. The key literal is Hotd0g's
    /// `tokenDefaultsKey`; the wiring tests pin the two
    /// together so a rename fails loudly instead of silently
    /// disarming this filter.
    private static let tokenDefaultsKey = "Facet.sandboxTokens.v1"
    private var tokenDefaultsSnapshot: [String]?

    private func noteDefaultsChange() {
        let current = UserDefaults.standard
            .stringArray(forKey: Self.tokenDefaultsKey)
        guard current != tokenDefaultsSnapshot else { return }
        tokenDefaultsSnapshot = current
        scheduleRecompute()
    }

    /// The Beautify page feeds its probe's measured channel
    /// verdicts here (the Facet grant and the container
    /// listing, measured by `BeautifyProber`). They become
    /// resolver inputs for the recompute, so the measured
    /// verdicts land in the one state source every surface —
    /// including the Beautify page's own rows — reads, instead
    /// of the page badging rows from its own second judge.
    func noteBeautifyProbe(facetAccessAvailable: Bool?,
                           containerAccessAvailable: Bool?) {
        guard facetAccessAvailable != beautifyFacetAccess
                || containerAccessAvailable != beautifyContainerAccess else { return }
        beautifyFacetAccess = facetAccessAvailable
        beautifyContainerAccess = containerAccessAvailable
        scheduleRecompute()
    }

    /// The device facts, read from the process itself —
    /// never from a picker or a user report.
    static var osVersion: (major: Int, minor: Int, patch: Int) {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return (v.majorVersion, v.minorVersion, v.patchVersion)
    }

    private func recompute() {
        // This centre is @MainActor (as is SigningCenter), so
        // the overview is read here and passed into the
        // nonisolated builder, which must not read
        // `SigningCenter.shared` itself.
        var signals = FeatureCapabilitySignals.live(
            report: diagnostics.deviceReport,
            liveAccessAvailable: document.liveAccessVerdict,
            signingOverview: SigningCenter.shared.overview,
            signingOverviewStale: SigningCenter.shared.overviewStale,
            beautifyFacetAccessAvailable: beautifyFacetAccess,
            beautifyContainerAccessAvailable: beautifyContainerAccess)
        // The DVT pairing outcome is live view-model state the
        // nonisolated builder cannot read; this centre is on
        // the main actor with the view model, so it refines
        // the pairing signals from the real thing: the
        // effective provider (pairing gates only the built-in
        // loopback route) and this process's verify outcome.
        // "Checked and failed" is claimed only when a verify
        // actually ran and failed — the pair-verify mechanism's
        // latest recorded outcome is a failure, or the standing
        // error is a pair-verify error. The tunnel-check stamp
        // cannot testify to that: it is also written on paths
        // where the verify never ran (loopback down at the top
        // of the check, a probe that never connected), and
        // calling those a failed handshake would misstate what
        // happened; they stay outcome-less here and the
        // annotation falls back to the pairing-record reading.
        let dvt = DVTLocationViewModel.shared
        signals.dvtPairingApplicable = dvt.tunnelApp == .builtIn
        let verifyRanAndFailed = dvt.mechanisms.contains {
            $0.mechanism == .m6PairVerify && $0.outcome != .success
        } || dvt.lastError?.mechanism == .m6PairVerify
        if dvt.pairingConfirmedAt != nil {
            signals.dvtPairingOutcome = .verified
        } else if dvt.pairingState == .paired, verifyRanAndFailed {
            signals.dvtPairingOutcome = .checkedFailed
        } else {
            signals.dvtPairingOutcome = nil
        }
        // The gate's L1 tunnel verdicts, from the same
        // entitlement reading the annotation layer uses.
        // (isFreePackage only changes the gate's reason text,
        // which badges do not render; the state is unaffected.
        // It is derived from measured facts — a free/dev
        // signing method, or a bundle whose component set
        // carries no packet-tunnel extension, the Free
        // package variant — never a written-down constant.)
        let isFreePackage = signals.signingMethod == .freeOrDev
            || signals.tunnelComponentBundled == false
        var gateByFeature: [String: CapabilityGateState] = [:]
        for verdict in CapabilitySigningGate.tunnelVerdicts(
            packetTunnelAvailable: signals.packetTunnelEntitlement == true,
            isFreePackage: isFreePackage) {
            gateByFeature[verdict.featureID] = verdict.state
        }
        var next: [String: FeatureSupportState] = [:]
        for feature in LilaFeatureRegistry.visible {
            let annotation = FeatureCapabilityAnnotationResolver.annotation(
                featureID: feature.id, signals: signals,
                registryStatus: feature.status,
                staticNote: feature.compatibility ?? feature.summary)
            next[feature.id] = FeatureSupportResolver.resolve(
                featureID: feature.id,
                annotation: annotation,
                gate: gateByFeature[feature.id],
                os: Self.osVersion,
                // No live kernel-session signal exists in the
                // tree yet (the effect channel is not exposed);
                // nil keeps the badge on "not opened" instead
                // of inventing an active session.
                kernelSessionActive: nil)
        }
        if next != states { states = next }
    }
}

// MARK: - Badge view

/// The badge itself: a small dot plus words, never a wash of
/// colour (the direction-one visual rule). Actionable badges
/// are buttons where the surface allows it — they route to
/// the permission overview (certificate problems), the
/// signing health page (token problems) or the kernel lab
/// page (the experimental channel's own enable step).
struct FeatureSupportBadgeView: View {
    let featureID: String
    /// A state resolved by the caller (for rows that are not
    /// registry features — the Beautify preset anchors, whose
    /// states the centre translates from the evaluator). When
    /// set, the badge renders that state directly and never
    /// becomes a navigation link: the row itself is the link.
    private let overrideState: FeatureSupportState?
    @EnvironmentObject private var support: FeatureSupportCenter

    init(featureID: String) {
        self.featureID = featureID
        self.overrideState = nil
    }

    init(state: FeatureSupportState) {
        self.featureID = ""
        self.overrideState = state
    }

    private var state: FeatureSupportState {
        overrideState ?? support.state(for: featureID)
    }

    var body: some View {
        if overrideState == nil, case .actionable(let action) = state {
            NavigationLink {
                switch action {
                case .importToken:
                    SigningHealthView()
                case .replaceCertificate:
                    PermissionOverviewView()
                case .openSystemSetting, .installTargetApp, .addWalletCard, .makeBackupFirst:
                    PermissionOverviewView()
                case .enableExperimentalChannel:
                    // The channel is enabled in its own lab page,
                    // behind the risk acknowledgement that lives
                    // there; the badge only routes to it.
                    KernelChannelLabView()
                case .completePairing:
                    // Pairing (and its re-check) happens on the
                    // virtual location page itself; the badge
                    // only routes to it.
                    DVTLocationPage()
                }
            } label: {
                badge
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("support-badge-actionable-\(featureID)")
        } else {
            badge
        }
    }

    private var badge: some View {
        HStack(spacing: 5) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(textColor)
            if case .unsupported(let requirement) = state, !requirement.isEmpty {
                Text(requirement)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var label: String {
        switch state {
        case .available:
            return LilaCopy.localized("可用", "Available")
        case .experimental:
            return LilaCopy.localized("实验功能", "Experimental")
        case .unsupported:
            return LilaCopy.localized("系统不支持", "Not supported")
        case .actionable:
            return LilaCopy.localized("待处理", "Needs a step")
        case .kernelChannel(let active):
            return active
                ? LilaCopy.localized("内核通道 · 已激活", "Kernel channel · active")
                : LilaCopy.localized("内核通道 · 未开启", "Kernel channel · not opened")
        case .unverified:
            return LilaCopy.localized("未验证", "Unverified")
        }
    }

    private var dotColor: Color {
        switch state {
        case .available: return LilaColors.success
        case .experimental: return LilaColors.warning
        case .unsupported: return GlassTokens.dangerColor
        case .actionable: return LilaColors.warning
        case .kernelChannel(let active): return active ? LilaColors.brand : LilaColors.warning
        case .unverified: return LilaColors.muted
        }
    }

    private var textColor: Color {
        switch state {
        case .unverified: return LilaColors.muted
        default: return LilaColors.muted
        }
    }

    private var accessibilityText: String {
        switch state {
        case .unsupported(let requirement):
            return LilaCopy.localized("系统不支持", "Not supported") + "：" + requirement
        case .unverified:
            // The standing口径, also printed under the home
            // section: unverified is a missing verdict, never a
            // verdict of unusable — the row itself navigates to
            // the page carrying the per-item verdicts.
            return label + "：" + LilaCopy.localized(
                "尚未完成逐项判定，不代表不可用，点进页面可看逐项判定",
                "The per-item verdicts have not been completed yet; this does not mean it cannot be used — open the page for the per-item verdicts")
        default:
            return label
        }
    }
}
