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
}
