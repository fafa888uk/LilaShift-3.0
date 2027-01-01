// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One explicit export of the currently bound (imported)
/// certificate: a ZIP holding the saved .p12 archive byte-for-byte
/// plus every saved provisioning profile, laid out the way
/// certificate handout archives are organised (a .p12 next to the
/// .mobileprovision files it belongs with), so another signing
/// tool can import the pair directly.
///
/// The package is built only when the user asks for it, from the
/// material already saved in the app — the .p12 keeps its original
/// password, which is the password saved with the certificate in
/// the app; `password` carries it to the export sheet so the user
/// can enter it in the receiving tool. The temporary directory is
/// removed once the export item is released, mirroring
/// `LocalSignedIPA`'s lifetime handling.
final class BoundCertificateExport: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    /// The .p12 password exactly as saved with the certificate.
    let password: String
    /// Team identifier read from the saved profiles, when any
    /// profile parsed; used for display, never as a gate.
    let teamID: String?
    let profileCount: Int
    private let directory: URL

    static let fileName = "LilaShift-Certificate.zip"
    static let archiveEntryName = "certificate.p12"

    init(directory: URL, password: String, teamID: String?, profileCount: Int) {
        self.directory = directory
        url = directory.appendingPathComponent(Self.fileName)
        self.password = password
        self.teamID = teamID
        self.profileCount = profileCount
    }

    deinit {
        let temp = directory
        DispatchQueue.global(qos: .utility).async {
            guard temp.deletingLastPathComponent().standardizedFileURL.path == FileManager.default.temporaryDirectory.standardizedFileURL.path,
                  temp.lastPathComponent.hasPrefix("Certificate-"),
                  UUID(uuidString: String(temp.lastPathComponent.dropFirst(12))) != nil else { return }
            try? FileManager.default.removeItem(at: temp)
        }
    }
}
