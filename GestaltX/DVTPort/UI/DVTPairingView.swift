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
    @ObservedObject var viewModel: DVTLocationViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: GlassTokens.cardSpacing) {
                    Text(L("dvt.pairing.start_hint"))
                        .font(GlassTokens.cardSubtitleFont)
                        .foregroundStyle(.secondary)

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
                                    .font(.system(size: 44, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.gestaltAccent)
                                Text(L(DVTStrings.Pairing.codeHint))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Text(String(format: L(DVTStrings.Pairing.countdown),
                                          Int(viewModel.pairingSecondsRemaining)))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.gestaltAccent)
                                Button(L(DVTStrings.Pairing.cancel)) {
                                    viewModel.cancelPairing()
                                }
                                .buttonStyle(GlassPrimaryButtonStyle())
                            }
                            .padding(GlassTokens.cardPadding)
                            .frame(maxWidth: .infinity)
                        }
                    } else if let error = viewModel.lastError,
                              viewModel.pairingState != .paired {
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
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }

    private func stepRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.gestaltAccent, in: Circle())
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
    }
}
