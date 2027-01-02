// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 huamidev
import SwiftUI

/// Only the app's own URL scheme and disk URLs reach the shared import queue.
/// A callback is a foreground hint; the DVT model still probes the service.
enum AuroraDocumentURL: Equatable {
    case file, sharedInbox, dvtReturn, protectedNetwork

    static func resolve(_ url: URL) -> Self? {
        if url.isFileURL { return .file }
        if ExternalNetworkRoute.recognizesShareURL(url) { return .protectedNetwork }
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == SharedAppGroups.hostURLScheme.lowercased(),
              c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              c.percentEncodedPath.isEmpty else { return nil }
        if c.host == nil || c.host?.isEmpty == true {
            return c.query == nil ? .dvtReturn : nil
        }
        guard c.host?.lowercased() == "share" else { return nil }
        // Current share extensions include the host marker. Older versions
        // send a bare share URL. Neither form authorizes an import.
        if c.query == nil { return .sharedInbox }
        guard let items = c.queryItems, items.count == 1, items[0].name == "from",
              items[0].value == SharedAppGroups.hostBundleIdentifier else { return nil }
        return .sharedInbox
    }
}

private enum IncomingShareOffer {
    case plist(PlistImportOffer)
    case wallpaper(SharedWallpaperOffer)
}

@MainActor
struct AuroraDocumentIntake: ViewModifier {
    @ObservedObject var model: GestaltManager
    let session: AppDocumentSession
    let selectHome: () -> Void
    let selectNetwork: () -> Void
    let restoreNavigation: () -> Void
    @StateObject private var customizations = CustomizationModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("GestaltX.acceptedWelcome.v1") private var acceptedWelcome = false
    @AppStorage(LilaBrandIntro.seenKey) private var hasSeenBrandIntro = false
    @AppStorage(LilaBrandIntro.browseModeKey) private var browseMode = false
    @AppStorage(LilaBrandIntro.splashKey) private var splashDone = false
    @AppStorage(LilaBrandIntro.pageKey) private var introPage = 0

    private var launchStep: LilaBrandIntro.Step {
        LilaBrandIntro.step(accepted: acceptedWelcome, browsing: browseMode, played: splashDone,
                            legacySeen: hasSeenBrandIntro, page: introPage)
    }
    @State private var showsBrowseNotice = false
    @AppStorage("GestaltX.sharedImportNotice.v1") private var sharedImportNoticeShown = false
    @State private var importOffer: PlistImportOffer?
    @State private var wallpaperOffer: SharedWallpaperOffer?
    @State private var showsImportConfirmation = false
    @State private var showsWallpaperConfirmation = false
    @State private var showsSharedWallpapers = false
    @State private var showsShareNotice = false
    @State private var showsPreviewReview = false
    @State private var showsRoutedSigning = false
    @State private var showsRoutedLocation = false
    @State private var presentedRoutedIDs: Set<UUID> = []
    @State private var scanningRouted = false
    @State private var rescanRouted = false
    @Environment(\.signingDestination) private var signingDestination
    @State private var isCheckingSharedImport = false
    @State private var pendingSharedImport = false
    @State private var capturingDirectImports = 0
    @State private var didAutoRead = false
    @State private var automaticRead: Task<Void, Never>?
    @State private var retryWhenActive = false

    init(model: GestaltManager, session: AppDocumentSession,
         selectHome: @escaping () -> Void, selectNetwork: @escaping () -> Void,
         restoreNavigation: @escaping () -> Void = {}) {
        _model = ObservedObject(wrappedValue: model)
        self.session = session
        self.selectHome = selectHome
        self.selectNetwork = selectNetwork
        self.restoreNavigation = restoreNavigation
    }

    private var tabFeedback: AuroraTabFeedback {
        let blocked = showsPreviewReview || showsImportConfirmation || showsWallpaperConfirmation
            || showsSharedWallpapers || showsRoutedSigning || showsRoutedLocation || showsBrowseNotice
            || showsShareNotice || (!isPreviewSession && !acceptedWelcome && !browseMode)
        var cancelRead: (() -> Void)?
        if let automaticRead, model.isReading { cancelRead = { automaticRead.cancel() } }
        return AuroraTabFeedback(message: $model.message, blocked: blocked, cancelRead: cancelRead)
    }

    private func finishIntroduction(browsing: Bool) {
        LilaUsageStore.setFirstRunLayout(in: .standard)
        if browsing { browseMode = true } else { acceptedWelcome = true }
        hasSeenBrandIntro = true
    }

