// SPDX-License-Identifier: GPL-3.0-only
//
//  GestaltXApp.swift
//  GestaltX
//

import Foundation
import SwiftUI
import UIKit

/// 后台会话事件入口（SwiftUI 生命周期没有对应的钩子，
/// 故用最小的 delegate adaptor 只接这一件事）：系统为
/// 后台下载唤醒 App 时，把完成处理器按会话标识存入
/// OTABackgroundCompletionRegistry，等下载器的
/// urlSessionDidFinishEvents 取走调用；同时确保 OTA
/// 更新中心已建立，会话重建后上一进程的在途任务才有
/// 委托可投递、被认领。其余 App 生命周期行为仍归
/// SwiftUI 本体，这里不做任何其他处理。
final class LilaBackgroundEventsDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OTABackgroundCompletionRegistry.store(completionHandler, for: identifier)
        OTAUpdateCenter.handleBackgroundEvents(for: identifier)
    }
}

/// 启动时清扫本应用自己的陈旧临时目录（审计 stability
/// #6）：签名（Signing-）、插件包（PluginZip-）与安装检查
/// （IPAInspect-）的暂存目录此前只靠同进程的 defer 删除，
/// 进程被杀/崩溃后整包解压残留（可达 GB 级）会一直滞留
/// 到系统回收。只删带这些前缀、且超过 24 小时没动过的
/// 目录——正在用与刚建的绝不碰；阈值取保守值，清扫在
/// 后台队列做，不挡启动。
private enum LilaTempDirectorySweep {
    private static var didRun = false
    private static let prefixes = ["Signing-", "PluginZip-", "IPAInspect-"]
    private static let maxAge: TimeInterval = 24 * 3600

    static func run() {
        guard !didRun else { return }
        didRun = true
        let root = FileManager.default.temporaryDirectory
        let cutoff = Date().addingTimeInterval(-maxAge)
        DispatchQueue.global(qos: .utility).async {
            let manager = FileManager.default
            guard let items = try? manager.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
            for item in items
            where prefixes.contains(where: { item.lastPathComponent.hasPrefix($0) }) {
                guard let modified = try? item.resourceValues(
                    forKeys: [.contentModificationDateKey]).contentModificationDate,
                      modified < cutoff else { continue }
                try? manager.removeItem(at: item)
            }
        }
    }
}

@main
struct GestaltXApp: App {
    @UIApplicationDelegateAdaptor(LilaBackgroundEventsDelegate.self)
    private var backgroundEventsDelegate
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
    // Keep its launch identity; only the visible dashboard should subscribe
    // to sample ticks. Redrawing the app scene for every point was wasteful.
    @State private var liveChartsStore = W8LiveChartsStore()
    // A single owner for the live document, diagnostics and startup tasks.
    @StateObject private var documentSession = AppDocumentSession()
    // DVT port (5.1.0): the developer-simulation session
    // (DVTLocationViewModel.shared, one instance app-wide). The
    // page reads it via @StateObject = .shared, so a missing
    // environment object can never crash a test host. DVT is
    // the only virtual-location route (the Reloc MFi route
    // retired in 5.1.2 stage 2).
    @StateObject private var dvtViewModel = DVTLocationViewModel.shared
    // Auto-restore state lives at app level, not in its
    // page: cold launch, Home and any other tab returning
    // to the foreground all drive the same persisted
    // session, so leaving for another app and coming back
    // to a different tab still continues the sequence.
    @StateObject private var autoRestore = AutoRestoreEngine.shared
    @Environment(\.scenePhase) private var scenePhase
    init() {
        // GestaltX 1.2.4 (restored in 60000009, D-02): consume any
        // imported sandbox tokens at launch so the GX lease layer
        // (GXCustomizationAccess) can hand out its sentinel lease for
        // covered paths. The Facet layer consumes the same saved set
        // through Hotd0g; consumption is process-wide, so whichever
        // layer consumes a token first grants it for both.
        // Line I2: a scheduled local reset runs before anything
        // reads the data it clears; expired tmp leases are swept.
        AppDataReset.performIfScheduled()
        TempSpaceRegistry.sweepExpired()
        GXSandboxToken.consumeSavedTokens()
        LilaThemeMode.migratePreviousAppearance(in: .standard)
        // DVT port (5.1.1, fix14): register the pairing
        // keep-alive task handler at launch — a
        // BGContinuedProcessingTask must be registered
        // before any task is submitted, and the system only
        // delivers it while the app is backgrounded (i.e.
        // exactly when the user is in Settings pairing).
        DVTPairingKeepAlive.registerTaskHandler()
        // OTA 更新中心：注册后台刷新任务，并在启动时节流自动检查；
        // 检查失败静默处理，不阻塞启动。
        SigningCenter.register()
        SideloadCenter.register()
        SideloadBackgroundRefresh.register()
        OTAUpdateCenter.registerBackgroundTasks()
        OTAUpdateCenter.handleLaunch()
        LilaTempDirectorySweep.run()
    }

    var body: some Scene {
        WindowGroup {
            AuroraRootView(session: documentSession)
                .environment(\.w8NetworkCounter, w8Counter)
                .environmentObject(operationLog)
                .environmentObject(dvtViewModel)
                .environment(\.w8LiveChartsStore, liveChartsStore)
                // Design plan P3: no global layout-direction force —
                // SwiftUI follows the locale's natural direction, so
                // RTL languages mirror correctly. (License text keeps
                // its own explicit LTR scope in LicenseTextView.)
                .modifier(LilaSystemEffects())
                .modifier(LiveLifecycle())
                .environmentObject(autoRestore)
                .task { autoRestore.appBecameActive() }
                .onChange(of: scenePhase) { _, phase in
                    autoRestore.scenePhaseChanged(active: phase == .active)
                }
        }
    }
}
