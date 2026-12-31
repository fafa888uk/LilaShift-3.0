import CryptoKit
import Foundation
import XCTest
@testable import GestaltX

/// Type dispatch for shared/opened files: only a MobileGestalt plist
/// may reach MobileGestalt verification. Everything else routes to
/// its own page or is refused as unknown.
final class SharedFileRoutingTests: XCTestCase {
    func testExtensionDispatch() {
        let cases: [(String, SharedFileKind)] = [
            ("com.apple.MobileGestalt.plist", .mobileGestaltPlist),
            ("gestalt.xml", .mobileGestaltPlist),
            ("pack.tendies", .wallpaper),
            ("pack.zip", .wallpaper),
            ("nodes.yaml", .network),
            ("nodes.yml", .network),
            ("sub.json", .network),
            ("sub.txt", .network),
            ("sub.lilanodes", .network),
            ("Glass.ipa", .ipa),
            ("cert.p12", .certificate),
            ("cert.pfx", .certificate),
            ("cert.cer", .certificate),
            ("profile.mobileprovision", .profile),
            ("profile.provisionprofile", .profile),
            ("AuthKey.p8", .teamKey),
            ("route.gpx", .gpx),
            ("photo.png", .unknown),
            ("notes.docx", .unknown),
            ("archive.tar.gz", .unknown),
            ("noextension", .unknown),
        ]
        for (name, expected) in cases {
            XCTAssertEqual(SharedFileKind.classify(name: name), expected, name)
        }
    }

    func testExtensionWinsOverGenericDeclaredType() {
        // Senders label an IPA as a zip, a GPX as XML and a .p12 as
        // public.data; the name decides, never the generic type.
        XCTAssertEqual(SharedFileKind.classify(name: "Glass.ipa",
                                               typeIdentifiers: ["public.zip-archive"]), .ipa)
        XCTAssertEqual(SharedFileKind.classify(name: "route.gpx",
                                               typeIdentifiers: ["public.xml"]), .gpx)
        XCTAssertEqual(SharedFileKind.classify(name: "cert.p12",
                                               typeIdentifiers: ["public.data"]), .certificate)
        XCTAssertEqual(SharedFileKind.classify(name: "profile.mobileprovision",
                                               typeIdentifiers: ["public.data"]), .profile)
    }

    func testDeclaredTypeFallbackAndUnknown() {
        XCTAssertEqual(SharedFileKind.classify(name: "shared",
                                               typeIdentifiers: ["com.apple.property-list"]),
                       .mobileGestaltPlist)
        XCTAssertEqual(SharedFileKind.classify(name: "shared",
                                               typeIdentifiers: ["com.topografix.gpx"]), .gpx)
        XCTAssertEqual(SharedFileKind.classify(name: "shared",
                                               typeIdentifiers: ["public.data"]), .unknown)
        XCTAssertEqual(SharedFileKind.classify(name: "shared",
                                               typeIdentifiers: ["public.item"]), .unknown)
        XCTAssertEqual(SharedFileKind.classify(name: "shared", typeIdentifiers: []), .unknown)
    }

    func testRoutedKindsNeverUsePlistQueue() {
        for kind in [SharedFileKind.ipa, .certificate, .profile, .teamKey, .gpx, .network] {
            XCTAssertTrue(kind.usesRoutedInbox, "\(kind)")
        }
        XCTAssertFalse(SharedFileKind.mobileGestaltPlist.usesRoutedInbox)
        XCTAssertFalse(SharedFileKind.wallpaper.usesRoutedInbox)
        XCTAssertFalse(SharedFileKind.unknown.usesRoutedInbox)
        XCTAssertTrue(SharedFileKind.ipa.isSigningMaterial)
        XCTAssertFalse(SharedFileKind.gpx.isSigningMaterial)
    }

