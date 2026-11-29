// SPDX-License-Identifier: GPL-3.0-only
// Virtual Location destination page (Reloc port).
// One page, four tabs: map (fixed pin / route / joystick —
// favorites and anti-snapback rules live inside the map tab's
// own buttons), settings, live measurement & logs, and MFi-v3
// credential import. The status banner at the top is the honest
// state: it separates "accessory location confirmed" from the
// real GPS, says plainly when no credential means no location
// change is possible, and never shows a fake success.
//
// This is NOT WLOC: WLOC only saves coordinates; this page
// changes the location the system reports. The two are shown
// separately and never labelled as each other.
import SwiftUI

struct RLVirtualLocationPage: View {
    // The upstream singleton: GestaltXApp injection (owned by
    // the core implementer) is expected to vend this same
    // instance. If it ever vends a different one, this page
    // must switch to @EnvironmentObject instead.
    @StateObject private var viewModel = RelocViewModel.shared
    @State private var tab: Tab = .map

    private enum Tab: String, CaseIterable, Identifiable {
        case map
        case settings
        case logs
        case credentials

        var id: String { rawValue }

        var title: String {
            switch self {
            case .map: return L("reloc.page.tab.map")
            case .settings: return L("reloc.page.tab.settings")
            case .logs: return L("reloc.page.tab.logs")
            case .credentials: return L("reloc.page.tab.credentials")
            }
        }

        var symbol: String {
            switch self {
            case .map: return "mappin.and.ellipse"
            case .settings: return "gearshape"
            case .logs: return "waveform.path.ecg.rectangle"
            case .credentials: return "key.fill"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            statusBanner
            Picker(L("reloc.page.tab.label"), selection: $tab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            switch tab {
            case .map:
                MapPickerView(viewModel: viewModel) {
                    tab = .settings
                }
            case .settings:
                ConfigurationView(viewModel: viewModel)
            case .logs:
                ProtocolLogsView(viewModel: viewModel)
            case .credentials:
                RLCredentialImportView(store: viewModel.credentialStore)
            }
        }
        .navigationTitle(L("reloc.virtual_location.title"))
        .background(GlassBackground())
    }

    // MARK: - Honest status banner

    private var statusBanner: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    RLPulsingStatusDot(
                        color: statusTint,
                        isPulsing: viewModel.snapshot.isRunning && !viewModel.isAccessoryLocationConfirmed
                    )
                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if !viewModel.isMFiSignerReady {
                        Button(L("reloc.page.go_credentials")) {
                            tab = .credentials
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                Text(statusDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L("reloc.page.honesty_footer"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(GlassTokens.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    private var statusTint: Color {
        if !viewModel.isMFiSignerReady { return RLTheme.amber }
        if viewModel.snapshot.isRunning {
            return viewModel.isAccessoryLocationConfirmed ? RLTheme.emerald : RLTheme.amber
        }
        return RLTheme.accent
    }

    private var statusTitle: String {
        if !viewModel.isMFiSignerReady {
            return L("reloc.page.status.no_credential")
        }
        if viewModel.snapshot.isRunning {
            return viewModel.isAccessoryLocationConfirmed
                ? L("reloc.page.status.accessory_confirmed")
                : L("reloc.page.status.waiting_confirm")
        }
        return L("reloc.page.status.real_gps")
    }

    private var statusDetail: String {
        if !viewModel.isMFiSignerReady {
            return L("reloc.page.status.no_credential_detail")
        }
        if viewModel.snapshot.isRunning {
            return viewModel.isAccessoryLocationConfirmed
                ? L("reloc.page.status.accessory_confirmed_detail")
                : L("reloc.page.status.waiting_confirm_detail")
        }
        return L("reloc.page.status.real_gps_detail")
    }
}
