// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
// LilaShift enhancement: open-source contributor center (About page).
// Maintainer: @steam8871. Upstream GestaltX code remains huamidev's.
// See THIRD_PARTY_NOTICES.md and docs/OPEN_SOURCE_REFERENCES.md.
import SwiftUI
import UIKit

struct AboutView: View {
    private static var changelog: URL {
        GestaltBrand.lilashift.appending(path: LilaLanguage.isChinese
                                        ? "blob/main/CHANGELOG_ZH-CN.md" : "blob/main/CHANGELOG.md")
    }
    private static let help = GestaltBrand.help
    private static let feedback = GestaltBrand.lilashift.appending(path: "issues/new/choose")

    @State private var mailFallbackAddress: String?
    @State private var showsSafetyNotice = false
    @State private var copiedAddress = false

    var body: some View {
        List {
            // The transparent mark is shared with onboarding and the profile.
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
            Section {
                contactRow(address: "fa@fafa888.uk", title: AL("Business Email"),
                           systemImage: "envelope.fill")
                Link(destination: GestaltBrand.contact) { Label(GestaltBrand.developer, systemImage: "paperplane") }
            } header: {
                Text(AL("Contact the Author"))
            } footer: {
                Text(AL("Tap to reach us through the Mail app — the subject is prefilled for you."))
            }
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
                          preview: SharePreview(GestaltBrand.productTitle, image: Image(GestaltBrand.markAsset, bundle: LilaResources.bundle))) {
                    Label(LilaCopy.localized("分享紫序", "Share LilaShift"), systemImage: "square.and.arrow.up")
                }
                // Version history comes from the in-app OTA
                // history (the signed release manifest), so it
                // matches what this build can actually install;
                // the external changelog is the GitHub main
                // branch and may describe unreleased work.
                NavigationLink { OTAUpdateView() } label: {
                    Label(AL("Version History"), systemImage: "clock.arrow.circlepath")
                }
                Link(destination: Self.changelog) {
                    Label(LilaCopy.localized("更新日志（GitHub 主分支）", "Changelog (GitHub main)"),
                          systemImage: "doc.text")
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
            Section {
            } footer: {
                Text(verbatim: "\(GestaltBrand.productTitle) \(GestaltBrand.version) (\(GestaltBrand.build)) · © \(String(Calendar.current.component(.year, from: .now))) LilaShift · \(AL("All Rights Reserved"))")
                    .font(.caption)
                    .foregroundStyle(LilaColors.muted)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(LilaSpacing.large)
        .labelStyle(.titleAndIcon)
        .background(LilaAuroraBackground())
        .navigationTitle(LilaCopy.localized("关于紫序", "About LilaShift"))
        .sheet(isPresented: $showsSafetyNotice) {
            WelcomeView(onContinue: { showsSafetyNotice = false }, isReview: true)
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
            Text(verbatim: GestaltBrand.productTitle)
                .font(.title.weight(.bold))
            Text(AL("Version") + " \(GestaltBrand.version) (\(GestaltBrand.build))")
                .font(.footnote)
                .foregroundStyle(LilaColors.muted)
            Text(AL("Your iPhone, styled your way."))
                .font(LilaTypography.body)
                .foregroundStyle(LilaColors.muted)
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
                        .foregroundStyle(LilaColors.muted)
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
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        let subject = LilaCopy.localized("紫序 LilaShift 用户反馈", "LilaShift feedback")
        components.queryItems = [URLQueryItem(name: "subject", value: subject)]
        guard let url = components.url else {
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

struct LilaShiftPrivacyView: View {
    var body: some View {
        List {
            Section {
                Text(LilaCopy.localized("收藏、最近使用和偏好保存在本机。偏好 JSON 文件未加密，包含最近使用记录。卸载前请将要保留的备份导出到“文件”。",
                                        "Favorites, recent activity and preferences are local. The unencrypted preferences JSON includes recent activity. Export copies to Files before uninstalling."))
                Text(LilaCopy.localized("创作页仅导入你选择的图片。清理预览缓存会移除缩略图，保留素材库原图。",
                                        "Create imports only the images you select. Clearing the preview cache removes thumbnails and keeps originals."))
            } header: {
                Text(LilaCopy.localized("本机数据", "On this device"))
            }
            Section {
                Text(LilaCopy.localized("检测 AI 服务时，紫序只向所选站点发出 HTTPS HEAD 请求。对方可看到出口 IP。请求不附带 API 密钥、订阅凭据、照片或备份文件。",
                                        "AI service checks send an HTTPS HEAD request to the selected sites. They can see your public IP. The request excludes API keys, subscription credentials, photos and backups."))
                Text(LilaCopy.localized("刷新订阅会联系对应的服务商。启用自动检查更新后，紫序会定期请求版本信息。",
                                        "Refreshing subscriptions contacts their providers. Automatic update checks periodically request release information."))
            } header: {
                Text(LilaCopy.localized("何时联网", "Network requests"))
            }
            Section {
                Text(LilaCopy.localized("网络备份单独加密。请分开保管恢复密钥和备份。导出的节点配置可能含连接凭据，请勿公开分享。",
                                        "Network backups are encrypted separately. Keep your recovery key apart from the backup. Exported node configurations can include credentials and should stay private."))
                Text(AL("Network library backups do not contain the device Keychain or restore system network settings."))
                Text(AL("Do not attach recovery keys, subscription URLs, device identifiers or backup files to public reports."))
            } header: {
                Text(LilaCopy.localized("分享和导出", "Sharing and export"))
            }
        }
        .lilaPageBackground()
        .foregroundStyle(LilaColors.ink)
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
                    .foregroundStyle(LilaColors.muted)
                    .padding(.vertical, 4)
                Text(LilaCopy.localized("紫序基于 huamidev 的开源项目 GestaltX 开发。",
                                        "Based on GestaltX by huamidev"))
                    .font(.subheadline)
                    .foregroundStyle(LilaColors.muted)
                    .padding(.vertical, 4)
            }
            Section {
                // BEGIN bundled license rows
                licenseRow(L("Third-Party Notices"), file: "ThirdPartyNotices")
                licenseRow("GNU GPL v3", file: "GestaltX-GPL-3.0")
                licenseRow("AirCard · MIT", file: "AirCard-MIT")
                licenseRow("AppleLens · MIT", file: "AppleLens-MIT")
                licenseRow("Camlo · GPL-3.0", file: "Camlo-GPL-3.0")
                licenseRow("DeviceKit · MIT", file: "DeviceKit-MIT")
                licenseRow("Erosion · GPL-3.0", file: "Erosion-GPL-3.0")
                licenseRow("GeoPort · GPL-3.0", file: "GeoPort-GPL-3.0")
                licenseRow("Gester · MIT", file: "Gester-MIT")
                licenseRow("idevice · MIT", file: "idevice-MIT")
                licenseRow("ip-tools · MIT", file: "ip-tools-MIT")
                licenseRow("LibYAML · MIT", file: "LibYAML-MIT")
                licenseRow("MiniWatts · Apache-2.0", file: "MiniWatts-Apache-2.0")
                licenseRow("OpenSSL · Apache-2.0", file: "OpenSSL-Apache-2.0")
                licenseRow("Primer-Octicons · MIT", file: "Primer-Octicons-MIT")
                licenseRow("pymobiledevice3 · GPL-3.0", file: "pymobiledevice3-GPL-3.0")
                licenseRow("Reloc · AGPL-3.0", file: "Reloc-AGPL-3.0")
                licenseRow("Signer · MIT", file: "Signer-MIT")
                licenseRow("sing-box · GPL-3.0-or-later", file: "sing-box-GPL-3.0-or-later")
                licenseRow("WQGuard · MIT", file: "WQGuard-MIT")
                licenseRow("Yams · MIT", file: "Yams-MIT")
                licenseRow("ZIPFoundation · MIT", file: "ZIPFoundation-MIT")
                licenseRow("ZSign · MIT", file: "ZSign-MIT")
                // END bundled license rows
            } header: {
                Text(L("Third-Party Licenses"))
            } footer: {
                Text(LilaCopy.localized("以上文本随应用提供。各项目的引用方式与来源见第三方声明。",
                                        "These texts are bundled with the app. See Third-Party Notices for usage and sources."))
                    .font(.footnote)
            }
            Section(L("Full Source Code")) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Original Project URL")).font(.caption).foregroundStyle(LilaColors.muted)
                    Link(GestaltBrand.projects.absoluteString, destination: GestaltBrand.projects)
                        .font(.subheadline)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Enhanced Source URL")).font(.caption).foregroundStyle(LilaColors.muted)
                    Link("https://github.com/fafa888uk/LilaShift-3.0", destination: GestaltBrand.lilashift)
                        .font(.subheadline)
                }
                .padding(.vertical, 4)
            }
            Section(L("Disclaimer")) {
                Text(L("LilaShift is an unofficial enhancement project. It is not affiliated with Apple or any upstream project."))
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
                Text(L("Modifying device features carries compatibility and data risks. Back up your device before applying changes."))
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
                Text(L("The complete source code is provided under the applicable open-source licenses."))
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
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
                .foregroundStyle(LilaColors.muted)
            Text(LilaCopy.localized("原项目：huamidev 的 GestaltX · 增强版：\(GestaltBrand.developer)",
                                    "Based on GestaltX by huamidev · Enhanced by \(GestaltBrand.developer)"))
                .foregroundStyle(LilaColors.muted)
            Text(LilaCopy.localized("© \(String(year)) huamidev。遵循 GNU GPL v3 许可。",
                                    "© \(String(year)) huamidev. Licensed under the GNU GPL v3."))
                .foregroundStyle(LilaColors.muted)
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
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
                Text(AL("Live MobileGestalt reads depend on the actual system build and authorized file access. Availability is verified on the device."))
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
                Text(AL("Live capability queries, reading a plist, and writing the system cache have separate access requirements."))
                    .font(.subheadline).foregroundStyle(LilaColors.muted)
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
    nonisolated static func loadParagraphs(name: String) -> [String] {
        guard let url = LilaResources.bundle.url(forResource: name, withExtension: "txt")
                ?? LilaResources.bundle.url(forResource: name, withExtension: "txt", subdirectory: "Licenses"),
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
        .task(id: name) {
            let file = name
            let contents = await Task.detached(priority: .utility) { Self.loadParagraphs(name: file) }.value
            guard !Task.isCancelled else { return }
            paragraphs = contents
        }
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
