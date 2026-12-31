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
        var published = false
        for folder in directories {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard isDirectory(folder) else { continue }
                let recipientURL = folder.appendingPathComponent(publicKeyFile)
                let recipient = publicKey.rawRepresentation
                try recipient.write(to: recipientURL, options: [.atomic])
                let confirmed = try SharedPlistInbox.readAttachment(at: recipientURL, limit: recipient.count)
                guard confirmed == recipient else { continue }
                published = true
            } catch {
                // A stale App Group must not block the next valid container.
                continue
            }
        }
        guard published else { throw InboxError.unavailable }
    }

    static func stage(_ payload: Data) throws -> Entry {
        try stage(payload, in: directories)
    }

    // Testable with ephemeral app-owned directories. Production calls only
    // the wrapper above, which supplies signed, reachable host/extension pairs.
    static func stage(_ payload: Data, in directories: [URL]) throws -> Entry {
        guard !payload.isEmpty, payload.count <= maxBytes else { throw InboxError.invalidPayload }
        var firstFailure: Error?
        for folder in directories {
            guard isDirectory(folder) else { continue }
            let audience = folder.appendingPathComponent(publicKeyFile)
            guard let key = try? SharedPlistInbox.readAttachment(at: audience, limit: 32),
                  let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key) else { continue }
            let existing: [Entry]
            do { existing = try scan(folder, strict: true) }
            catch {
                if firstFailure == nil { firstFailure = error }
                continue
            }
            // Never use fallback containers to defeat the queue limit.
            guard existing.count < 8 else { throw InboxError.queueFull }
            let id = UUID()
            let url = folder.appendingPathComponent(id.uuidString + ".hub")
            let temp = folder.appendingPathComponent("." + id.uuidString + ".pending")
            do {
                let envelope = try seal(payload, to: recipient)
                try envelope.write(to: temp, options: [.atomic, .completeFileProtection])
                defer { try? FileManager.default.removeItem(at: temp) }
                // Never expose an entry while the recipient or bytes are
                // unconfirmed. A stale first pair may not block a healthy one.
                let stored = try SharedPlistInbox.readAttachment(at: temp, limit: envelope.count)
                let current = try SharedPlistInbox.readAttachment(at: audience, limit: key.count)
                guard stored == envelope, key == current else { throw InboxError.unavailable }
                try FileManager.default.moveItem(at: temp, to: url)
                return Entry(id: id, url: url)
            } catch {
                if firstFailure == nil { firstFailure = error }
            }
        }
        throw firstFailure ?? InboxError.unavailable
    }

    static func oldest() -> Entry? {
        directories.flatMap { readableDirectories(for: $0) }.flatMap(pending(in:)).min {
            ($0.url.creationDate ?? .distantFuture) < ($1.url.creationDate ?? .distantFuture)
        }
    }

    static func discardAll() throws {
        for folder in directories {
            guard isDirectory(folder) else { continue }
            // An older shared queue can contain items for more than one
            // host even if its most recent recipient matches. A bulk erase
            // must not destroy those entries or change its recipient.
            for entry in try scan(folder, strict: true) { try entry.remove() }
            do { try FileManager.default.removeItem(at: folder.appendingPathComponent(publicKeyFile)) }
            catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {}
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
        let host = SharedAppGroups.hostBundleIdentifier
        return InstalledAppGroups.shareContainers.compactMap { root in
            return directory(in: root, hostIdentifier: host)
        }
    }

    private static let legacyName = "NetworkHub-(SharedAppGroups.hostBundleIdentifier)"

    static func directory(in root: URL, hostIdentifier: String) -> URL? {
        guard !hostIdentifier.isEmpty, hostIdentifier != ".", hostIdentifier != "..",
              !hostIdentifier.contains("/"), !hostIdentifier.contains("\0"),
              "NetworkHub-" + hostIdentifier != legacyName else { return nil }
        return root.appendingPathComponent("NetworkHub-\(hostIdentifier)", isDirectory: true)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.type] as? FileAttributeType) == .typeDirectory
    }

    /// The old name was a literal, shared by every host in the group. New
    /// writes are scoped to the host. Only show a legacy queue when both
    /// recipient markers exist and match; leave its sealed payloads in place.
    static func readableDirectories(for scoped: URL) -> [URL] {
        guard isDirectory(scoped) else { return [] }
        let legacy = scoped.deletingLastPathComponent().appendingPathComponent(legacyName, isDirectory: true)
        guard legacy != scoped, isDirectory(legacy),
              let current = try? SharedPlistInbox.readAttachment(
                at: scoped.appendingPathComponent(publicKeyFile), limit: 32),
              current.count == 32,
              let previous = try? SharedPlistInbox.readAttachment(
                at: legacy.appendingPathComponent(publicKeyFile), limit: 32),
              previous == current else { return [scoped] }
        return [scoped, legacy]
    }

    private static func pending(in folder: URL) -> [Entry] {
        (try? scan(folder, strict: false)) ?? []
    }

    private static func scan(_ folder: URL, strict: Bool) throws -> [Entry] {
        let entries = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]
        )
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        return try entries.compactMap { url in
            guard url.pathExtension == "hub", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
            else { return nil }
            do {
                let facts = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard facts.isRegularFile == true, facts.isSymbolicLink != true else { return nil }
                if let date = url.creationDate, date < cutoff {
                    if folder.lastPathComponent != legacyName { try FileManager.default.removeItem(at: url) }
                    return nil
                }
                return Entry(id: id, url: url)
            } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                return nil
            } catch {
                // One unavailable item must not hide the rest of a preview.
                if strict { throw error }
                return nil
            }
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
