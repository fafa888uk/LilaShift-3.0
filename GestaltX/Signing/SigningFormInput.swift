// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// File-provider type metadata can be generic. Filter by the selected
/// destination before opening files. Content validation is still mandatory.
enum SigningIntakeAction: String {
    case identity, profiles, review, package, sign

    var title: String {
        switch self {
        case .identity: return signCopy("导入我的证书 · .p12 / .pfx", "Import my .p12 / .pfx")
        case .profiles: return signCopy("导入描述文件 · 可多选或 zip 包", "Add profiles · multi-select or .zip")
        case .review: return signCopy("核对并保存签名资料", "Review and save")
        case .package: return signCopy("选择要签名的 IPA", "Choose IPA to sign")
        case .sign: return signCopy("检查组件并签名", "Review components and sign")
        }
    }

    var symbol: String {
        switch self {
        case .identity: return "key.fill"
        case .profiles: return "doc.on.doc"
        case .review: return "checkmark.seal"
        case .package: return "square.and.arrow.down"
        case .sign: return "signature"
        }
    }
}

extension SigningOverview {
    func intakeAction(hasDraft: Bool, now: Date = Date()) -> SigningIntakeAction {
        if hasDraft { return .review }
        guard materialSaved, !certificateUnreadable, let certificateExpiry, certificateExpiry > now else {
            return .identity
        }
        if profileUnreadableCount > 0 { return .profiles }
        if appleIDUsername == nil && (profileCount == 0 || (latestProfileExpiry ?? .distantPast) <= now) {
            return .profiles
        }
        return pendingImport == nil ? .package : .sign
    }
}

enum SigningIntake: Equatable {
    case identity, profiles, team, app

    func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        switch self {
        // .pfx is PKCS#12 like .p12; .cer is a bare
        // certificate accepted for viewing only (no private
        // key, cannot sign) and handled separately by the UI.
        case .identity: return ext == "p12" || ext == "pfx" || ext == "cer"
        // A .zip is a profile bundle: certificate handouts (our
        // own install site's included) ship the profiles inside
        // an archive; the selection reader expands it and keeps
        // only the profile entries.
        case .profiles: return ext == "mobileprovision" || ext == "provisionprofile" || ext == "zip"
        case .team: return ext == "p8"
        case .app: return ext == "ipa"
        }
    }

    /// True for a bare-certificate file: view-only material.
    static func isViewOnlyCertificate(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "cer"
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
