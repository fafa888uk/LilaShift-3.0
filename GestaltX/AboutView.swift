// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// LilaShift enhancement: open-source contributor center (About page).
// Maintainer: @steam8871. Upstream GestaltX code remains huamidev's.
// See THIRD_PARTY_NOTICES.md and docs/OPEN_SOURCE_REFERENCES.md.
import SwiftUI

struct AboutView: View {
    private static let changelog = GestaltBrand.lilashift.appending(path: "blob/main/CHANGELOG_ZH-CN.md")
    private static let help = GestaltBrand.lilashift.appending(path: "blob/main/docs/FAQ_ZH-CN.md")
    private static let feedback = GestaltBrand.lilashift.appending(path: "issues/new/choose")

    var body: some View {
        List {
            Section {
                LilaGlassCard {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: LilaSpacing.large) {
                            BrandMark(size: 60)
                            brandIdentity.fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: LilaSpacing.medium) {
                            BrandMark(size: 60)
                            brandIdentity
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                Link(destination: GestaltBrand.website) {
                    Label(AL("Official Website"), systemImage: "globe")
                }
                Link(destination: GestaltBrand.lilashift) {
                    Label(L("GitHub Repository"), systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: GestaltBrand.updates) {
                    Label(L("Telegram Updates Channel"), systemImage: "paperplane")
                }
                if let discussion = GestaltBrand.discussion {
                    Link(destination: discussion) {
                        Label(AL("Telegram Discussion Group"), systemImage: "person.2")
                    }
                }
                Link(destination: GestaltBrand.contact) {
                    Label(AL("Contact Developer"), systemImage: "person.crop.circle")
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
                Link(destination: Self.feedback) {
                    Label(AL("Report an Issue"), systemImage: "exclamationmark.bubble")
                }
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
                NavigationLink { LilaShiftPrivacyView() } label: {
                    Label(AL("Privacy Notice"), systemImage: "hand.raised")
                }
                NavigationLink { OpenSourceLegalView() } label: {
                    Label(AL("Open Source & Legal"), systemImage: "doc.text")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(LilaSpacing.large)
        .labelStyle(.titleAndIcon)
        .background(LilaAuroraBackground())
        .navigationTitle(AL("About Aurora"))
    }

    private var brandIdentity: some View {
        VStack(alignment: .leading, spacing: LilaSpacing.xSmall) {
            Text(verbatim: GestaltBrand.displayName).font(LilaTypography.brandTitle)
            Text(verbatim: "\(GestaltBrand.englishName) · \(GestaltBrand.developer)")
                .font(LilaTypography.body)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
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
