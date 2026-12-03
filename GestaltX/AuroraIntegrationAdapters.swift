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
