// SPDX-License-Identifier: GPL-3.0-only
// DVT developer-simulation page (audit §6). DVT is the only
// virtual-location route (the Reloc MFi route retired in
// 5.1.2 stage 2); there is no second session to coexist with.
//
// Honesty first: this is developer simulation
// (`isSimulatedBySoftware = true`), never accessory GPS.
// Apps with their own location checks (Pokémon GO, DingTalk
// enhanced checks) will refuse it — expected, no workaround,
// never "all apps follow". The page shows only token colours
// (no fixed reds/whites/dark draws).
import SwiftUI
import NetworkExtension
import UIKit

/// The DVT destination page: VPN gate, pairing, map pin,
/// session start/stop, mechanism list (M1–M16).
struct DVTLocationPage: View {
    @StateObject private var viewModel = DVTLocationViewModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showForgetConfirm = false
    @State private var routeSeekDraft: Double?
    @State private var sharedRoutes: [SharedRoutedInbox.Entry] = []
    @State private var routeScanID = UUID()
    @State private var routeToDiscard: SharedRoutedInbox.Entry?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: GlassTokens.cardSpacing) {
                honestyCard
                if !sharedRoutes.isEmpty { routedGPXCard }
                if viewModel.sessionPhase.isLive { dvtRunningBanner }
                if viewModel.showVPNPrompt { vpnPromptCard }
                vpnCard
                pairingCard
                DVTMapView(viewModel: viewModel)
                    .disabled(viewModel.sessionPhase.isBusy || viewModel.sessionPhase.isLive)
                motionControls
                sessionCard
                mechanismsCard
                launchToggle
            }
            .padding(GlassTokens.pageMargin)
        }
        .background(GlassBackground())
        .lilaRefreshRateHint()
        .navigationTitle(L("dvt.page.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $viewModel.pairingSheetShown) {
            DVTPairingView(viewModel: viewModel)
        }
        .confirmationDialog(
            L("dvt.pairing.forget_confirm"),
            isPresented: $showForgetConfirm,
            titleVisibility: .visible
        ) {
            Button(L("dvt.pairing.forget"), role: .destructive) {
                viewModel.forgetPairing()
            }
            Button(L("Cancel"), role: .cancel) {}
        }
        .onDisappear {
            viewModel.endChannelObservation()
            viewModel.endMapPreview()
            viewModel.cancelGPXWork()
        }
        .onAppear {
            claimRoutedGPX()
            viewModel.refreshAll()
        }
        .task {
            guard !viewModel.loopbackStarting, !viewModel.sessionPhase.isBusy, !viewModel.sessionPhase.isLive else { return }
            await viewModel.checkVPN()
            if !Task.isCancelled { viewModel.maybeShowLaunchPrompt() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            if scenePhase == .active { viewModel.observeLoopbackChange() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SharedRoutedInbox.notification)) { _ in
            claimRoutedGPX()
        }
        .onChange(of: viewModel.gpxBusy) { _, busy in
            if !busy { claimRoutedGPX() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.endMapPreview() }
            if phase == .background { viewModel.cancelGPXWork() }
            if phase == .active {
                viewModel.noteReturnedToForeground()
            }
        }
    }

    private func claimRoutedGPX() {
        let scan = UUID()
        routeScanID = scan
        Task {
            let entries = await Task.detached(priority: .utility) {
                SharedRoutedInbox.pending(kinds: [.gpx])
            }.value
            guard scan == routeScanID else { return }
            sharedRoutes = entries
        }
    }

    private var routedGPXCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Label(LilaCopy.localized("共享路线待确认", "Review shared routes"),
                      systemImage: "map").font(.headline)
                if viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy {
                    Text(LilaCopy.localized("停止当前定位后再导入，文件已保留。",
                                            "Stop the current session to import. The file is queued."))
                        .font(.footnote)
                }
                ForEach(sharedRoutes) { entry in
                    HStack {
                        Button {
                            do {
                                let file = try SharedRoutedInbox.payload(for: entry)
                                viewModel.importGPX(from: file, routedEntry: entry)
                            } catch {
                                viewModel.gpxMessage = error.localizedDescription
                            }
                        } label: {
                            Label(entry.name, systemImage: "square.and.arrow.down")
                                .lineLimit(2).truncationMode(.middle).frame(minHeight: 44)
                        }
                        .disabled(viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy || viewModel.gpxBusy)
                        Spacer(minLength: 0)
                        Button(role: .destructive) { routeToDiscard = entry } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(LilaCopy.localized("丢弃共享路线", "Discard shared route") + " " + entry.name)
                        .disabled(viewModel.gpxBusy)
                    }
                }
            }
            .padding(GlassTokens.cardPadding)
        }
        .confirmationDialog(LilaCopy.localized("丢弃这份共享路线？", "Discard this shared route?"),
                            isPresented: Binding(get: { routeToDiscard != nil },
                                                 set: { if !$0 { routeToDiscard = nil } }),
                            titleVisibility: .visible, presenting: routeToDiscard) { entry in
            Button(LilaCopy.localized("丢弃", "Discard"), role: .destructive) {
                guard !viewModel.gpxBusy else { return }
                if !SharedRoutedInbox.discard(entry) {
                    viewModel.gpxMessage = LilaCopy.localized("共享路线未删除，请稍后重试。",
                                                            "The shared route was not removed. Try again later.")
                }
                claimRoutedGPX()
            }
        } message: { entry in
            Text(verbatim: entry.name)
        }
    }

    // MARK: - Honesty

    private var honestyCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 8) {
                Label(L("dvt.honesty.simulated_by_software"),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassTokens.warningColor)
                Text(L("dvt.honesty.apps_may_refuse"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(L("dvt.honesty.map_not_proof"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(L("dvt.honesty.developer_mode_note"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(L("dvt.honesty.unverified_note"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(L("dvt.coexistence.exclusive"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    private var dvtRunningBanner: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 6) {
                Label(L("dvt.coexistence.dvt_running"),
                      systemImage: "mappin.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.gestaltAccent)
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    // MARK: - VPN

    private var vpnPromptCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("dvt.vpn.prompt_title"))
                    .font(GlassTokens.cardTitleFont)
                Text(viewModel.tunnelApp == .builtIn
                     ? LilaCopy.localized("紫序内置回环仅用于本机服务，不代理上网。请先断开日常 VPN。", "Built-in loopback is for local services only. Disconnect regular VPN first.")
                     : L("dvt.vpn.prompt_body"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button(viewModel.tunnelApp == .builtIn
                           ? LilaCopy.localized("启动内置回环", "Start loopback")
                           : LilaCopy.localized("检查所选通道", "Check selected channel")) {
                        viewModel.showVPNPrompt = false
                        // Follow the effective tunnel provider:
                        // built-in starts LilaShift's own loopback,
                        // an external pick opens that app. This
                        // card used to hard-code LocalDevVPN even
                        // when the user had never chosen it.
                        viewModel.openTunnelApp()
                    }
                    .buttonStyle(GlassPrimaryButtonStyle())
                    Button(L("dvt.vpn.prompt_later")) {
                        viewModel.showVPNPrompt = false
                    }
                    .buttonStyle(GlassSecondaryButtonStyle())
                }
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    private var channelActionTitle: String {
        if viewModel.vpnChecking || viewModel.loopbackStarting {
            return LilaCopy.localized("检查通道中…", "Checking channel…")
        }
        if viewModel.tunnelApp == .builtIn && viewModel.loopbackStatus == .disconnected {
            return LilaCopy.localized("启动内置回环", "Start loopback")
        }
        if viewModel.vpnState == .connected && viewModel.pairingState == .none { return L("dvt.pairing.start_button") }
        return LilaCopy.localized("重新检查通道和配对", "Recheck channel and pairing")
    }

    private var connectionSteps: some View {
        let tunnel = viewModel.loopbackStatus == .connected
        let service = viewModel.vpnState == .connected
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { channelSteps(tunnel, service) }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 8) { channelSteps(tunnel, service) }
        }
        .font(.subheadline.weight(.medium)).padding(.vertical, 4)
        .accessibilityIdentifier("location-channel-steps")
    }

    @ViewBuilder private func channelSteps(_ tunnel: Bool, _ service: Bool) -> some View {
        channelStep(LilaCopy.localized("内置回环", "Loopback"), passed: tunnel)
        channelStep(LilaCopy.localized("本机服务", "Service"), passed: tunnel && service)
        channelStep(LilaCopy.localized("配对验证", "Pairing"), passed: viewModel.channelReady)
    }

    private func channelStep(_ name: String, passed: Bool) -> some View {
        Label(name, systemImage: passed ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(passed ? GlassTokens.successColor : Color.secondary)
            .accessibilityValue(passed ? LilaCopy.localized("通过", "Passed") : LilaCopy.localized("待核对", "Pending"))
    }

    private var vpnCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Label(LilaCopy.localized("本机连接", "Local connection"), systemImage: "location.viewfinder")
                    .font(GlassTokens.cardTitleFont)
                if viewModel.tunnelApp == .builtIn {
                    connectionSteps
                }
                if viewModel.loopbackStarting {
                    ProgressView(LilaCopy.localized("正在准备回环并验证通道…", "Preparing and verifying loopback…"))
                } else {
                    vpnStatusBlock
                    if let checked = viewModel.lastTunnelCheck {
                        HStack {
                            Text(LilaCopy.localized("上次检测", "Last checked"))
                            Text(checked, style: .time).monospacedDigit()
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                    if let detail = viewModel.lastCheckDetail {
                        Text(detail)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("dvt-check-detail")
                    }
                    if viewModel.serviceBlockedByCellularOnly {
                        // The three stages are one chain, and on
                        // a cellular-only path the chain stops at
                        // the service stage: say so for all three
                        // stages instead of leaving the pairing
                        // step an unexplained grey circle.
                        Label(LilaCopy.localized(
                            "三段是一条链：内置回环（隧道）已经连上；本机服务靠 WiFi 本地网络广播和响应，蜂窝下发现不到、也不会应答；配对验证要等本机服务响应后才能进行，所以会一起停在这里。连接 WiFi 后重新检查即可继续，配对记录不用重做。",
                            "The three stages are one chain: the loopback tunnel is connected; the local service advertises and answers only over a Wi-Fi local network, so on cellular it is neither discovered nor reached; pair-verify runs only after the service answers, so it waits at the same place. Connect Wi-Fi and recheck — the saved pairing record stays valid."),
                              systemImage: "wifi.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("dvt-cellular-block")
                    }
                    vpnActionRow.disabled(viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy
                                          || viewModel.vpnChecking || viewModel.pairingActive)
                    if viewModel.tunnelApp == .builtIn && viewModel.localTunnelActive {
                        Button(LilaCopy.localized("断开内置回环", "Disconnect loopback"), role: .destructive) {
                            Task { await viewModel.closeBuiltInLoopback() }
                        }
                        .disabled(viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy || viewModel.vpnChecking)
                    }
                }
                if viewModel.tunnelApp == .builtIn {
                    Label(viewModel.localTunnelActive
                          ? LilaCopy.localized("回环只连接本机服务，不代理上网。无需同时启动其他 VPN。",
                                               "Local services only. No regular traffic or second VPN is needed.")
                          : LilaCopy.localized("回环只连接本机服务。若日常 VPN 已连接，请先断开。", "Disconnect your regular VPN before starting loopback."),
                          systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message = viewModel.tunnelMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(GlassTokens.warningColor)
                }
                Divider()
                DisclosureGroup(LilaCopy.localized("更换隧道提供方", "Change tunnel provider")) {
                    vpnProviderList
                        .disabled(viewModel.loopbackStarting || viewModel.vpnChecking || viewModel.pairingActive ||
                                  viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy)
                    Text(viewModel.tunnelApp.guidance)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if viewModel.tunnelApp == .shadowrocket {
                    if let emp = viewModel.empMessage {
                        Text(emp)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button(LilaCopy.localized("复制 WireGuard 配置", "Copy WireGuard config")) {
                        UIPasteboard.general.string = EMPWireGuardResponder.clientConfig
                        // Copying the config is for the official
                        // WireGuard app route; the responder must
                        // be listening or the peer answers nothing
                        // and the page gave no hint why. Start it
                        // here too, not only via check/open flows.
                        viewModel.startEMPResponder()
                    }
                    .buttonStyle(GlassSecondaryButtonStyle())
                }
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    /// Status first: the current provider and the probe's
    /// verdict sit at the top of the card, readable at a
    /// glance. This is display only — `vpnState` still comes
    /// from the view model's probe, unchanged.
    private var vpnStatusBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(LilaCopy.localized("当前提供方", "Provider"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(viewModel.tunnelApp.displayName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            switch viewModel.vpnState {
            case .unknown:
                Text(L("dvt.vpn.not_checked"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .checking:
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("dvt.vpn.checking"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            case .connected:
                Label(LilaCopy.localized("本机服务已响应", "Local service responded"), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassTokens.successColor)
            case .notConnected(.noInterface):
                Label(viewModel.tunnelApp == .builtIn ? viewModel.evidence.title : L("dvt.vpn.not_connected"),
                      systemImage: "wifi.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassTokens.warningColor)
            case .notConnected(.interfaceOnly):
                Label(viewModel.tunnelApp == .builtIn ? viewModel.evidence.title : L("dvt.vpn.interface_only"),
                      systemImage: "wifi.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassTokens.warningColor)
            case .notConnected(.connected):
                // Unreachable by construction (Tests #556):
                // `checkVPN()` maps a `.connected` probe
                // result to `.connected`, never to
                // `.notConnected`, so this payload can never
                // arrive here — `probeCombined()` only
                // returns `.connected` when both layers
                // pass. Spelled out instead of `default:`
                // because the switch must stay exhaustive.
                // If it ever did arrive, the honest display
                // is the not-connected card: `vpnState` is
                // what gates Start, and it is not
                // `.connected`, so the page must not claim
                // the tunnel is up. Re-check re-probes and
                // corrects the state.
                Label(L("dvt.vpn.not_connected"), systemImage: "wifi.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassTokens.warningColor)
            case .notInstalled:
                Label(L("dvt.vpn.not_installed"), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(GlassTokens.warningColor)
                Text(L("dvt.vpn.manual_hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Every VPN action in one row directly under the status:
    /// re-check is always offered (except mid-check), opening
    /// the selected app appears while the tunnel is down, and
    /// the App Store route appears when LocalDevVPN is
    /// missing. Same buttons, same calls as the per-state
    /// layout had — only gathered into one place.
    @ViewBuilder
    private var vpnActionRow: some View {
        switch viewModel.vpnState {
        case .unknown:
            Button(L("dvt.vpn.recheck")) {
                Task { await viewModel.checkVPN() }
            }
            .buttonStyle(GlassPrimaryButtonStyle())
        case .checking:
            EmptyView()
        case .connected:
            Button(L("dvt.vpn.recheck")) {
                Task { await viewModel.checkVPN() }
            }
            .buttonStyle(GlassSecondaryButtonStyle())
        case .notConnected:
            if viewModel.tunnelApp == .builtIn && viewModel.localTunnelActive {
                Button(LilaCopy.localized("重新检查本机服务", "Recheck local service")) {
                    Task { await viewModel.checkVPN() }
                }
                .buttonStyle(GlassPrimaryButtonStyle())
            } else {
                vpnOpenRow
            }
        case .notInstalled:
            HStack(spacing: 8) {
                Button(L("dvt.vpn.appstore_button")) {
                    viewModel.openLocalDevVPNAppStorePage()
                }
                .buttonStyle(GlassPrimaryButtonStyle())
                Button(L("dvt.vpn.recheck")) {
                    Task { await viewModel.checkVPN() }
                }
                .buttonStyle(GlassSecondaryButtonStyle())
            }
        }
    }

    /// The provider picker as one in-card list: one row per
    /// app, the current selection checkmarked. Tapping a row
    /// writes the same `tunnelAppRaw` storage the menu picker
    /// wrote; the tunnel decision itself is untouched. On Full
    /// packages the built-in loopback leads the list.
    private var vpnProviderList: some View {
        VStack(spacing: 0) {
            ForEach(Array(DVTTunnelApp.displayOrder(hasTunnelExtension: DVTLocationViewModel.packageHasTunnelExtension).enumerated()), id: \.offset) { index, app in
                if index > 0 { Divider() }
                Button {
                    guard viewModel.tunnelApp != app else { return }
                    viewModel.selectTunnel(app)
                } label: {
                    HStack(spacing: 8) {
                        Text(app.displayName)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        if viewModel.tunnelApp == app {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.gestaltAccent)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var vpnOpenRow: some View {
        HStack(spacing: 8) {
            if viewModel.tunnelApp != .manual {
                Button(viewModel.tunnelApp == .builtIn
                       ? LilaCopy.localized("启动内置回环", "Start loopback")
                       : LilaCopy.localized("打开 \(viewModel.tunnelApp.displayName)", "Open \(viewModel.tunnelApp.displayName)")) {
                    viewModel.openTunnelApp()
                }
                .buttonStyle(GlassPrimaryButtonStyle())
            }
            Button(L("dvt.vpn.recheck")) {
                Task { await viewModel.checkVPN() }
            }
            .buttonStyle(GlassSecondaryButtonStyle())
        }
    }

    // MARK: - Pairing

    private var pairingCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L(DVTStrings.Pairing.startTitle))
                    .font(GlassTokens.cardTitleFont)
                switch viewModel.pairingState {
                case .none:
                    Text(L(DVTStrings.Pairing.startHint))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .paired:
                    if let time = viewModel.pairingConfirmedAt, viewModel.vpnState == .connected {
                        Label(LilaCopy.localized("本次配对核对通过 · ", "Pairing verified · ") + time.formatted(date: .omitted, time: .shortened),
                              systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(GlassTokens.successColor)
                    } else {
                        Label(LilaCopy.localized("配对记录已保存 · 待连接核对", "Record saved · Verify on connection"),
                              systemImage: "doc.badge.clock").font(.subheadline.weight(.medium))
                    }
                    if let peer = viewModel.pairedDeviceDescription {
                        Text(peer)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                case .unknown:
                    // Keychain unreadable: infrastructure, not
                    // "pairing invalid" — never show a re-pair
                    // demand for a read failure.
                    Label(L("dvt.pairing.unknown"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(GlassTokens.warningColor)
                    Text(L("dvt.pairing.unknown_hint"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    // Re-pairing stays available in the paired
                    // state (G-1: a fresh host identity is the
                    // recovery for a stale record), but it is no
                    // longer the primary action once pairing has
                    // succeeded — the primary styling moves off
                    // it so the card does not read as "pairing
                    // still to do" next to the success label.
                    if viewModel.pairingState == .paired {
                        Button(L("dvt.pairing.start_button")) {
                            viewModel.pairingSheetShown = true
                        }
                        .buttonStyle(GlassSecondaryButtonStyle())
                    } else {
                        Button(L("dvt.pairing.start_button")) {
                            viewModel.pairingSheetShown = true
                        }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    }
                    if viewModel.pairingState != .none {
                        Button(L("dvt.pairing.forget")) {
                            showForgetConfirm = true
                        }
                        .buttonStyle(GlassSecondaryButtonStyle())
                    }
                }
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    // MARK: - Session

    private var motionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(AL("route.mode"), selection: $viewModel.motionMode) {
                ForEach(DVTLocationViewModel.MotionMode.allCases, id: \.self) { mode in
                    Text(AL("route." + mode.rawValue)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.sessionPhase.isBusy || viewModel.gpxBusy)
            .onChange(of: viewModel.motionMode) { previous, _ in viewModel.motionModeChanged(from: previous) }
            if viewModel.motionMode != .pin {
                Picker(AL("route.speed"), selection: $viewModel.speedPreset) {
                    ForEach(RouteSpeedPreset.allCases, id: \.self) { item in
                        Text(AL("route." + item.rawValue)).tag(item)
                    }
                }.pickerStyle(.segmented)
                if viewModel.motionMode == .route {
                    Picker(AL("route.repeat"), selection: $viewModel.routeLoop) {
                        ForEach(RouteLoopMode.allCases, id: \.self) { item in
                            Text(AL("route." + item.rawValue)).tag(item)
                        }
                    }.pickerStyle(.segmented)
                        .disabled(viewModel.sessionPhase.isLive || viewModel.sessionPhase.isBusy)
                    LabeledContent(AL("route.points")) {
                        Text("\(viewModel.routePoints.count) · " +
                            RouteGeometry.formatDistance(viewModel.previewDistance))
                    }
                    if !viewModel.sessionPhase.isLive {
                        HStack {
                            Button(AL("route.append")) { viewModel.appendPin() }
                                .disabled(viewModel.selectedCoordinate == nil)
                            Spacer()
                            Button(AL("route.clear")) { viewModel.clearRoute() }
                                .disabled(viewModel.routePoints.isEmpty)
                        }.disabled(viewModel.sessionPhase.isBusy || viewModel.gpxBusy)
                    }
                    // Route progress is scrubbable before starting,
                    // while paused and while playing; the seek is
                    // committed on release so a drag does not spam
                    // location updates.
                    HStack(spacing: 12) {
                        Text(LilaCopy.localized("进度", "Progress"))
                            .font(.caption).foregroundStyle(.secondary)
                        Slider(
                            value: Binding(
                                get: { routeSeekDraft ?? viewModel.playbackProgress },
                                set: { routeSeekDraft = $0 }),
                            in: 0...1,
                            onEditingChanged: { editing in
                                if !editing, let draft = routeSeekDraft {
                                    routeSeekDraft = nil
                                    viewModel.seekRoute(to: draft)
                                }
                            })
                        Text("\(Int(((routeSeekDraft ?? viewModel.playbackProgress) * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .frame(minWidth: 44, alignment: .trailing)
                    }
                    .disabled(viewModel.routePoints.count < 2
                              || viewModel.previewDistance <= 0
                              || viewModel.sessionPhase.isBusy
                              || viewModel.gpxBusy)
                    .accessibilityIdentifier("aurora-route-seek")
                    if viewModel.routeEnded { Text(AL("route.ended")).font(.caption) }
                } else {
                    JoystickView(vector: $viewModel.joystick)
                        .frame(maxWidth: .infinity)
                        .onChange(of: viewModel.joystick) { _, value in
                            viewModel.joystickPreview(value)
                        }
                    Text(viewModel.sessionPhase.isLive
                         ? AL("route.hint")
                         : LilaCopy.localized("未开始模拟时按住摇杆可持续移动选点；开始后拖动直接移动系统定位。松手保持位置。",
                                              "Hold the joystick to keep moving the pin before starting; while live it moves the system location."))
                        .font(.caption).foregroundStyle(.secondary)
                    if let hint = viewModel.joystickHint {
                        Text(hint)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(GlassTokens.warningColor)
                    }
                }
                if viewModel.sessionPhase.isLive {
                    Button(viewModel.paused ? AL("route.resume") : AL("route.pause")) {
                        if viewModel.paused { viewModel.resumeMovement() }
                        else { viewModel.pauseMovement() }
                    }.buttonStyle(.bordered)
                }
            }
            if let error = viewModel.movementError { Text(error).foregroundStyle(GlassTokens.dangerColor) }
            if !viewModel.locationReport.isEmpty {
                Text(viewModel.locationReport.split(separator: "\n").suffix(3).joined(separator: "\n"))
                    .font(.footnote.monospacedDigit())
                ShareLink(item: viewModel.locationReport) {
                    Label(AL("route.report"), systemImage: "square.and.arrow.up")
                }
            }
        }
        .padding(GlassTokens.cardPadding)
        .background(Color.lilaOpaqueSurface, in: RoundedRectangle(cornerRadius: GlassTokens.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: GlassTokens.cardRadius).stroke(LilaColors.lavender, lineWidth: 0.6))
    }

    private var canStart: Bool {
        !viewModel.gpxBusy
            && viewModel.validMotion
            && viewModel.channelReady
            && (viewModel.sessionPhase == .idle
                || viewModel.sessionPhase == .failed
                || viewModel.sessionPhase == .disconnected)
    }

    private var startBlockReason: String? {
        if viewModel.gpxBusy {
            return LilaCopy.localized("GPX 处理中，完成后再开始。", "GPX is processing; wait for it to finish before starting.")
        }
        if viewModel.selectedCoordinate == nil { return L("dvt.session.no_coordinate") }
        if !viewModel.validMotion { return AL("route.invalid") }
        if !viewModel.channelReady {
            if viewModel.vpnState == .connected, let error = viewModel.lastError, error != .vpnUnreachable {
                return L(error.recoveryKey)
            }
            return viewModel.recoveryHint
        }
        return nil
    }

    private var phaseText: String {
        switch viewModel.sessionPhase {
        case .idle: return L(DVTStrings.Status.idle)
        case .verifying: return L(DVTStrings.Status.verifying)
        case .connecting: return L(DVTStrings.Status.connecting)
        case .handshaking: return L(DVTStrings.Status.handshaking)
        case .openingChannel: return L(DVTStrings.Status.openingChannel)
        case .simulating: return L(DVTStrings.Status.simulating)
        case .clearing: return L(DVTStrings.Status.clearing)
        case .disconnected: return L(DVTStrings.Status.disconnected)
        case .recovering: return L(DVTStrings.Status.recovering)
        case .failed:
            if viewModel.lastError == .vpnUnreachable {
                return viewModel.tunnelApp == .builtIn ? viewModel.evidence.title : viewModel.tunnelApp.serviceInterruption
            }
            if viewModel.channelReady && viewModel.lastError == nil {
                return LilaCopy.localized("通道已恢复 · 可重建会话", "Channel restored · ready to reconnect")
            }
            return viewModel.lastError.map { L($0.messageKey) } ?? L(DVTStrings.Status.disconnected)
        }
    }

    private var confirmationText: String? {
        guard let confirmation = viewModel.sessionPhase.visibleConfirmation(viewModel.liveReading ?? viewModel.confirmation) else { return nil }
        switch confirmation {
        case .pending: return L(DVTStrings.Status.confirmationPending)
        case .confirmed: return L(DVTStrings.Status.confirmationConfirmed)
        case let .unconfirmed(failure):
            return L(DVTStrings.Status.confirmationUnconfirmed)
                + " — " + L(viewModel.confirmationFailureKey(failure))
        }
    }

    private var sessionCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("dvt.page.title"))
                    .font(GlassTokens.cardTitleFont)
                Text(phaseText)
                    .font(.subheadline.weight(.semibold))
                if let confirmationText {
                    Text(confirmationText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if viewModel.sessionPhase == .simulating {
                    if let start = viewModel.simulationStartedAt {
                        LabeledContent(AL("Session Duration")) { Text(start, style: .timer) }
                    }
                    if let date = viewModel.confirmedAt {
                        LabeledContent(AL("Last Location Confirmation")) {
                            Text(date, format: .dateTime.hour().minute().second())
                        }
                    }
                    Text(AL("iOS can suspend this session in the background. Recheck the location when you return."))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(L("dvt.vpn.recheck")) { Task { await viewModel.recheckLocation() } }
                        .disabled(viewModel.confirmation == .pending)
                }
                if let error = viewModel.lastError,
                   error != .vpnUnreachable,
                   viewModel.sessionPhase == .failed || viewModel.sessionPhase == .disconnected
                    || viewModel.sessionPhase == .recovering {
                    Text(L(error.recoveryKey))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if error.status().outcome == .needsRePairing {
                        Button(L("dvt.pairing.start_button")) {
                            viewModel.pairingSheetShown = true
                        }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    }
                }
                if let reason = startBlockReason, !viewModel.sessionPhase.isLive {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if viewModel.sessionPhase.isLive {
                        Button(L("dvt.session.stop")) {
                            Task { await viewModel.stopSimulation() }
                        }
                        .buttonStyle(GlassPrimaryButtonStyle())
                    } else if !viewModel.channelReady {
                        Button(channelActionTitle) {
                            if viewModel.tunnelApp == .builtIn && viewModel.loopbackStatus == .disconnected {
                                viewModel.openTunnelApp()
                            } else if viewModel.vpnState == .connected && viewModel.pairingState == .none {
                                viewModel.pairingSheetShown = true
                            } else {
                                Task { await viewModel.checkVPN() }
                            }
                        }.buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(viewModel.vpnChecking || viewModel.loopbackStarting || viewModel.pairingActive || viewModel.sessionPhase.isBusy)
                    } else if viewModel.sessionPhase == .disconnected || viewModel.sessionPhase == .failed {
                        Button(L("dvt.session.rebuild")) {
                            Task { await viewModel.recoverSimulation() }
                        }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(!canStart)
                    } else {
                        Button(L("dvt.session.start")) {
                            Task { await viewModel.startSimulation() }
                        }
                        .buttonStyle(GlassPrimaryButtonStyle())
                        .disabled(!canStart)
                    }
                }
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    // MARK: - Mechanisms

    private var mechanismsCard: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("dvt.mechanisms.title"))
                    .font(GlassTokens.cardTitleFont)
                if viewModel.mechanisms.isEmpty {
                    Text(L("dvt.mechanisms.empty"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(viewModel.mechanisms, id: \.mechanism) { status in
                    mechanismRow(status)
                }
            }
            .padding(GlassTokens.cardPadding)
        }
    }

    private func mechanismRow(_ status: DVTMechanismStatus) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: mechanismIcon(status.outcome))
                .foregroundStyle(mechanismColor(status.outcome))
            VStack(alignment: .leading, spacing: 2) {
                let channelFailure = status.mechanism == .m12VPNReturnRecheck && status.outcome == .failed
                Text(status.mechanism == .m12VPNReturnRecheck
                     ? LilaCopy.localized("本机服务", "Local service")
                     : status.mechanism == .m6PairVerify
                       ? LilaCopy.localized("配对验证", "Pairing verification") : status.mechanism.rawValue)
                    .font(.subheadline.weight(.semibold))
                Text(channelFailure
                        ? (viewModel.tunnelApp == .builtIn ? viewModel.evidence.title : viewModel.tunnelApp.serviceInterruption)
                        : L(status.messageKey))
                    .font(.footnote).foregroundStyle(.primary)
                if status.outcome != .success && status.recoveryKey != status.messageKey {
                    Text(channelFailure ? viewModel.recoveryHint : L(status.recoveryKey))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func mechanismIcon(_ outcome: DVTOutcome) -> String {
        switch outcome {
        case .success: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .timedOut: return "clock.fill"
        case .needsRePairing: return "exclamationmark.triangle.fill"
        }
    }

    private func mechanismColor(_ outcome: DVTOutcome) -> Color {
        switch outcome {
        case .success: return GlassTokens.successColor
        case .failed: return GlassTokens.dangerColor
        case .timedOut: return GlassTokens.warningColor
        case .needsRePairing: return GlassTokens.warningColor
        }
    }

    // MARK: - Launch prompt

    private var launchToggle: some View {
        GlassCard(cornerRadius: GlassTokens.cardRadius) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(LilaCopy.localized("启动时提醒检查通道", "Check channel on launch"),
                       isOn: $viewModel.promptVPNOnLaunch)
                Text(LilaCopy.localized("仅在通道未就绪时提示。紫序会先核对连接，不会自动切换 VPN。",
                                        "Shown only if needed. Checks status without switching VPNs."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(GlassTokens.cardPadding)
        }
    }
}
