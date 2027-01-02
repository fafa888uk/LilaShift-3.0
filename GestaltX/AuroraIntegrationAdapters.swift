// SPDX-License-Identifier: GPL-3.0-only
import Combine
import SwiftUI

/// App-owned document and diagnostics. All service mutations stay on MainActor.
/// The nonisolated ObservableObject identity only pins the lifetime in SwiftUI.
final class AppDocumentSession: ObservableObject {
    // This token is used for lifetime only. View observation goes directly
    // to the main-actor services below, not through a synthesized publisher.
    let objectWillChange = ObservableObjectPublisher()

    @MainActor
    private final class State {
        let document = GestaltManager()
        let diagnostics = HomeDiagnosticsCache()
        let preparation = AppDocumentSessionPreparation()

        init() {
            // Drop the Keychain anchor on first launch (audit
            // P3-1): `ensureInstallID` had no caller, so an
            // install that never staged a spoof left no anchor
            // at all and could never be recognised after a
            // reinstall. The app session is the one production
            // construction point; test managers never pass
            // through here.
            _ = DeviceAnchor.ensureInstallID()
        }
    }

    @MainActor private var storage: State?

    @MainActor
    private var state: State {
        if let storage { return storage }
        let state = State()
        storage = state
        return state
    }

    @MainActor var document: GestaltManager { state.document }
    @MainActor var diagnostics: HomeDiagnosticsCache { state.diagnostics }

    @MainActor
    func prepareBackupIndex() async {
        let state = self.state
        await state.preparation.prepareBackupIndex { [document = state.document] in
            await document.refreshBackupIndex()
        }
    }

    /// Starts the backup-index warm-up without making the
    /// caller wait for it. At launch the intake used to await
    /// the whole index scan before the automatic device read
    /// could start, which put seconds of disk work on the
    /// read's critical path; the two have no data dependency,
    /// so the warm-up now runs alongside, and the
    /// preparation's own coalescing lets a later consumer
    /// (the backups page) await the same round through
    /// `prepareBackupIndex()` instead of starting another.
    @MainActor
    func warmBackupIndex() {
        Task { await prepareBackupIndex() }
    }

    /// Silent automatic entry is session-scoped. Explicit "Read" actions
    /// are still handled by the existing manager and may always be retried.
    @MainActor
    func readAutomaticallyIfNeeded() async {
        let state = self.state
        let document = state.document
        guard !document.hasDocument, !document.isBusy else { return }
        await state.preparation.runAutomaticRead { await document.connectForAuroraIfNeeded() }
    }
}

/// Environment slot for descendant tools and backups. Standalone previews can
/// still supply their own fixture manager without creating an app session.
private struct AppDocumentSessionKey: EnvironmentKey {
    static var defaultValue: AppDocumentSession? { nil }
}

extension EnvironmentValues {
    var appDocumentSession: AppDocumentSession? {
        get { self[AppDocumentSessionKey.self] }
        set { self[AppDocumentSessionKey.self] = newValue }
    }
}

/// The App Intent creates a fresh UUID on each invocation. Replaying the
/// last delivery must not pop a child opened since that invocation.
struct AuroraNetworkShortcutDelivery {
    private var lastRequest: String?

    mutating func consume(_ request: String) -> AuroraCatalogRoute? {
        guard ExternalNetworkRoute.recognizesShortcut(request) else { return nil }
        let token = request.uppercased()
        guard token != lastRequest else { return nil }
        lastRequest = token
        return AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID)
    }
}

/// Adapter for the Aurora root's selected-tab and NavigationPath owner.
/// It never opens an unprotected Network Hub view or a second modal stack.
struct AuroraExternalNetworkIntake: ViewModifier {
    @AppStorage(OpenLilaShiftNetworkHub.requestKey) private var shortcutRequest = ""
    @State private var delivery = AuroraNetworkShortcutDelivery()
    let open: (AuroraCatalogRoute) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: shortcutRequest, initial: true) { _, request in
                // A delayed callback must not clear a newer pending request.
                guard !request.isEmpty, request == shortcutRequest else { return }
                shortcutRequest = ""
                if let route = delivery.consume(request) { open(route) }
            }
    }
}

/// Coordinates startup work only; never owns a document or touches files.
/// Async entry points and task completion share the same isolation.
@MainActor
final class AppDocumentSessionPreparation {
    private var backupWarm = false
    private var backupTask: Task<Void, Never>?
    private var automaticReadStarted = false

    func prepareBackupIndex(_ load: @escaping @MainActor () async -> Bool) async {
        guard !Task.isCancelled, !backupWarm else { return }
        if let backupTask { await backupTask.value; return }
        let task = Task { [weak self] in
            let loaded = await load()
            self?.backupWarm = loaded
            self?.backupTask = nil
        }
        backupTask = task
        await task.value
    }

    func runAutomaticRead(_ read: @MainActor () async -> Void) async {
        guard !Task.isCancelled, !automaticReadStarted else { return }
        automaticReadStarted = true
        await read()
        if Task.isCancelled { automaticReadStarted = false }
    }
}
