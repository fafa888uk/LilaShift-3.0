// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Simulator-only XCTest host. Its application scene and default data
/// container are managed by iOS. No product capabilities are requested.
@main
struct PresentationRunnerApp: App {
    var body: some Scene {
        WindowGroup { Color.clear }
    }
}
