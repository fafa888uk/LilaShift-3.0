// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

enum SharedNetworkInbox {
    static let notification = Notification.Name("LilaShift.NetworkHub.sharedConfiguration")
    static let maxBytes = 4 * 1024 * 1024
    private static let sealContext = Data("LilaShift sealed share v1".utf8)
    private static let publicKeyFile = "recipient-v1.pub"

    struct Entry: Sendable {
        let id: UUID
        let url: URL
        func remove() throws { try FileManager.default.removeItem(at: url) }
    }

    static func isNetworkFile(_ name: String) -> Bool {
        ["yaml", "yml", "json", "txt", "lilanodes", "conf"].contains((name as NSString).pathExtension.lowercased())
    }

    static func publish(_ publicKey: Curve25519.KeyAgreement.PublicKey) throws {
        for folder in directories {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try publicKey.rawRepresentation.write(to: folder.appendingPathComponent(publicKeyFile), options: [.atomic])
        }
    }

    static func stage(_ payload: Data) throws -> Entry {
        guard !payload.isEmpty, payload.count <= maxBytes else { throw InboxError.invalidPayload }
        for folder in directories {
            let audience = folder.appendingPathComponent(publicKeyFile)
            guard let key = try? SharedPlistInbox.readAttachment(at: audience, limit: 32),
                  let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key) else { continue }
            let existing = pending(in: folder)
            guard existing.count < 8 else { throw InboxError.queueFull }
            let envelope = try seal(payload, to: recipient)
            let id = UUID()
            let url = folder.appendingPathComponent(id.uuidString + ".hub")
            try envelope.write(to: url, options: [.atomic, .completeFileProtection])
            return Entry(id: id, url: url)
        }
        throw InboxError.unavailable
    }

    static func oldest() -> Entry? {
        directories.flatMap(pending(in:)).min {
            ($0.url.creationDate ?? .distantFuture) < ($1.url.creationDate ?? .distantFuture)
        }
    }

    static func discardAll() {
        for folder in directories {
            for entry in pending(in: folder) { try? entry.remove() }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(publicKeyFile))
        }
    }

    static func open(_ entry: Entry, with recipient: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        try open(SharedPlistInbox.readAttachment(at: entry.url, limit: maxBytes + 61), with: recipient)
    }

    static func seal(_ payload: Data, to recipient: Curve25519.KeyAgreement.PublicKey) throws -> Data {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let key = try deriveKey(ephemeral, recipient)
        guard let ciphertext = try AES.GCM.seal(payload, using: key, authenticating: sealContext).combined else {
            throw InboxError.invalidPayload
        }
        return Data([1]) + ephemeral.publicKey.rawRepresentation + ciphertext
    }

    static func open(_ envelope: Data, with recipient: Curve25519.KeyAgreement.PrivateKey) throws -> Data {
        guard (62...(maxBytes + 61)).contains(envelope.count), envelope.first == 1 else { throw InboxError.invalidPayload }
        let keyData = envelope.dropFirst().prefix(32)
        let sender = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: keyData)
        let key = try deriveKey(recipient, sender)
        let body = try AES.GCM.SealedBox(combined: envelope.dropFirst(33))
        return try AES.GCM.open(body, using: key, authenticating: sealContext)
    }

    private static func deriveKey(
        _ local: Curve25519.KeyAgreement.PrivateKey, _ remote: Curve25519.KeyAgreement.PublicKey
    ) throws -> SymmetricKey {
        try local.sharedSecretFromKeyAgreement(with: remote)
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: sealContext, sharedInfo: Data(), outputByteCount: 32)
    }

    private static var directories: [URL] {
        GXEntitlementsReader.usableAppGroups().compactMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)?
                .appendingPathComponent("NetworkHub-(SharedAppGroups.hostBundleIdentifier)", isDirectory: true)
        }
    }

    private static func pending(in folder: URL) -> [Entry] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )) ?? []
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        return entries.compactMap { url in
            guard url.pathExtension == "hub", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else {
                return nil
            }
            if let date = url.creationDate, date < cutoff {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return Entry(id: id, url: url)
        }
    }

    private enum InboxError: LocalizedError {
        case invalidPayload, queueFull, unavailable

        var errorDescription: String? {
            switch self {
            case .invalidPayload: "The shared configuration is empty or exceeds 4 MB."
            case .queueFull: "Import or discard the waiting network configurations in LilaShift first."
            case .unavailable: "Open LilaShift’s Network Hub before sharing a configuration. Both targets need the same App Group."
            }
        }
    }
}

private extension URL {
    var creationDate: Date? { try? resourceValues(forKeys: [.creationDateKey]).creationDate }
}
