// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum ShareLilaShift {
    static let releaseURL = GestaltBrand.lilashift.appending(path: "releases/latest")
    static var versionLabel: String { "\(GestaltBrand.version) (\(GestaltBrand.build))" }

    static func text() -> String {
        "\(GestaltBrand.displayName) · \(GestaltBrand.englishName)\n\(AL("Installed Version")) \(versionLabel)\n\(releaseURL.absoluteString)\n\(L("Telegram Updates Channel"))\n\(GestaltBrand.updates.absoluteString)"
    }
}
