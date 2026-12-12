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

/// Adapter for the Aurora root's selected-tab and NavigationPath owner.
/// It never opens an unprotected Network Hub view or a second modal stack.
struct AuroraExternalNetworkIntake: ViewModifier {
    @AppStorage(OpenLilaShiftNetworkHub.requestKey) private var shortcutRequest = ""
    let open: (AuroraCatalogRoute) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: shortcutRequest, initial: true) { _, request in
                guard !request.isEmpty else { return }
                shortcutRequest = ""
                if ExternalNetworkRoute.recognizesShortcut(request) { routeToHub() }
            }

    }

    private func routeToHub() {
        open(AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID))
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