    func testSuggestedNameAndFileRepresentationsKeepTheSpecificType() {
        let cases: [(String?, String, [String], SharedFileKind, String)] = [
            ("Release", "release.IPA", ["public.zip-archive"], .ipa, "release.ipa"),
            ("Route", "temporary.xml", ["public.xml", "com.topografix.gpx"], .gpx, "Route.gpx"),
            ("Package", "tmp.zip", ["public.zip-archive", "com.fafa.lilashift.ipa"], .ipa, "Package.ipa"),
            (nil, "profile", ["com.apple.mobileprovision"], .profile, "profile.mobileprovision"),
            ("Public", "data", ["public.x509-certificate"], .certificate, "Public.cer"),
            ("data", "certificate.pfx", ["public.data"], .certificate, "certificate.pfx"),
            ("account", "data", ["com.fafa.lilashift.teamkey"], .teamKey, "account.p8")
        ]
        for (suggested, file, identifiers, expected, expectedName) in cases {
            let resolved = SharedFileKind.resolve(suggestedName: suggested, fileName: file, typeIdentifiers: identifiers)
            XCTAssertEqual(resolved.kind, expected)
            let safe = SharedRoutedInbox.displayName(resolved.name, kind: expected)
            XCTAssertEqual(safe, expectedName)
            XCTAssertEqual(SharedFileKind.classify(name: safe), expected)
        }
        XCTAssertEqual(SharedFileKind.classify(name: "data", typeIdentifiers: ["com.fafa.lilashift.network-config"]), .network)
        XCTAssertEqual(SharedFileKind.classify(name: "data", typeIdentifiers: ["public.zip-archive", "com.apple.itunes.ipa"]), .ipa)
    }

    func testLongAndExtensionlessRoutedNamesStayUsable() {
        let long = String(repeating: "紫序", count: 180)
        for (kind, ext) in [(SharedFileKind.ipa, "ipa"), (.certificate, "cer"), (.profile, "mobileprovision"),
                            (.network, "conf"), (.teamKey, "p8"), (.gpx, "gpx")] {
            let safe = SharedRoutedInbox.displayName("../" + long + "." + ext, kind: kind)
            XCTAssertLessThanOrEqual(safe.utf8.count, 200)
            XCTAssertFalse(safe.contains("/"))
            XCTAssertTrue(safe.hasSuffix("." + ext))
            XCTAssertEqual(SharedFileKind.classify(name: safe), kind)
        }
        XCTAssertEqual(SharedRoutedInbox.displayName("..", kind: .ipa), "shared.ipa")
        XCTAssertEqual(SharedRoutedInbox.displayName("选择文件", kind: .profile), "选择文件.mobileprovision")
    }

    func testTruncatedLegacyDisplayNameRecoversOnlyOneSameKindPayload() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        for (kind, ext) in [(SharedFileKind.ipa, "ipa"), (.certificate, "cer"),
                            (.profile, "mobileprovision"), (.network, "yml"), (.gpx, "gpx"), (.teamKey, "p8")] {
            let id = UUID()
            let dir = root.appendingPathComponent(kind.rawValue).appendingPathComponent(id.uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let entry = SharedRoutedInbox.Entry(id: id, kind: kind, name: String(repeating: "a", count: 200),
                                                 created: Date(), byteCount: 3, directory: dir)
            let wrong = dir.appendingPathComponent("payload.plist")
            try Data([1, 2, 3]).write(to: wrong)
            XCTAssertEqual(SharedRoutedInbox.restoringLegacySuffix(entry).name, entry.name)
            let file = dir.appendingPathComponent("payload." + ext)
            try Data([1, 2, 3]).write(to: file)
            XCTAssertEqual(SharedRoutedInbox.restoringLegacySuffix(entry).name, entry.name)
            try fm.removeItem(at: wrong)
            let restored = SharedRoutedInbox.restoringLegacySuffix(entry)
            XCTAssertEqual(restored.id, id)
            XCTAssertEqual(restored.created, entry.created)
            XCTAssertTrue(restored.name.hasSuffix("." + ext))
            XCTAssertLessThanOrEqual(restored.name.utf8.count, 200)
            XCTAssertEqual(try SharedRoutedInbox.payload(for: restored).path, file.path)
            try Data([1]).write(to: file)
            XCTAssertThrowsError(try SharedRoutedInbox.payload(for: restored))
        }
    }