    func body(content: Content) -> some View {
        content
        // One presentation across both stages avoids competing cover/sheet transitions.
        .fullScreenCover(isPresented: Binding(
            get: { !isPreviewSession && !acceptedWelcome && !browseMode },
            set: { _ in })) {
            if launchStep == .splash {
                BrandSplashView { splashDone = true }
            } else {
                LilaIntroView(
                    onAccept: { finishIntroduction(browsing: false) },
                    onBrowse: { finishIntroduction(browsing: true) })
            }
        }
        .sheet(isPresented: $showsBrowseNotice) {
            WelcomeView(onContinue: { acceptedWelcome = true; showsBrowseNotice = false },
                        onBrowse: { showsBrowseNotice = false })
        }
        .onChange(of: model.changeCount) { _, count in
            // Browse-mode write interception (intake side): the
            // first staged change is the first write intent, so
            // the safety notice comes back before anything can be
            // applied. The apply-side gate lives in
            // AuroraClassicPageHost's change-review presentation.
            if count > 0, browseMode, !acceptedWelcome, !isPreviewSession {
                showsBrowseNotice = true
            }
        }
        .sheet(isPresented: $showsSharedWallpapers) {
            NavigationStack {
                WallpapersView(model: customizations)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(L("Done")) { showsSharedWallpapers = false } } }
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsRoutedSigning, onDismiss: routedSheetClosed) {
            NavigationStack {
                if let signingDestination { signingDestination() }
            }
        }
        .sheet(isPresented: $showsRoutedLocation, onDismiss: routedSheetClosed) {
            NavigationStack { DVTLocationPage() }
        }
        .sheet(isPresented: $showsPreviewReview) {
            ChangeReviewView().environmentObject(model)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .environment(\.auroraTabFeedback, tabFeedback)
        .alert(L("Import Plist"), isPresented: $showsImportConfirmation) {
            Button(L("Cancel"), role: .cancel) {
                if let offer = importOffer { model.discardImport(offer) }
                importOffer = nil
                pendingSharedImport = true
            }
            Button(L("Import")) {
                guard let offer = importOffer else { return }
                isCheckingSharedImport = true
                importOffer = nil
                pendingSharedImport = true
                // Only a confirmed handoff may switch tabs. Do this before
                // suspension so a later tab choice wins while importing.
                selectHome()
                Task {
                    await model.acceptImport(offer)
                    isCheckingSharedImport = false
                    await resumeSharedImports()
                }
            }
        } message: {
            Text(verbatim: (importOffer?.name ?? "") + "\n\n" + (importOffer?.verificationText ?? ""))
        }
        .alert(L("Import Wallpaper"), isPresented: $showsWallpaperConfirmation) {
            Button(L("Cancel"), role: .cancel) {
                if let offer = wallpaperOffer {
                    do { try offer.inbox.acknowledge(offer.entry) } catch { model.message = error.localizedDescription }
                    offer.cleanUp()
                }
                wallpaperOffer = nil
                pendingSharedImport = true
            }
            Button(L("Import")) {
                guard let offer = wallpaperOffer else { return }
                wallpaperOffer = nil
                isCheckingSharedImport = true
                selectHome()
                Task {
                    let imported = await customizations.importWallpaper(offer.file, id: offer.id)
                    if imported {
                        do {
                            try offer.inbox.acknowledge(offer.entry)
                            showsSharedWallpapers = true
                        } catch { model.message = error.localizedDescription }
                    } else {
                        model.message = customizations.message
                        customizations.message = nil
                        offer.inbox.reject(offer.entry)
                    }
                    offer.cleanUp()
                    pendingSharedImport = true
                    isCheckingSharedImport = false
                    await resumeSharedImports()
                }
            }
        } message: {
            Text(verbatim: (wallpaperOffer?.name ?? "") + "\n\n" + L("Import this wallpaper pack? It will be added to Wallpaper Settings."))
        }
        .alert(L("Import Plist"), isPresented: $showsShareNotice) {
            Button(L("OK"), role: .cancel) {}
        } message: {
            Text(L("Share this device's plist to LilaShift to edit its keys and values or restore a verified backup. Export a copy from LilaShift first to keep a device-bound proof."))
        }
        .onOpenURL { url in handle(url) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, automaticRead != nil {
                retryWhenActive = true
                automaticRead?.cancel()
            }
            guard phase == .active, !isPreviewSession else { return }
            DVTLocationViewModel.shared.noteReturnedToForeground()
            Task {
                if !didAutoRead { await autoRead(); showShareNoticeIfNeeded() }
                else { await resumeSharedImports() }
            }
        }
        .onChange(of: canPresentSharedImport) { _, ready in
            if ready && pendingSharedImport && !isCheckingSharedImport {
                Task { await resumeSharedImports() }
            }
        }
        .onChange(of: acceptedWelcome) { _, accepted in
            if accepted && !isPreviewSession {
                browseMode = false
                Task {
                    if didAutoRead { await resumeSharedImports() } else { await autoRead() }
                    showShareNoticeIfNeeded()
                }
            }
        }
        .onChange(of: browseMode) { _, browsing in
            if browsing && !isPreviewSession { Task { await autoRead() } }
        }
        .task {
            if await openSimulatorFixture() { return }
            // The backup index warms alongside the automatic
            // read instead of ahead of it: the read no longer
            // queues behind the index scan at launch.
            session.warmBackupIndex()
            guard !Task.isCancelled, acceptedWelcome || browseMode else { return }
            await autoRead()
            showShareNoticeIfNeeded()
        }
    }

