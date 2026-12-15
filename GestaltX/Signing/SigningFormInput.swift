// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// File-provider type metadata can be generic. Filter by the selected
/// destination before opening files. Content validation is still mandatory.
enum SigningIntake: Equatable {
    case identity, profiles, team, app

    func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        switch self {
        case .identity: return ext == "p12"
        case .profiles: return ext == "mobileprovision" || ext == "provisionprofile"
        case .team: return ext == "p8"
        case .app: return ext == "ipa"
        }
    }
}

/// Keep manually entered text when the app returns to the foreground.
struct PairingField {
    private(set) var value = ""
    private var typed = false

    mutating func edit(_ text: String) {
        value = text
        typed = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func refresh(validatedPeer: String?) {
        guard !typed else { return }
        value = validatedPeer ?? ""
    }
}
