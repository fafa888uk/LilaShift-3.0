// SPDX-License-Identifier: GPL-3.0-only
// DVT pairing sheet (iOS 27+ device-initiated pairing,
// audit §3.3, mechanisms M7/M8).
//
// The user leaves the app for Settings → Privacy & Security →
// Developer Mode → Pair with LilaShift, so the 6-digit code
// must stay visible outside the app: the engine delivers it
// by local-notification banner + clipboard, and this sheet
// shows it in-app via the `onPIN` callback. The code is
// displayed once, never logged, never persisted; it expires
// with the attempt.
//
// G-1 is stated on this sheet, not hidden: every pairing
// generates a FRESH host identity, so a re-pairing repeats
// the whole Settings flow — there is no "one-tap reconnect".
// U-A is stated too: if the device never shows LilaShift in
// Settings, the broadcast may not have been discovered
// (unverified), which is not the same as "wrong code".
import SwiftUI

/// The pairing sheet, driven by `DVTLocationViewModel`.
struct DVTPairingView: View {
    /// The pairing code scales with Dynamic Type (design plan
    /// 3.1; was a fixed 44pt).
    @ScaledMetric(relativeTo: .largeTitle) private var codePointSize: CGFloat = 44
    @ObservedObject var viewModel: DVTLocationViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: GlassTokens.cardSpacing) {
                    Text(L("dvt.pairing.start_hint"))
                        .font(GlassTokens.cardSubtitleFont)
                        .foregroundStyle(.secondary)

                    // The pairable host exists only while an
                    // attempt is open; say which state it is in
                    // even when no attempt is running, so the
                    // leftover Settings entry is not mistaken
                    // for a live endpoint.
                    Label(hostStatusText, systemImage: viewModel.pairingActive
                          ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(viewModel.pairingActive ? Color.gestaltAccent : .secondary)
                        .accessibilityIdentifier("dvt.pairing.hostStatus")

                    GlassCard(cornerRadius: GlassTokens.cardRadius) {
                        VStack(alignment: .leading, spacing: 10) {
                            stepRow(number: 1, text: L("dvt.pairing.step_developer_mode"))
                            stepRow(number: 2, text: L("dvt.pairing.step_pair"))
                            stepRow(number: 3, text: L("dvt.pairing.step_code"))
                        }
                        .padding(GlassTokens.cardPadding)
                    }

                    if viewModel.pairingActive {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(spacing: 10) {
                                Text(L(DVTStrings.Pairing.codeTitle))
                                    .font(GlassTokens.cardTitleFont)
                                Text(viewModel.pairingCode ?? L("dvt.pairing.no_code_yet"))
                                    .font(.system(size: codePointSize, weight: .bold, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(Color.gestaltAccent)
                                // fix14 (5.1.1), F: the four phases
                                // each render their own line — the
                                // old single "waiting" text hid
                                // "connected but silent" entirely.
                                Text(pairingPhaseText)
                                    .font(.subheadline.weight(.semibold))
                                    .multilineTextAlignment(.center)
                                if viewModel.pairingPhase == .handshakeUnresponsive {
                                    Text(L(DVTStrings.Pairing.phaseUnresponsiveHint))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                                Text(L(DVTStrings.Pairing.codeHint))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Text(String(format: L(DVTStrings.Pairing.countdown),
                                          Int(viewModel.pairingSecondsRemaining)))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.gestaltAccent)
                                HStack(spacing: 8) {
                                    if viewModel.pairingPhase == .handshakeUnresponsive {
                                        Button(L(DVTStrings.Pairing.retryButton)) {
                                            viewModel.retryPairing()
                                        }
                                        .buttonStyle(GlassPrimaryButtonStyle())
                                    }
                                    Button(L(DVTStrings.Pairing.cancel)) {
                                        viewModel.cancelPairing()
                                    }
                                    .buttonStyle(GlassPrimaryButtonStyle())
                                }
                            }
                            .padding(GlassTokens.cardPadding)
                            .frame(maxWidth: .infinity)
                        }
                    } else if isPairingTimedOut {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(alignment: .leading, spacing: 6) {
                                // fix14 (5.1.1), F state 4: the
                                // timeout says WHERE it stopped,
                                // not just "timed out".
                                Text(viewModel.pairingTimeoutMessageKey().map { L($0) } ?? L(DVTStrings.Error.timedOut))
                                    .font(.subheadline.weight(.semibold))
                                Text(L(DVTStrings.Recovery.timedOut))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Button(L(DVTStrings.Pairing.retryButton)) {
                                    viewModel.startPairing()
                                }
                                .buttonStyle(GlassPrimaryButtonStyle())
                            }
                            .padding(GlassTokens.cardPadding)
                        }
                    } else if let error = viewModel.lastError,
                              viewModel.pairingState != .paired || error.isPairingPublicationFailure {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L(error.messageKey))
                                    .font(.subheadline.weight(.semibold))
                                Text(L(error.recoveryKey))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(GlassTokens.cardPadding)
                        }
                    }

                    if viewModel.pairingState == .paired {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(L("dvt.pairing.success"), systemImage: "checkmark.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(GlassTokens.successColor)
                                if let peer = viewModel.pairedDeviceDescription {
                                    Text(peer)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                // The Settings entry left behind by
                                // pairing is inert outside the
                                // pairing window; say so here, where
                                // the user lands right after pairing,
                                // instead of letting the system's
                                // interruption alert explain it.
                                Text(L(DVTStrings.Pairing.settingsEntryNote))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(GlassTokens.cardPadding)
                        }
                    }

                    // fix14 (5.1.1), C: the banner channel was
                    // refused — say so, and point at the in-app
                    // code / clipboard instead of hiding it.
                    if viewModel.pairingNotificationUnavailable {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            Text(L(DVTStrings.Pairing.notificationDenied))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(GlassTokens.cardPadding)
                        }
                    }

                    // fix14 (5.1.1), E: a retry was refused
                    // because the previous accept has not
                    // returned yet — say so, with a re-check.
                    if viewModel.pairingRetryBlocked {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L(DVTStrings.Pairing.retryBlocked))
                                    .font(.subheadline.weight(.semibold))
                                Button(L(DVTStrings.Pairing.retryBlockedRecheck)) {
                                    viewModel.refreshPairingGate()
                                }
                                .buttonStyle(GlassSecondaryButtonStyle())
                            }
                            .padding(GlassTokens.cardPadding)
                        }
                    }

                    // fix14 (5.1.1), D: in-app diagnostics.
                    // Events carry no secret material (see
                    // `DVTPairingDiagnostics`); the export is a
                    // plain text file for sharing back.
                    if !viewModel.pairingDiagnostics.isEmpty {
                        GlassCard(cornerRadius: GlassTokens.cardRadius) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L(DVTStrings.Pairing.diagnosticsTitle))
                                    .font(GlassTokens.cardTitleFont)
                                ForEach(viewModel.pairingDiagnostics.suffix(12)) { event in
                                    Text(diagnosticLine(event))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                HStack(spacing: 8) {
                                    Button(L(DVTStrings.Pairing.diagnosticsExport)) {
                                        viewModel.exportDiagnostics()
                                    }
                                    .buttonStyle(GlassSecondaryButtonStyle())
                                    if let url = viewModel.diagnosticsExportURL {
                                        ShareLink(item: url)
                                            .buttonStyle(GlassSecondaryButtonStyle())
                                    }
                                }
                            }
                            .padding(GlassTokens.cardPadding)
                        }
                    }

                    Text(L("dvt.pairing.fresh_identity_note"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(L("dvt.pairing.discovery_note"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if !viewModel.pairingActive {
                        Button(L("dvt.pairing.start_button")) {
                            viewModel.startPairing()
                        }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    }
                }
                .padding(GlassTokens.pageMargin)
            }
            .background(GlassBackground())
            .navigationTitle(L("dvt.pairing.start_title"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                viewModel.refreshPairingGate()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }

    /// Whether the pairing phase is a timeout (fix14, F state
    /// 4): the timeout card replaces the generic error card.
    private var isPairingTimedOut: Bool {
        if case .timedOut = viewModel.pairingPhase { return true }
        return false
    }

    /// Host state line, visible with or without a live attempt:
    /// while an attempt is open it follows the phase; otherwise
    /// it states plainly that the host is not waiting.
    private var hostStatusText: String {
        guard viewModel.pairingActive else { return L(DVTStrings.Pairing.hostIdle) }
        if viewModel.pairingPhase == .waitingForDevice {
            return L(DVTStrings.Pairing.hostWaiting)
        }
        return pairingPhaseText
    }

    /// The phase line for the live pairing card (fix14, F).
    private var pairingPhaseText: String {
        switch viewModel.pairingPhase {
        case .idle, .waitingForDevice:
            return L(DVTStrings.Pairing.phaseWaiting)
        case .deviceConnected:
            return L(DVTStrings.Pairing.phaseConnected)
        case .handshakeUnresponsive:
            return L(DVTStrings.Pairing.phaseUnresponsive)
        case .timedOut:
            return viewModel.pairingTimeoutMessageKey().map { L($0) }
                ?? L(DVTStrings.Error.timedOut)
        }
    }

    private static let diagnosticTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private func diagnosticLine(_ event: DVTPairingDiagnosticEvent) -> String {
        let time = Self.diagnosticTimeFormatter.string(from: event.timestamp)
        if event.detail.isEmpty {
            return "\(time) [\(event.generation)] \(event.kind.rawValue)"
        }
        return "\(time) [\(event.generation)] \(event.kind.rawValue) \(event.detail)"
    }

    private func stepRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(NativeDesign.onTint)
                .frame(width: 24, height: 24)
                .background(Color.gestaltAccent, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
    }
}
