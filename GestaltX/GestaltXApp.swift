// SPDX-License-Identifier: GPL-3.0-only
//
//  GestaltXApp.swift
//  GestaltX
//

import SwiftUI

@main
struct GestaltXApp: App {
    // Merge (LilaShift 5.0.0): the official-API tools need two
    // app-level objects — the W8 network counter (RIPEstat traffic
    // totals, observed by W8ResourceMonitorView / NetworkCheckView)
    // and the unified session operation log (written by the
    // brightness, network and plist tools). Both are created here
    // so every hosted view sees the same instance.
    // Wave 2 W8: the live-charts store is created here too, so its
    // launch instant is the app-launch instant and the charts
    // page can show the app runtime.
    private let w8Counter = W8NetworkCounter.shared
    @StateObject private var operationLog = UnifiedOperationLog()
    @StateObject private var liveChartsStore = W8LiveChartsStore()
    // 5.5.0: one document session for both roots (see
    // AppDocumentSession). Created here so the classic and Aurora
    // roots share the same GestaltManager and diagnostics cache,
    // and switching interfaces keeps the staged document alive.
    @StateObject private var documentSession = AppDocumentSession()
    // DVT port (5.1.0): the developer-simulation session
    // (DVTLocationViewModel.shared, one instance app-wide). The
    // page reads it via @StateObject = .shared, so a missing
    // environment object can never crash a test host. DVT is
    // the only virtual-location route (the Reloc MFi route
    // retired in 5.1.2 stage 2).
    @StateObject private var dvtViewModel = DVTLocationViewModel.shared
    // Merge: the app appearance mode (W11). Default is light, so
    // the 4.2.0 forced-light behaviour is unchanged until the user
    // picks dark / follow-system in the official-tools page. This
    // only changes this app's scheme, never the iOS setting.
    @AppStorage(W11AppearanceMode.storageKey) private var appearance = W11AppearanceMode.defaultMode.rawValue
    // Aurora (5.4.0 draft): the five-tab Aurora root is the default
    // interface; turning the switch off (Aurora profile page, or
    // the classic About page) renders the classic ContentView with
    // its behavior unchanged. Both roots receive the same
    // environment objects below.
    @AppStorage(LilaAuroraSwitch.storageKey) private var auroraEnabled = true

    init() {
        // DVT port (5.1.1, fix14): register the pairing
        // keep-alive task handler at launch — a
        // BGContinuedProcessingTask must be registered
        // before any task is submitted, and the system only
        // delivers it while the app is backgrounded (i.e.
        // exactly when the user is in Settings pairing).
        DVTPairingKeepAlive.registerTaskHandler()
        // OTA 更新中心：注册后台刷新任务，并在启动时节流自动检查；
        // 检查失败静默处理，不阻塞启动。
        OTAUpdateCenter.registerBackgroundTasks()
        OTAUpdateCenter.handleLaunch()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if auroraEnabled {
                    AuroraRootView(document: documentSession.document, diagnostics: documentSession.diagnostics)
                } else {
                    ContentView(model: documentSession.document, diagnostics: documentSession.diagnostics)
                        .preferredColorScheme(W11AppearanceMode.stored(appearance).preferredScheme)
                }
            }
                .environment(\.w8NetworkCounter, w8Counter)
                .environmentObject(operationLog)
                .environmentObject(dvtViewModel)
                .environment(\.w8LiveChartsStore, liveChartsStore)
                .environment(\.layoutDirection, Bundle.main.preferredLocalizations.first?.hasPrefix("fa") == true ? .rightToLeft : .leftToRight)
        }
    }
}
