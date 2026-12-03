// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// An app-scoped owner for the two interchangeable roots to adopt together.
/// Sharing only one root would allow two independent document owners, so the
/// switch-over must be atomic in the composition root. No read is initiated.
/// NOTE (build #17): this holder must NOT be @MainActor — a @MainActor class
/// with no @Published members cannot synthesize ObservableObject conformance
/// (Swift 6: "does not conform to protocol 'ObservableObject'"), and its
/// members are only ever touched from main-actor SwiftUI code, so the
/// annotation buys nothing here. The contained GestaltManager and
/// HomeDiagnosticsCache stay @MainActor.
final class AppDocumentSession: ObservableObject {
    private(set) lazy var document = GestaltManager()
    private(set) lazy var diagnostics = HomeDiagnosticsCache()
    private let preparation = AppDocumentSessionPreparation()

    @MainActor
    func prepareBackupIndex() async {
        let document = self.document
        await preparation.prepareBackupIndex { await document.refreshBackupIndex() }
    }

    /// Silent automatic entry is session-scoped. Explicit "Read" actions
    /// are still handled by the existing manager and may always be retried.
    @MainActor
    func readAutomaticallyIfNeeded() async {
        guard !document.hasDocument, !document.isBusy else { return }
        let document = self.document
        await preparation.runAutomaticRead { await document.connectForAuroraIfNeeded() }
    }
}

/// Environment slot for the shared session. Nil default: a root hosted
/// outside GestaltXApp (tests, previews) keeps its own local instances.
private struct AppDocumentSessionKey: EnvironmentKey {
    static let defaultValue: AppDocumentSession? = nil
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

/// Coordinates startup work only; never owns a document or touches files.
/// Deliberately not @MainActor (see the note on AppDocumentSession): all
/// entry points are the session's @MainActor methods, which serialize the
/// guards; the single-flight task state below is only mutated there or in
/// the one task it spawns.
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
