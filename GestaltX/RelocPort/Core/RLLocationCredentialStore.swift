// SPDX-License-Identifier: AGPL-3.0-only
import Combine
import Foundation
import SwiftUI

/// Import state of the user-supplied MFi-v3 credential.
///
/// The associated value of `importedInvalid` is a localization key
/// (for example `reloc.credential.error.invalid`), never credential content.
public enum RLLocationCredentialStatus: Equatable {
    case notImported
    case importedValid
    case importedInvalid(String)
    case missingFiles
}

/// Errors thrown by `RLLocationCredentialStore.importCredential(certificateURL:identityURL:)`.
public enum RLLocationCredentialError: LocalizedError {
    case unreadableFile
    case invalidCredential
    case copyFailed

    public var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return L("reloc.credential.error.unreadable")
        case .invalidCredential:
            return L("reloc.credential.error.invalid")
        case .copyFailed:
            return L("reloc.credential.error.copy")
        }
    }
}

/// Stores the user-supplied MFi-v3 credential (certificate + private key) in the
/// app sandbox only, and builds the `RLMFiSigner` from it.
///
/// Rules (hard requirements, see the Reloc port report):
/// - No credential is ever bundled with the app. The upstream
///   `loadBundledMFiSigner()` bundle path was deleted, not moved here.
/// - Credential files live only under the sandbox `Documents/RelocMFi/`
///   directory (excluded from backup). They never go to an App Group,
///   UserDefaults, logs, or reports, and their contents are never displayed.
/// - Files are validated with `RLMFiSigner(certificateData:privateKeyData:)`
///   *before* anything is saved; a failed validation saves nothing.
/// - Callers only ever learn authenticated / not authenticated / not imported.
/// - The user must supply their own lawful MFi-v3 credential. Apple can
///   revoke a shared key at any time; after revocation the status reports
///   not authenticated and virtual location cannot start.
public final class RLLocationCredentialStore: ObservableObject {
    public static let credentialDirectoryName = "RelocMFi"
    public static let certificateFileName = "certificate.p7b"
    public static let identityFileName = "identity.pk8"

    /// Localization key describing why an imported credential is invalid.
    public static let invalidCredentialReasonKey = "reloc.credential.error.invalid"

    @Published public private(set) var status: RLLocationCredentialStatus = .notImported

    private let fileManager = FileManager.default

    public init() {
        refreshStatus()
    }

    /// Localization key for the current status (the `importedInvalid` case
    /// uses its own reason key instead).
    public var statusMessageKey: String {
        switch status {
        case .notImported:
            return "reloc.credential.status.not_imported"
        case .importedValid:
            return "reloc.credential.status.valid"
        case .importedInvalid(let reasonKey):
            return reasonKey
        case .missingFiles:
            return "reloc.credential.status.missing_files"
        }
    }

    public var credentialDirectory: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Self.credentialDirectoryName, isDirectory: true)
    }

    public var certificateURL: URL {
        credentialDirectory.appendingPathComponent(Self.certificateFileName)
    }

    public var identityURL: URL {
        credentialDirectory.appendingPathComponent(Self.identityFileName)
    }

    /// Imports a user-supplied MFi-v3 credential pair.
    ///
    /// The files are read (security-scoped when needed) and validated with
    /// `RLMFiSigner(certificateData:privateKeyData:)` first; only a pair that
    /// validates is copied into `Documents/RelocMFi/`. A failed validation
    /// saves nothing and throws `RLLocationCredentialError.invalidCredential`.
    public func importCredential(certificateURL: URL, identityURL: URL) throws {
        let certData = try readData(from: certificateURL)
        let keyData = try readData(from: identityURL)
        guard (try? RLMFiSigner(certificateData: certData, privateKeyData: keyData)) != nil else {
            status = .importedInvalid(Self.invalidCredentialReasonKey)
            throw RLLocationCredentialError.invalidCredential
        }
        do {
            try fileManager.createDirectory(at: credentialDirectory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var directoryURL = credentialDirectory
            try? directoryURL.setResourceValues(values)
            try certData.write(to: self.certificateURL, options: .atomic)
            try keyData.write(to: self.identityURL, options: .atomic)
        } catch {
            try? fileManager.removeItem(at: self.certificateURL)
            try? fileManager.removeItem(at: self.identityURL)
            status = .notImported
            throw RLLocationCredentialError.copyFailed
        }
        status = .importedValid
    }

    /// Deletes both imported credential files.
    public func clearCredentials() {
        try? fileManager.removeItem(at: certificateURL)
        try? fileManager.removeItem(at: identityURL)
        status = .notImported
    }

    /// Returns a signer built from the imported credential, or `nil` when no
    /// valid credential is imported. Never fabricates a success state.
    public func makeSigner() -> RLMFiSigner? {
        guard let certData = try? Data(contentsOf: certificateURL),
              let keyData = try? Data(contentsOf: identityURL),
              let signer = try? RLMFiSigner(certificateData: certData, privateKeyData: keyData) else {
            refreshStatus()
            return nil
        }
        if status != .importedValid {
            status = .importedValid
        }
        return signer
    }

    /// Re-reads the sandbox files and updates `status` (only assigns on change).
    public func refreshStatus() {
        let certExists = fileManager.fileExists(atPath: certificateURL.path)
        let keyExists = fileManager.fileExists(atPath: identityURL.path)
        let next: RLLocationCredentialStatus
        switch (certExists, keyExists) {
        case (false, false):
            next = .notImported
        case (true, true):
            if let certData = try? Data(contentsOf: certificateURL),
               let keyData = try? Data(contentsOf: identityURL),
               (try? RLMFiSigner(certificateData: certData, privateKeyData: keyData)) != nil {
                next = .importedValid
            } else {
                next = .importedInvalid(Self.invalidCredentialReasonKey)
            }
        default:
            next = .missingFiles
        }
        if status != next {
            status = next
        }
    }

    private func readData(from url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw RLLocationCredentialError.unreadableFile
        }
    }
}
