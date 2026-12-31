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
            SharedRoutedInbox.discard(entry)
            XCTAssertFalse(fm.fileExists(atPath: directory.path))
        }
    }
}
