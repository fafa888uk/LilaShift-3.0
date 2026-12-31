// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// LilaShift modification: rebranded "Welcome to GestaltX" to LilaShift; iOS compatibility range updated.
// Maintainer: @steam8871. Upstream GestaltX code remains huamidev's.
import SwiftUI

struct WelcomeView: View {
    let onContinue: () -> Void
    /// The second exit (design plan §2, page 4): browse read-only
    /// first; the notice returns at the first write intent. Nil in
    /// contexts where browsing without accepting is not offered.
    var onBrowse: (() -> Void)? = nil
    var isReview = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: LilaSpacing.medium) {
                        BrandMark(size: 52)
                        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
                            Text(verbatim: GestaltBrand.productTitle).font(.title3.bold())
                            Text(GestaltBrand.versionLabel)
                                .font(.subheadline.monospacedDigit()).foregroundStyle(LilaColors.muted)
                        }
                    }.padding(.vertical, LilaSpacing.small)
                }
                Section(L("Compatibility")) {
                    LabeledContent(AL("Installation Requirements"), value: "iOS / iPadOS \(GestaltBrand.minimumOS)+")
                    LabeledContent(LilaCopy.localized("当前系统", "Current System"),
                                   value: UIDevice.current.systemName + " " + UIDevice.current.systemVersion)
                    Text(LilaCopy.localized("达到安装要求后，仍需单独确认各项功能的可用性。",
                                            "Each feature has its own requirements beyond installation."))
                        .font(.subheadline)
                    Text(L("System access and available features vary by OS version, device and signing."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
                Section(L("Disclaimer")) {
                    Text(L("Changing MobileGestalt may cause system instability, missing features or a boot loop. Recovering the device may require a restore."))
                    Text(L("Back up your device before making changes, and export a copy of the original plist."))
                    Text(L("Capability flags cannot add missing hardware. Some changes require a device restart."))
                    Text(L("Use only devices you own or are authorized to manage. You are responsible for the changes you choose to apply."))
                    Text(L("This software is provided without warranty. Read the included license before use."))
                        .font(.footnote).foregroundStyle(LilaColors.muted)
                }
            }
            .lilaPageBackground()
            .navigationTitle(isReview ? AL("Safety Notice") : L("Welcome"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: LilaSpacing.small) {
                    Button(action: onContinue) {
                        Text(isReview ? L("Done") : L("I Understand, Get Started"))
                            .fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    if let onBrowse {
                        Button(action: onBrowse) {
                            Text(L("Just Look Around First")).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered).controlSize(.large)
                    }
                }
                .padding(LilaSpacing.large)
                .background(LilaColors.secondarySurface)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .interactiveDismissDisabled()
    }
}
