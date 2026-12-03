// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// An app-scoped owner for the two interchangeable roots to adopt together.
/// Sharing only one root would allow two independent document owners, so the
/// switch-over must be atomic in the composition root. No read is initiated.
@MainActor
final class AppDocumentSession: ObservableObject {
    private(set) lazy var document = GestaltManager()
    private(set) lazy var diagnostics = HomeDiagnosticsCache()
    private let preparation = AppDocumentSessionPreparation()

    func prepareBackupIndex() async {
        await preparation.prepareBackupIndex { [document] in await document.refreshBackupIndex() }
    }

    /// Silent automatic entry is session-scoped. Explicit "Read" actions
    /// are still handled by the existing manager and may always be retried.
    func readAutomaticallyIfNeeded() async {
        guard !document.hasDocument, !document.isBusy else { return }
        await preparation.runAutomaticRead { [document] in await document.connectForAuroraIfNeeded() }
    }
}

private struct AppDocumentSessionKey: EnvironmentKey {
    static let defaultValue: AppDocumentSession? = nil
}

extension EnvironmentValues {
    var appDocumentSession: AppDocumentSession? {
        get { self[AppDocumentSessionKey.self] }
        set { self[AppDocumentSessionKey.self] = newValue }
    }
}

/// Coordinates startup work only; never owns a document or touches files.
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
            .onOpenURL { url in
                guard ExternalNetworkRoute.recognizesShareURL(url) else { return }
                routeToHub()
                NotificationCenter.default.post(name: SharedNetworkInbox.notification, object: nil)
            }
    }

    private func routeToHub() {
        open(AuroraCatalogRoute(featureID: ExternalNetworkRoute.featureID))
    }
}
