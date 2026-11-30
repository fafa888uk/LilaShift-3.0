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
    @State private var w8Counter = W8NetworkCounter()
    @StateObject private var operationLog = UnifiedOperationLog()
    @StateObject private var liveChartsStore = W8LiveChartsStore()
    // Reloc port: the virtual-location session (RelocViewModel.shared, one
    // instance app-wide). The UI implementer reads it via environmentObject
    // or RelocViewModel.shared; the signer inside it is built only from the
    // user-imported MFi-v3 credential, never from the app bundle.
    @StateObject private var relocViewModel = RelocViewModel.shared
    // DVT port (5.1.0): the developer-simulation session
    // (DVTLocationViewModel.shared, one instance app-wide). The
    // page reads it via @StateObject = .shared, like the Reloc
    // page does with RelocViewModel.shared, so a missing
    // environment object can never crash a test host.
    @StateObject private var dvtViewModel = DVTLocationViewModel.shared
    // Merge: the app appearance mode (W11). Default is light, so
    // the 4.2.0 forced-light behaviour is unchanged until the user
    // picks dark / follow-system in the official-tools page. This
    // only changes this app's scheme, never the iOS setting.
    @AppStorage(W11AppearanceMode.storageKey) private var appearance = W11AppearanceMode.defaultMode.rawValue

    init() {
        // DVT port (5.1.1, fix14): register the pairing
        // keep-alive task handler at launch — a
        // BGContinuedProcessingTask must be registered
        // before any task is submitted, and the system only
        // delivers it while the app is backgrounded (i.e.
        // exactly when the user is in Settings pairing).
        DVTPairingKeepAlive.registerTaskHandler()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(W11AppearanceMode.stored(appearance).preferredScheme)
                .environment(\.w8NetworkCounter, w8Counter)
                .environmentObject(operationLog)
                .environmentObject(relocViewModel)
                .environmentObject(dvtViewModel)
                .environment(\.w8LiveChartsStore, liveChartsStore)
                .environment(\.layoutDirection, Bundle.main.preferredLocalizations.first?.hasPrefix("fa") == true ? .rightToLeft : .leftToRight)
        }
    }
}
