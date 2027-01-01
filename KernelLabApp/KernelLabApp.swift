// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Standalone entry point for the experimental kernel channel lab.
///
/// This app target exists so the channel layer and its vendored
/// backend build for arm64e — the architecture the backend's
/// kernel read/write primitives require — without narrowing the
/// shipping app to arm64e and without pulling the signing stack
/// (whose binary dependency ships no arm64e slice) into the lab
/// bundle. It presents the same lab page the shipping app hosts
/// under Experimental, with the same profile gate, risk consent
/// and session rollback behaviour; nothing here weakens them.
@main
struct KernelLabApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                KernelChannelLabView()
            }
        }
    }
}