    private func openSimulatorFixture() async -> Bool {
        #if targetEnvironment(simulator)
        let arguments = simulatorArguments
        guard isPreviewSession else { return false }
        if let flag = arguments.firstIndex(of: "--preview-document"), arguments.indices.contains(flag + 1) {
            await model.open(URL(fileURLWithPath: arguments[flag + 1]))
        }
        if let flag = arguments.firstIndex(of: "--preview-tab"), arguments.indices.contains(flag + 1),
           arguments[flag + 1] == "4" {
            selectNetwork()
        }
        if arguments.contains("--preview-cache-option") { model.stageCacheOption(.enable) }
        if arguments.contains("--preview-review") {
            if !arguments.contains("--preview-cache-option") { model.choices["pencil"] = .enable }
            showsPreviewReview = true
        }
        return true
        #else
        return false
        #endif
    }

    private func handle(_ url: URL) {
        guard let route = AuroraDocumentURL.resolve(url) else { return }
        switch route {
        case .protectedNetwork:
            selectNetwork()
            NotificationCenter.default.post(name: SharedNetworkInbox.notification, object: nil)
        case .dvtReturn:
            DVTLocationViewModel.shared.noteReturnedToForeground()
        case .sharedInbox:
            restoreNavigation()
            Task { await resumeSharedImports() }
        case .file:
            // Dispatch by kind first: only a MobileGestalt plist may
            // enter the plist queue and its verification. Signing
            // material, GPX routes and network files go to their own
            // pages; anything else gets a clear message here instead
            // of a MobileGestalt error later.
            switch SharedFileKind.classify(name: url.lastPathComponent) {
            case .unknown:
                model.message = SharedRoutedInbox.InboxError.unsupported.localizedDescription
                return
            case .ipa, .certificate, .profile, .teamKey, .gpx, .network:
                captureRouted(url)
                return
            case .mobileGestaltPlist, .wallpaper:
                break
            }
            do {
                // Own the bytes before deferring presentation. The same
                // durable confirmation queue handles Files and share events.
                let capture = SharedPlistInbox.isWallpaperName(url.lastPathComponent)
                    ? SharedWallpaperImports.capture(url, in: try SharedWallpaperImports.inbox())
                    : DirectFileImports.capture(url, in: try DirectFileImports.inbox())
                capturingDirectImports += 1
                pendingSharedImport = true
                Task {
                    do {
                        _ = try await withTaskCancellationHandler {
                            try await capture.value
                        } onCancel: { capture.cancel() }
                        capturingDirectImports -= 1
                        guard !Task.isCancelled else { return }
                        await resumeSharedImports()
                    } catch {
                        capturingDirectImports -= 1
                        if !Task.isCancelled && !(error is CancellationError) { model.message = error.localizedDescription }
                    }
                }
            } catch { model.message = error.localizedDescription }
        }
    }

