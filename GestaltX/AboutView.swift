// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// LilaShift enhancement: open-source contributor center (About page).
// Maintainer: @steam8871. Upstream GestaltX code remains huamidev's.
// See THIRD_PARTY_NOTICES.md and docs/OPEN_SOURCE_REFERENCES.md.
import SwiftUI
import UIKit

struct AboutView: View {
    private static let changelog = GestaltBrand.lilashift.appending(path: "blob/main/CHANGELOG_ZH-CN.md")
    private static let help = GestaltBrand.lilashift.appending(path: "blob/main/docs/FAQ_ZH-CN.md")
    private static let feedback = GestaltBrand.lilashift.appending(path: "issues/new/choose")
    /// Pre-filled feedback subject (design plan §4.2), URL-encoded
    /// once here: 「紫序 LilaShift 用户反馈」.
    private static let mailSubject = "%E7%B4%AB%E5%BA%8F%20LilaShift%20%E7%94%A8%E6%88%B7%E5%8F%8D%E9%A6%88"

    @State private var mailFallbackAddress: String?
    @State private var showsSafetyNotice = false
    @State private var copiedAddress = false

    var body: some View {
        List {
            // 1. Brand header (design plan §4.1): the transparent
            // original logo at 64pt, name, version, slogan. This
            // is the ONLY place the logo is displayed in-app.
            Section {
                LilaGlassCard {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: LilaSpacing.large) {
                            BrandMark(size: 64)
                            brandIdentity.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                            BrandMark(size: 64)
                            brandIdentity
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            // 2. Contact the author (§4.2), directly under the
            // brand header: reaching a human outranks every other
            // resource when something is wrong.
            Section {
                contactRow(address: "fa@fafa888.uk", title: AL("Business Email"),
                           systemImage: "envelope.fill")
                contactRow(address: "fafa5@muse.ai", title: AL("Backup Email"),
                           systemImage: "envelope")
            } header: {
                Text(AL("Contact the Author"))
            } footer: {
                Text(AL("Tap to reach us through the Mail app — the subject is prefilled for you."))
            }
            // 3. Resources (§4.3). LilaShift has NO official
            // discussion group — none is listed here, on purpose.
            Section {
                Link(destination: GestaltBrand.website) {
                    Label(AL("Official Website"), systemImage: "globe")
                }
                Link(destination: GestaltBrand.updates) {
                    Label(L("Telegram Updates Channel"), systemImage: "paperplane")
                }
                Link(destination: Self.feedback) {
                    Label(AL("Report an Issue"), systemImage: "exclamationmark.bubble")
                }
                Link(destination: GestaltBrand.lilashift) {
                    Label(L("GitHub Repository"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                ShareLink(item: ShareLilaShift.releaseURL, message: Text(ShareLilaShift.text()),
                          preview: SharePreview(GestaltBrand.displayName, image: Image(GestaltBrand.markAsset))) {
                    Label(AL("Share Aurora"), systemImage: "square.and.arrow.up")
                }
                Link(destination: Self.changelog) {
                    Label(AL("Version History"), systemImage: "clock.arrow.circlepath")
                }
                Link(destination: Self.help) {
                    Label(AL("Help Center"), systemImage: "questionmark.circle")
                }
            } header: {
                Text(AL("Resources"))
            }
            Section {
                LabeledContent(AL("Version"), value: GestaltBrand.version)
                LabeledContent(AL("Release Type"), value: AL(GestaltBrand.releaseType))
                LabeledContent(L("Build"), value: GestaltBrand.build)
                LabeledContent(AL("Installation Requirements"), value: "iOS / iPadOS \(GestaltBrand.minimumOS)+")
                NavigationLink { OTAUpdateView() } label: {
                    Label(AL("Check for Updates"), systemImage: "arrow.trianglehead.clockwise")
                }
                NavigationLink { CompatibilityView() } label: {
                    Label(L("Compatibility"), systemImage: "iphone.badge.checkmark")
                }
            }
            // 4. Legal & licenses (§4.4): the safety notice and
            // the intro are re-readable at any time, not only
            // forced at first launch. The license page's content
            // and attribution text are untouched — only the
            // entry points and grouping changed.
            Section {
                Button {
                    showsSafetyNotice = true
                } label: {
                    Label(AL("Safety Notice"), systemImage: "exclamationmark.shield")
                }
                NavigationLink { LilaIntroView(onAccept: {}, onBrowse: {}, isReview: true) } label: {
                    Label(AL("Usage Guide"), systemImage: "book")
                }
                NavigationLink { LilaShiftPrivacyView() } label: {
                    Label(AL("Privacy Notice"), systemImage: "hand.raised")
                }
                NavigationLink { OpenSourceLegalView() } label: {
                    Label(AL("Open Source & Legal"), systemImage: "doc.text")
                }
            } header: {
                Text(AL("Legal & Licenses"))
            }
            // 5. Footer (§4.5): one quiet line.
            Section {
            } footer: {
                Text(verbatim: "\(GestaltBrand.displayName) \(GestaltBrand.version) (\(GestaltBrand.build)) · © \(String(Calendar.current.component(.year, from: .now))) LilaShift · \(AL("All Rights Reserved"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(LilaSpacing.large)
        .labelStyle(.titleAndIcon)
        .background(LilaAuroraBackground())
        .navigationTitle(AL("About Aurora"))
        .sheet(isPresented: $showsSafetyNotice) {
            WelcomeView { showsSafetyNotice = false }
        }
        .alert(AL("Mail could not be opened on this device."), isPresented: Binding(
            get: { mailFallbackAddress != nil }, set: { if !$0 { mailFallbackAddress = nil } })) {
            Button(AL("Copy Address")) {
                if let mailFallbackAddress { copy(mailFallbackAddress) }
                mailFallbackAddress = nil
            }
            Button(AL("Cancel"), role: .cancel) { mailFallbackAddress = nil }
        }
        .overlay(alignment: .bottom) {
            if copiedAddress {
                LilaToastView(toast: LilaToast(message: AL("Address Copied"), systemImage: "doc.on.doc.fill"))
                    .padding(.bottom, LilaSpacing.large)
            }
        }
        .task(id: copiedAddress) {
            guard copiedAddress else { return }
            try? await Task.sleep(for: .seconds(2))
            copiedAddress = false
        }
    }

    private var brandIdentity: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            Text(verbatim: GestaltBrand.displayName)
                .font(.title.weight(.bold))
            Text(AL("Version") + " \(GestaltBrand.version) (\(GestaltBrand.build))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(AL("Your iPhone, styled your way."))
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// One contact row (§4.2): 32pt pedestal + brand icon, title
    /// and address, trailing jump-out glyph. Tap opens Mail with
    /// the subject prefilled; if no mail account is configured
    /// the open fails and the fallback alert offers copying the
    /// address. Long-press copies the address directly.
    private func contactRow(address: String, title: String, systemImage: String) -> some View {
        Button {
            openMail(to: address)
        } label: {
            HStack(spacing: LilaSpacing.medium) {
                Image(systemName: systemImage)
                    .font(.body)
                    .foregroundStyle(LilaColors.brand)
                    .frame(width: 32, height: 32)
                    .background(LilaColors.brand.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(verbatim: address)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(address), \(AL("Tap to send an email"))")
        .contextMenu {
            Button {
                copy(address)
            } label: {
                Label(AL("Copy Address"), systemImage: "doc.on.doc")
            }
        }
    }

    private func openMail(to address: String) {
        guard let url = URL(string: "mailto:\(address)?subject=\(Self.mailSubject)") else {
            mailFallbackAddress = address
            return
        }
        UIApplication.shared.open(url) { success in
            if !success { mailFallbackAddress = address }
        }
    }

    private func copy(_ address: String) {
        UIPasteboard.general.string = address
        copiedAddress = true
    }
}

private struct LilaShiftPrivacyView: View {
    var body: some View {
        List {
            Text(AL("Network checks contact their selected endpoints. Sharing and exporting are optional."))
            Text(AL("Do not attach recovery keys, subscription URLs, device identifiers or backup files to public reports."))
            Text(AL("Network library backups do not contain the device Keychain or restore system network settings."))
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(AL("Privacy Notice"))
    }
}

struct OpenSourceLegalView: View {
    var body: some View {
        List {
            Section(L("Open Source & Acknowledgements")) {
                LabeledContent(L("Original Project"), value: "GestaltX")
                LabeledContent(L("Original Author"), value: "huamidev")
                LabeledContent(L("Enhanced Version Maintainer"), value: GestaltBrand.developer)
                NavigationLink { LicenseTextView(name: "GestaltX-GPL-3.0", title: "GNU GPL v3") } label: {
                    LabeledContent(L("Open Source License"), value: "GNU GPL v3.0")
                }
                Text(L("The enhanced version is distributed under the GNU GPL v3.0. Its complete corresponding source is distributed with the release."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                Text("Based on GestaltX by huamidev")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
            Section {
                licenseRow("Third-Party Notices", file: "ThirdPartyNotices")
                licenseRow("GNU GPL v3", file: "GestaltX-GPL-3.0")
                licenseRow("Erosion · GPL v3", file: "Erosion-GPL-3.0")
                licenseRow("Gester · MIT", file: "Gester-MIT")
                licenseRow("ZIPFoundation · MIT", file: "ZIPFoundation-MIT")
                licenseRow("Primer Octicons · MIT", file: "Primer-Octicons-MIT")
                licenseRow("AirCard · MIT", file: "AirCard-MIT")
            } header: {
                Text(L("Third-Party Licenses"))
            } footer: {
                Text(L("License texts shown here are bundled with the app. Research references and development tools are MIT- or GPL-licensed at their upstream repositories; their texts are not bundled because their code is not shipped in the app."))
                    .font(.footnote)
            }
            Section(L("Full Source Code")) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Original Project URL")).font(.caption).foregroundStyle(.secondary)
                    Link("https://github.com/huami1314/GestaltX", destination: GestaltBrand.projects)
                        .font(.subheadline)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Enhanced Source URL")).font(.caption).foregroundStyle(.secondary)
                    Link("https://github.com/fafa888uk/LilaShift-3.0", destination: GestaltBrand.lilashift)
                        .font(.subheadline)
                }
                .padding(.vertical, 4)
            }
            Section(L("Disclaimer")) {
                Text(L("LilaShift is an unofficial enhancement project. It is not affiliated with Apple or any upstream project."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("Modifying device features carries compatibility and data risks. Back up your device before applying changes."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(L("The complete source code is provided under the applicable open-source licenses."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
            } footer: {
                aboutFooter.padding(.top, 8)
            }
        }
        .listSectionSpacing(20)
        .safeAreaPadding(.bottom, 20)
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(AL("Open Source & Legal"))
    }

    private func licenseRow(_ title: String, file: String) -> some View {
        NavigationLink { LicenseTextView(name: file, title: title) } label: {
            Text(title)
        }
    }

    private var aboutFooter: some View {
        let year = Calendar.current.component(.year, from: .now)
        return VStack(spacing: 8) {
            Text("\(L("LilaShift")) \(GestaltBrand.version) (\(GestaltBrand.build))")
                .foregroundStyle(.secondary)
            Text("Based on GestaltX by huamidev · Enhanced by @steam8871")
                .foregroundStyle(.secondary.opacity(0.7))
            Text("© \(String(year)) huamidev. Licensed under the GNU GPL v3.")
                .foregroundStyle(.secondary.opacity(0.5))
        }
        .font(.caption)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

struct CompatibilityView: View {
    var body: some View {
        List {
            Section(L("Compatibility")) {
                LabeledContent(AL("Installation Requirements"), value: "iOS / iPadOS \(GestaltBrand.minimumOS)+")
                Text(AL("The local workspace and network tools do not require access to protected system files."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(AL("Live MobileGestalt reads depend on the actual system build and authorized file access. Availability is verified on the device."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(AL("Live capability queries, reading a plist, and writing the system cache have separate access requirements."))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(LilaAuroraBackground())
        .navigationTitle(L("Compatibility"))
    }
}
struct LicenseTextView: View {
    let name: String
    let title: String
    var source: URL? = nil
    /// The license paragraphs, loaded once in `.task`. The old
    /// computed property re-read the bundle file on every body
    /// evaluation; the file is small and local, but there is no
    /// reason to read it more than once.
    @State private var paragraphs: [String] = []
    /// Reads and reflows a bundled license text for a phone screen.
    /// GPL's source text is wrapped at fixed columns, so paragraphs
    /// are rejoined on whitespace. Returns a fallback paragraph when
    /// the file cannot be loaded.
    private static func loadParagraphs(name: String) -> [String] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [L("License text could not be loaded.")] }
        return text.components(separatedBy: "\n\n").map { paragraph in
            paragraph.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }.filter { !$0.isEmpty }
    }
    private func isHeading(_ text: String) -> Bool {
        (text.count < 90 && text == text.uppercased()) || text == "Preamble"
            || text.range(of: #"^\d+\. [A-Z]"#, options: .regularExpression) != nil
            || text == "How to Apply These Terms to Your New Programs"
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .font(isHeading(paragraph) ? .headline : .body)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            .environment(\.layoutDirection, .leftToRight)
            .padding(20).frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .background(LilaAuroraBackground())
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .task { paragraphs = Self.loadParagraphs(name: name) }
        .toolbar {
            if let source {
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: source) {
                        Image("GitHubMark").renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22)
                    }.accessibilityLabel(L("GitHub Repository"))
                }
            }
        }
    }
}