    func testScopedNetworkInboxSkipsStaleRoutesAndPublishesOnlyVerifiedEntries() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let stale = root.appendingPathComponent("stale", isDirectory: true)
        let live = root.appendingPathComponent("live", isDirectory: true)
        for folder in [stale, live] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let recipient = Curve25519.KeyAgreement.PrivateKey()
        let name = "recipient-v1.pub"
        try Data("truncated".utf8).write(to: stale.appendingPathComponent(name))
        try recipient.publicKey.rawRepresentation.write(to: live.appendingPathComponent(name))
        let payload = Data("offline configuration".utf8)
        XCTAssertThrowsError(try SharedNetworkInbox.stage(payload, in: [stale]))
        XCTAssertThrowsError(try SharedNetworkInbox.stage(Data(), in: [live]))
        let entry = try SharedNetworkInbox.stage(payload, in: [stale, live])
        XCTAssertEqual(entry.url.deletingLastPathComponent().standardizedFileURL.path, live.standardizedFileURL.path)
        XCTAssertEqual(try SharedNetworkInbox.open(entry, with: recipient), payload)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: stale.path), [name])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: live.path).sorted(), [name, entry.url.lastPathComponent].sorted())
        try entry.remove()

        // A real full queue must not be spread across otherwise usable groups.
        try recipient.publicKey.rawRepresentation.write(to: stale.appendingPathComponent(name))
        for _ in 0..<8 {
            try payload.write(to: stale.appendingPathComponent(UUID().uuidString + ".hub"))
        }
        XCTAssertThrowsError(try SharedNetworkInbox.stage(payload, in: [stale, live]))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: live.path), [name])
    }

    func testNetworkInboxScopesHostsAndOnlyRecognizesMatchingLegacyRecipient() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let full = try XCTUnwrap(SharedNetworkInbox.directory(in: root, hostIdentifier: "com.example.full"))
        let free = try XCTUnwrap(SharedNetworkInbox.directory(in: root, hostIdentifier: "com.example.free"))
        let legacy = root.appendingPathComponent("NetworkHub-(SharedAppGroups.hostBundleIdentifier)", isDirectory: true)
        XCTAssertEqual(full.lastPathComponent, "NetworkHub-com.example.full")
        XCTAssertNotEqual(full, free)
        XCTAssertNil(SharedNetworkInbox.directory(in: root, hostIdentifier: "../other"))
        XCTAssertNil(SharedNetworkInbox.directory(in: root, hostIdentifier: ""))
        for dir in [full, free, legacy] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let marker = "recipient-v1.pub"
        let recipient = Data(repeating: 7, count: 32)
        try recipient.write(to: full.appendingPathComponent(marker))
        try Data(repeating: 8, count: 32).write(to: free.appendingPathComponent(marker))
        XCTAssertEqual(SharedNetworkInbox.readableDirectories(for: full), [full])
        try Data([7]).write(to: legacy.appendingPathComponent(marker))
        XCTAssertEqual(SharedNetworkInbox.readableDirectories(for: full), [full])
        try recipient.write(to: legacy.appendingPathComponent(marker))
        XCTAssertEqual(SharedNetworkInbox.readableDirectories(for: full).map(\.path), [full.path, legacy.path])
        XCTAssertEqual(SharedNetworkInbox.readableDirectories(for: free), [free])
        let link = root.appendingPathComponent("NetworkHub-link", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: full)
        XCTAssertTrue(SharedNetworkInbox.readableDirectories(for: link).isEmpty)
    }

    func testPreviewShowsReadableEntriesButEraseRequiresCompleteNetworkScan() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let inbox = root.appendingPathComponent("GestaltX/RoutedInbox")
            .appendingPathComponent(SharedAppGroups.hostBundleIdentifier).appendingPathComponent("network")
        let now = Date()
        let good = SharedRoutedInbox.Entry(id: UUID(), kind: .network, name: "ok.yaml", created: now, byteCount: 3)
        let goodDir = inbox.appendingPathComponent(good.id.uuidString)
        let badDir = inbox.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: goodDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: badDir, withIntermediateDirectories: true)
        try JSONEncoder().encode(good).write(to: goodDir.appendingPathComponent("entry.json"))
        try Data([1, 2, 3]).write(to: goodDir.appendingPathComponent("payload.yaml"))
        try Data(repeating: 0, count: 17 * 1024).write(to: badDir.appendingPathComponent("entry.json"))
        func scan(_ strict: Bool) throws -> [SharedRoutedInbox.Entry] {
            try SharedRoutedInbox.scan(in: [root], kinds: [.network], now: now, requireComplete: strict)
        }
        XCTAssertEqual(try scan(false).map(\.id), [good.id])
        XCTAssertThrowsError(try scan(true))
        XCTAssertTrue(fm.fileExists(atPath: goodDir.path))
        try fm.removeItem(at: badDir)
        XCTAssertEqual(try scan(true).map(\.id), [good.id])
    }

    func testErasingPendingNetworksIsScopedAndReportsRejectedAcknowledgements() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func entry(_ kind: SharedFileKind) throws -> SharedRoutedInbox.Entry {
            let id = UUID()
            let dir = root.appendingPathComponent(kind.rawValue).appendingPathComponent(id.uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return SharedRoutedInbox.Entry(id: id, kind: kind, name: "item", created: Date(), byteCount: 1, directory: dir)
        }
        let network = try entry(.network)
        let another = try entry(.network)
        let route = try entry(.gpx)
        let ipa = try entry(.ipa)
        var invalid = network
        invalid.directory = ipa.directory
        XCTAssertFalse(SharedRoutedInbox.discardNetworkEntries([invalid, route, network, another, ipa]))
        for item in [network, another] {
            XCTAssertFalse(fm.fileExists(atPath: try XCTUnwrap(item.directory).path))
        }
        for item in [route, ipa] {
            XCTAssertTrue(fm.fileExists(atPath: try XCTUnwrap(item.directory).path))
        }
        XCTAssertTrue(SharedRoutedInbox.discardNetworkEntries([route, ipa]))
    }

    func testExactPayloadCanBeRetriedWithoutRemovingAnotherFile() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        for kind in [SharedFileKind.network, .ipa, .gpx] {
            let id = UUID()
            let directory = root.appendingPathComponent(kind.rawValue).appendingPathComponent(id.uuidString)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let ext = kind == .network ? "yaml" : kind.rawValue
            let url = directory.appendingPathComponent("payload." + ext)
            try Data([1, 2, 3]).write(to: url)
            let entry = SharedRoutedInbox.Entry(id: id, kind: kind, name: "item." + ext,
                                                 created: Date(), byteCount: 3, directory: directory)
            XCTAssertEqual(try SharedRoutedInbox.payload(for: entry).path, url.path)
            XCTAssertEqual(try SharedRoutedInbox.payload(for: entry).path, url.path)
            try Data([9]).write(to: url)
            XCTAssertThrowsError(try SharedRoutedInbox.payload(for: entry))
            XCTAssertTrue(fm.fileExists(atPath: url.path))
            XCTAssertTrue(SharedRoutedInbox.discard(entry))
            XCTAssertTrue(SharedRoutedInbox.discard(entry)) // A concurrent acknowledgement is harmless.
            XCTAssertFalse(fm.fileExists(atPath: directory.path))
        }
    }
}