    /// Copy a routed file into the routed inbox while the document
    /// URL is still valid, then present its destination page, which
    /// claims the entry on appear.
    private func captureRouted(_ url: URL) {
        let kind = SharedFileKind.classify(name: url.lastPathComponent)
        let scoped = url.startAccessingSecurityScopedResource()
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Void, Error> in
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    _ = try SharedRoutedInbox.stage(url, kind: kind, name: url.lastPathComponent)
                    return .success(())
                } catch { return .failure(error) }
            }.value
            switch result {
            case .success: await resumeSharedImports()
            case .failure(let error): model.message = error.localizedDescription
            }
        }
    }

    private func routedSheetClosed() {
        Task { await resumeSharedImports() }
    }

    /// Serialize snapshots and presentation. A share arriving during an
    /// asynchronous scan schedules another pass, not a competing sheet.
    @discardableResult
    private func presentRoutedImports() async -> Bool {
        guard acceptedWelcome, !isPreviewSession else { return false }
        if scanningRouted { rescanRouted = true; return true }
        scanningRouted = true
        defer {
            scanningRouted = false
            if rescanRouted {
                rescanRouted = false
                Task { await resumeSharedImports() }
            }
        }
        let pending = await Task.detached(priority: .utility) {
            SharedRoutedInbox.pending(kinds: [.ipa, .certificate, .profile, .teamKey, .gpx, .network])
        }.value
        guard !Task.isCancelled, scenePhase == .active else { return true }
        presentedRoutedIDs.formIntersection(pending.map(\.id))
        if showsRoutedSigning || showsRoutedLocation {
            let visible = pending.filter {
                (showsRoutedSigning && $0.kind.isSigningMaterial) || (showsRoutedLocation && $0.kind == .gpx)
            }
            if visible.contains(where: { !presentedRoutedIDs.contains($0.id) }) {
                presentedRoutedIDs.formUnion(visible.map(\.id))
                NotificationCenter.default.post(name: SharedRoutedInbox.notification, object: nil)
            }
            return true
        }
        guard let first = pending.first(where: { !presentedRoutedIDs.contains($0.id) })
        else { return false }
        guard canPresentSharedImport, !isCheckingSharedImport else {
            pendingSharedImport = true
            return true
        }
        switch first.kind {
        case .ipa, .certificate, .profile, .teamKey:
            guard signingDestination != nil else {
                model.message = LilaCopy.localized("签名页面暂不可用，文件已保留。", "Signing is unavailable. Your file was kept.")
                return true
            }
            presentedRoutedIDs.formUnion(pending.filter { $0.kind.isSigningMaterial }.map(\.id))
            showsRoutedSigning = true
        case .gpx:
            presentedRoutedIDs.formUnion(pending.filter { $0.kind == .gpx }.map(\.id))
            showsRoutedLocation = true
        case .network:
            presentedRoutedIDs.insert(first.id)
            selectNetwork()
            NotificationCenter.default.post(name: SharedNetworkInbox.notification, object: nil)
        default:
            return false
        }
        return true
    }

    private var simulatorArguments: [String] {
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments
        #else
        return []
        #endif
    }

    private var isPreviewSession: Bool {
        let arguments = simulatorArguments
        return arguments.contains("--preview-tab") || arguments.contains("--preview-document")
    }

    private func autoRead() async {
        guard scenePhase == .active, acceptedWelcome || browseMode, !didAutoRead else { return }
        didAutoRead = true
        if await presentRoutedImports() { return }
        if await checkSharedImport() || model.hasDocument || Task.isCancelled { return }
        guard scenePhase == .active, !model.isBusy else {
            didAutoRead = false
            return
        }
        let read = Task { await session.readAutomaticallyIfNeeded() }
        automaticRead = read
        await read.value
        automaticRead = nil
        if retryWhenActive {
            retryWhenActive = false
            guard !model.hasDocument else { return }
            didAutoRead = false
            if scenePhase == .active { Task { await autoRead() } }
        }
    }

    private var canPresentSharedImport: Bool {
        scenePhase == .active && acceptedWelcome && !model.isBusy && model.changeCount == 0
            && importOffer == nil && wallpaperOffer == nil
            && !showsImportConfirmation && !showsWallpaperConfirmation && !showsSharedWallpapers
            && !customizations.busy && !customizations.isPresenting && customizations.message == nil
            && !showsRoutedSigning && !showsRoutedLocation
            && !showsPreviewReview && !showsShareNotice && model.message == nil
    }

    private func resumeSharedImports() async {
        guard scenePhase == .active, acceptedWelcome, !isPreviewSession else { return }
        if await presentRoutedImports() { return }
        if await checkSharedImport() { return }
        // Initial automatic reading may have yielded to an import that was
        // subsequently cancelled or rejected. Resume it when the queue empties.
        if didAutoRead && !model.hasDocument && !model.isBusy {
            await session.readAutomaticallyIfNeeded()
        }
    }

    @discardableResult
    private func checkSharedImport() async -> Bool {
        guard acceptedWelcome else { return false }
        guard !isCheckingSharedImport, importOffer == nil, wallpaperOffer == nil else { return true }
        do {
            let inboxes = [try DirectFileImports.inbox(), try SharedWallpaperImports.inbox()]
                + SharedAppGroups.inboxes + SharedAppGroups.wallpaperInboxes
            let entries = try SharedImportQueue.snapshot(in: inboxes)
            guard !entries.isEmpty else {
                pendingSharedImport = capturingDirectImports > 0
                return pendingSharedImport
            }
            guard canPresentSharedImport else {
                let firstNotice = !pendingSharedImport
                pendingSharedImport = true
                if model.changeCount > 0 && firstNotice && model.message == nil {
                    model.message = L("A shared file is waiting. Save or discard your current changes, then import it.")
                }
                return true
            }
            pendingSharedImport = false
            isCheckingSharedImport = true
            defer { isCheckingSharedImport = false }
            // Foreground scans can defer, reject, or offer a file that the
            // user cancels. None of those outcomes is a navigation request.
            sharedImportNoticeShown = true
            let selection: SharedImportQueue.Selection<IncomingShareOffer> = await SharedImportQueue.next(in: entries) { inbox, entry in
                guard canPresentSharedImport else { return .deferred(nil) }
                if inbox.kind == .wallpaper {
                    do { return .ready(.wallpaper(try await SharedWallpaperImports.prepare(entry, from: inbox))) }
                    catch {
                        if SharedPlistError.canRetry(error) { return .deferred(error.localizedDescription) }
                        inbox.reject(entry)
                        return .rejected(error.localizedDescription)
                    }
                }
                // Entries queued by older builds may be signing
                // material or GPX shared before type dispatch
                // existed. They must not reach MobileGestalt
                // verification; reject with the way out instead.
                let queuedKind = SharedFileKind.classify(name: entry.name)
                guard queuedKind == .mobileGestaltPlist else {
                    inbox.reject(entry)
                    return .rejected(LilaCopy.localized(
                        "已收到 \(entry.name)，但它不是 MobileGestalt plist，未送入校验。请重新分享一次，紫序会按文件类型送到对应页面（IPA/证书/描述文件→应用签名，GPX→虚拟定位，订阅配置→网络中心）。",
                        "Received \(entry.name), but it is not a MobileGestalt plist, so it was not sent to verification. Share it again and LilaShift will route it by type (IPA/certificate/profile to App Signing, GPX to Virtual Location, network configuration to Network Hub)."))
                }
                switch await model.prepareSharedPlist(entry, from: inbox) {
                case .ready(let offer): return .ready(.plist(offer))
                case .deferred(let message): return .deferred(message)
                case .rejected(let message): return .rejected(message)
                }
            }
            switch selection {
            case .ready(let offer):
                // Verification may suspend while reading the device. Recheck
                // presentation after that await; the unacknowledged inbox file
                // remains available when the new modal/busy gate clears.
                guard canPresentSharedImport else {
                    if case .wallpaper(let wallpaper) = offer { wallpaper.cleanUp() }
                    pendingSharedImport = true
                    return true
                }
                pendingSharedImport = true
                switch offer {
                case .plist(let plist): importOffer = plist; showsImportConfirmation = true
                case .wallpaper(let wallpaper): wallpaperOffer = wallpaper; showsWallpaperConfirmation = true
                }
            case .deferred(let message):
                // A UI/busy gate can resume automatically. An unavailable device
                // identity waits for the next foreground/share event, avoiding
                // an isBusy -> retry -> isBusy loop on the same retained file.
                pendingSharedImport = message == nil
                if let message { model.message = message }
            case .empty(let lastRejection):
                pendingSharedImport = false
                if let lastRejection { model.message = lastRejection }
            }
            return selection.blocksAutomaticRead
        } catch {
            model.message = error.localizedDescription
            return true
        }
    }

    private func showShareNoticeIfNeeded() {
        guard !sharedImportNoticeShown, acceptedWelcome, !isPreviewSession, !scanningRouted,
              !showsRoutedSigning, !showsRoutedLocation, presentedRoutedIDs.isEmpty,
              importOffer == nil, model.message == nil, !pendingSharedImport else { return }
        sharedImportNoticeShown = true
        showsShareNotice = true
    }

}
