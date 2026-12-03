// SPDX-License-Identifier: GPL-3.0-only
// The merged official-API tools page (LilaShift 5.0.0 merge).
// One destination hosting every feature that uses only public
// Apple APIs: screen brightness write, the intelligence report,
// the resource monitor, the live monitoring charts, the network
// egress check, the wallpaper studio, the Camlo creation studio
// (Wave 2, W9 Camlo: morph, parallax, cutout, particles, video
// budget, day/night pair, try-on preview, installed lock-screen
// management, `.tendies` X-Ray — all export-only, nothing writes
// the Lock Screen), the local plist workspace, the session log, the
// app appearance mode, the W10 wallet card / passcode previews
// and pairing-file check, and the two W12 upstream pairing guides
// (guidance only: they do not pair devices or capture sounds).
// Nothing on this page writes MobileGestalt,
// eSIM, Apple Intelligence eligibility, the system appearance,
// wallet cards, or another app's container. The full 4.2.0
// feature set (including the sandbox-escape-backed writes) stays
// reachable from the rest of the app; this page adds to it, it
// does not replace it.
import SwiftUI

struct OfficialToolsPage: View {
    @Environment(\.usesAuroraCatalogRoutes) private var usesAuroraRoutes

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BrightnessWriteView()
                } label: {
                    Label("屏幕亮度写入", systemImage: "sun.max")
                }
                NavigationLink {
                    W7IntelligenceReportView()
                } label: {
                    Label(W7IntelligenceReportView.title, systemImage: "doc.text.magnifyingglass")
                }
                NavigationLink {
                    W8ResourceMonitorView()
                } label: {
                    Label(W8ResourceMonitorView.title, systemImage: "waveform.path")
                }
                NavigationLink {
                    W8LiveChartsView()
                } label: {
                    Label(W8LiveChartsView.title, systemImage: "chart.xyaxis")
                }
                NavigationLink {
                    NetworkCheckView()
                } label: {
                    Label("network.title", systemImage: "network")
                }
                NavigationLink {
                    W9WallpaperStudioView()
                } label: {
                    Label(W9WallpaperStudioView.title, systemImage: "photo.stack")
                }
                NavigationLink {
                    CamloStudioView()
                } label: {
                    Label(L("Camlo Studio"), systemImage: "wand.and.stars")
                }
                NavigationLink {
                    LocalPlistWorkspaceView()
                } label: {
                    Label("本地plist工作区", systemImage: "doc.badge.gearshape")
                }
                NavigationLink {
                    W10WalletCardView()
                } label: {
                    Label(W10WalletCardView.title, systemImage: "creditcard.fill")
                }
                NavigationLink {
                    W10PasscodeThemeView()
                } label: {
                    Label(W10PasscodeThemeView.title, systemImage: "lock.circle")
                }
                NavigationLink {
                    W10PairingFileView()
                } label: {
                    Label(W10PairingFileView.title, systemImage: "link")
                }
                NavigationLink {
                    UnifiedOperationLogView()
                } label: {
                    Label("会话日志", systemImage: "list.bullet.rectangle")
                }
            }

            Section {
                NavigationLink {
                    W12PairingGuideView(guide: W12PairingGuide.pairing)
                } label: {
                    Label("设备配对指引", systemImage: "link")
                }
                NavigationLink {
                    W12PairingGuideView(guide: W12PairingGuide.capture)
                } label: {
                    Label("通知声音捕获指引", systemImage: "dot.radiowaves.left.and.right")
                }
            } header: {
                Text(L("Device Pairing & Sound Capture"))
            } footer: {
                Text(L("Guides only: LilaShift does not pair devices or capture sounds."))
            }

            Section {
                if usesAuroraRoutes {
                    NavigationLink(value: AuroraCatalogRoute(featureID: "page.appearance")) {
                        Label(AL("Settings"), systemImage: "gearshape")
                    }
                } else {
                    W11AppearanceSettingsRow()
                    LilaAppLanguageSettingsRow()
                }
            } header: {
                Text("appearance.heading")
            }
            // W11: the scope note ("Changes only LilaShift…") used
            // to be this section's footer; it is the appearance
            // row's subtitle now, so it appears once, next to the
            // control, instead of twice on the page.
        }
        .navigationTitle(L("Official API Tools"))
    }
}
