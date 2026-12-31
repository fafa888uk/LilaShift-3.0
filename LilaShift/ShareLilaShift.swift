// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum ShareLilaShift {
    static let releaseURL = GestaltBrand.website.appendingPathComponent("downloads", isDirectory: true)
    static func text() -> String {
        "\(GestaltBrand.displayName) · \(GestaltBrand.englishName)\n\(AL("Installed Version")) \(GestaltBrand.versionLabel)\n\(releaseURL.absoluteString)\n\(L("Telegram Updates Channel"))\n\(GestaltBrand.updates.absoluteString)"
    }
}
