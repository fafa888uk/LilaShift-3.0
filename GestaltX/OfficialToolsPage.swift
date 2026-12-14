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
    var body: some View {
        List {
            Section {
                NavigationLink {
                    BrightnessWriteView()
                } label: {
                    Label(L("屏幕亮度写入"), systemImage: "sun.max")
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
                    Label(W8LiveChartsView.title, systemImage: "chart.line.uptrend.xyaxis")
                }
                NavigationLink {
                    NetworkCheckView()
                } label: {
                    Label(L("network.title"), systemImage: "network")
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
                    Label(L("本地plist工作区"), systemImage: "doc.badge.gearshape")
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
                    Label(L("会话日志"), systemImage: "list.bullet.rectangle")
                }
            }

            Section {
                NavigationLink {
                    W12PairingGuideView(guide: W12PairingGuide.pairing)
                } label: {
                    Label(L("Device Pairing Guide"), systemImage: "link")
                }
                NavigationLink {
                    W12PairingGuideView(guide: W12PairingGuide.capture)
                } label: {
                    Label(AL("Notification Sound Guide"), systemImage: "dot.radiowaves.left.and.right")
                }
            } header: {
                Text(L("Device Pairing & Sound Capture"))
            } footer: {
                Text(L("Pairing runs in LilaShift; capture checks report their result on the capture page."))
            }

            Section {
                NavigationLink(value: AuroraCatalogRoute(featureID: "page.appearance")) {
                    Label(AL("Settings"), systemImage: "gearshape")
                }
            } header: {
                Text(L("appearance.heading"))
            }

        }
        .navigationTitle(L("Official API Tools"))
    }
}
