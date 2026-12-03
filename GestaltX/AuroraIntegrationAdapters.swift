// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// An app-scoped owner for the two interchangeable roots to adopt together.
/// Sharing only one root would allow two independent document owners, so the
/// switch-over must be atomic in the composition root. No read is initiated.
@MainActor
final class AppDocumentSession: ObservableObject {
    private(set) lazy var document = GestaltManager()
    private(set) lazy var diagnostics = HomeDiagnosticsCache()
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
