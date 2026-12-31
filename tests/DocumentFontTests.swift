// SPDX-License-Identifier: GPL-3.0-only
import CoreText
import Network
import Foundation
import XCTest
@testable import GestaltX

final class DocumentFontTests: XCTestCase {
    private func fixture(_ value: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: value, options: .ignoreUnknownCharacters))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testPreviewDoesNotNeedRegistrationAndIsNotInstallation() async throws {
        let folder = try temporaryFolder()
        let source = folder.appendingPathComponent("字体.TTF")
        let data = try fixture(Self.single)
        try data.write(to: source)
        let suite = "DocumentFontTests." + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let library = DocumentFontLibrary(folder: folder.appendingPathComponent("Library"), suite: suite)
        let added = try await library.add(source)
        let item = try XCTUnwrap(added.first)
        XCTAssertEqual(item.faces.map(\.id), ["LilaShape-Regular"])
        XCTAssertFalse(item.persistentInstalled)
        XCTAssertEqual(item.subtitle, "字体.TTF")
        let preview = try await library.preview(item, faceID: "LilaShape-Regular")
        XCTAssertEqual(CTFontCopyPostScriptName(preview.font) as String, "LilaShape-Regular")
        let profile = try await library.profile(item)
        XCTAssertFalse(profile.data.isEmpty)
        do {
            _ = try await library.add(source)
            XCTFail("A repeated import must not create duplicate records")
        } catch { XCTAssertEqual(error as? FontLibraryIssue, .duplicate) }
        let persisted = try await library.records()
        XCTAssertEqual(persisted, added)
        let copy = folder.appendingPathComponent("Library").appendingPathComponent(item.fileName)
        try Data([0]).write(to: copy)
        do {
            _ = try await library.profile(item)
            XCTFail("A modified local copy must be reimported")
        } catch { XCTAssertEqual(error as? FontLibraryIssue, .changed) }
        let after = try await library.remove(item)
        XCTAssertTrue(after.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertEqual(try Data(contentsOf: source), data)
    }

    func testOnlyOneRemovableDocumentFontPayload() throws {
        let data = try fixture(Self.single)
        let record = UUID()
        let bytes = try DocumentFont.profile(data: data, fileType: "ttf", recordID: record).data
        let root = try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, options: [], format: nil) as? [String: Any])
        XCTAssertEqual(Set(root.keys), Set(["PayloadDisplayName", "PayloadIdentifier", "PayloadType",
                                             "PayloadUUID", "PayloadVersion", "PayloadContent", "PayloadRemovalDisallowed"]))
        XCTAssertEqual(root["PayloadType"] as? String, "Configuration")
        XCTAssertEqual(root["PayloadUUID"] as? String, record.uuidString)
        XCTAssertEqual(root["PayloadVersion"] as? Int, 1)
        XCTAssertEqual(root["PayloadRemovalDisallowed"] as? Bool, false)
        let payloads = try XCTUnwrap(root["PayloadContent"] as? [[String: Any]])
        XCTAssertEqual(payloads.count, 1)
        let payload = try XCTUnwrap(payloads.first)
        XCTAssertEqual(Set(payload.keys), Set(["PayloadDisplayName", "PayloadIdentifier", "PayloadType",
                                                "PayloadUUID", "PayloadVersion", "Name", "Font"]))
        XCTAssertEqual(payload["PayloadType"] as? String, "com.apple.font")
        XCTAssertEqual(payload["Font"] as? Data, data)
        XCTAssertEqual(payload["Name"] as? String, "LilaShape-Regular")
        XCTAssertNotEqual(root["PayloadIdentifier"] as? String, payload["PayloadIdentifier"] as? String)
        XCTAssertNotEqual(root["PayloadUUID"] as? String, payload["PayloadUUID"] as? String)
    }

    func testCollectionsCanPreviewButMayNotBecomeProfiles() throws {
        let collection = try fixture(Self.collection)
        let faces = try DocumentFont.faces(collection, fileType: "ttc")
        XCTAssertEqual(Set(faces.map(\.info.postScriptName)), Set(["LilaShape-Regular", "LilaAlt-Regular"]))
        for ext in ["ttc", "ttf", "otf"] {
            XCTAssertThrowsError(try DocumentFont.profile(data: collection, fileType: ext, recordID: UUID()))
        }
        XCTAssertThrowsError(try DocumentFont.profile(data: Data("not a font".utf8), fileType: "ttf", recordID: UUID()))
        XCTAssertThrowsError(try DocumentFont.profile(data: Data(repeating: 0, count: 64), fileType: "otf", recordID: UUID()))
    }

    func testBoundedFileReadRejectsDirectoriesAndSymbolicLinks() throws {
        let folder = try temporaryFolder()
        let item = folder.appendingPathComponent("item.ttf")
        let link = folder.appendingPathComponent("link.ttf")
        try Data([1, 2, 3]).write(to: item)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: item)
        XCTAssertEqual(try DocumentFont.read(item, limit: 3), Data([1, 2, 3]))
        XCTAssertThrowsError(try DocumentFont.read(item, limit: 2))
        XCTAssertThrowsError(try DocumentFont.read(link))
        XCTAssertThrowsError(try DocumentFont.read(folder))
    }

    func testLegacyIndexRoundtripAndPathConfinement() throws {
        let id = UUID()
        let folder = try temporaryFolder()
        func record(_ name: String) throws -> FontInstallRecord {
            let json: [String: Any] = ["id": id.uuidString, "fileName": name, "faces": [],
                                       "importedAt": 0, "persistentInstalled": true, "lastAttemptMessage": ""]
            return try JSONDecoder().decode(FontInstallRecord.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let old = try record(id.uuidString + "-Sample.OTF")
        XCTAssertNil(old.fingerprint)
        XCTAssertTrue(old.persistentInstalled)
        XCTAssertEqual(try DocumentFont.url(for: old, root: folder).lastPathComponent, old.fileName)
        for path in ["../a.ttf", "a.ttf", id.uuidString + "-../../a.ttf", id.uuidString + "-a\\b.otf",
                     id.uuidString + ".mobileconfig", UUID().uuidString + ".ttf"] {
            XCTAssertThrowsError(try DocumentFont.url(for: record(path), root: folder))
        }
    }

    /// Exercise the real listener with a local client. No profile is
    /// installed, and the test never opens a browser or an external host.
    @MainActor
    func testOneLocalDownloadSendsExactlyOneFontAndClosesListener() async throws {
        let profile = try DocumentFont.profile(data: fixture(Self.single), fileType: "ttf", recordID: UUID())
        var destination: URL?
        var calls = 0
        let handoff = FontProfileHandoff { url in
            calls += 1
            destination = url
            return true
        }
        defer { handoff.cancel() }
        handoff.start(profile)
        handoff.start(profile)
        let limit = ContinuousClock.now.advanced(by: .seconds(6))
        while destination == nil, handoff.active, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        let url = try XCTUnwrap(destination)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(url.host, "127.0.0.1")
        let rawPort = try XCTUnwrap(url.port.flatMap { UInt16(exactly: $0) })
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: rawPort))
        let expected = FontProfileRequest.responseHeader(bytes: profile.data.count) + profile.data
        let peer = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        let queue = DispatchQueue(label: "app.lilashift.test-font-receiver")
        defer { peer.cancel() }
        peer.start(queue: queue)
        let guardTask = Task {
            try await Task.sleep(for: .seconds(6))
            peer.cancel()
        }
        defer { guardTask.cancel() }
        // A fragmented header must not be mistaken for a malformed request.
        peer.send(content: Data("GET \(url.path) HTTP/1.1\r\n".utf8),
                  completion: .contentProcessed { _ in })
        peer.send(content: Data("Host: 127.0.0.1:\(rawPort)\r\nConnection: close\r\n\r\n".utf8),
                  completion: .contentProcessed { _ in })
        let received: Data? = await withCheckedContinuation { done in
            peer.receive(minimumIncompleteLength: expected.count, maximumLength: expected.count + 1) {
                data, _, _, error in
                done.resume(returning: error == nil ? data : nil)
            }
        }
        XCTAssertTrue(received == expected)
        let stopped = ContinuousClock.now.advanced(by: .seconds(2))
        while handoff.active, ContinuousClock.now < stopped { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(handoff.active)
        XCTAssertEqual(calls, 1)
    }

    func testBrowserHandoffOnlyAcceptsExactLocalRequest() throws {
        let request = FontProfileRequest(port: 40111)
        let link = try XCTUnwrap(request.url)
        XCTAssertEqual(link.host, "127.0.0.1")
        XCTAssertEqual(link.pathExtension, "mobileconfig")
        let head = "GET \(request.path) HTTP/1.1\r\nHost: \(request.authority)\r\n"
        XCTAssertTrue(request.accepts(Data((head + "\r\n").utf8)))
        XCTAssertTrue(request.accepts(Data((head + "Accept: */*\r\n\r\n").utf8)))
        for invalid in [head, head + "Host: localhost\r\n\r\n", head + "Origin: null\r\n\r\n",
                        head + "Content-Length: 1\r\n\r\n!", head + "\r\n" + head + "\r\n",
                        head + "X: " + String(repeating: "a", count: 8200) + "\r\n\r\n",
                        head.replacingOccurrences(of: "GET ", with: "POST ") + "\r\n",
                        head.replacingOccurrences(of: request.authority, with: "example.org") + "\r\n",
                        head.replacingOccurrences(of: request.path, with: "/file.mobileconfig") + "\r\n"] {
            XCTAssertFalse(request.accepts(Data(invalid.utf8)))
        }
        let header = String(decoding: FontProfileRequest.responseHeader(bytes: 234), as: UTF8.self)
        XCTAssertTrue(header.contains("Content-Length: 234\r\n"))
        XCTAssertTrue(header.contains("application/x-apple-aspen-config"))
        XCTAssertTrue(header.contains("no-store"))
    }

    // Original two-glyph test font: .notdef and a triangular A (54,0),
    // (300,700), (546,0) at 1000 units/em. No installed fonts or licenses
    // are read during tests. The collection includes a second family.
    private static let single = """
    AAEAAAAKAIAAAwAgT1MvMkUhRDUAAAEoAAAAYGNtYXAADACUAAABkAAAADRnbHlmGLEppwAAAcwAAAAYaGVhZCsxw5wAAACs
    AAAANmhoZWEFegHIAAAA5AAAACRobXR4Ao4AAAAAAYgAAAAGbG9jYQAMAAAAAAHEAAAABm1heHAABAAFAAABCAAAACBuYW1l
    gwoOwgAAAeQAAAFxcG9zdAAoAAAAAANYAAAAJgABAAAAAQAAfOQViF8PPPUAAwPoAAAAAOThwAAAAAAA5OHAAAA2AAACIgK8
    AAAAAwACAAAAAAAAAAEAAAMg/zgAAAJYADYANgIiAAEAAAAAAAAAAAAAAAAAAAABAAEAAAACAAMAAQAAAAAAAgAAAAAAAAAA
    AAAAAAAAAAAAAwJYAZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAA
    AEEAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACWAAAADYAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAIAAAAAQABAAB
    AAAAQf//AAAAQf///8AAAQAAAAAAAAAAAAwAAAABADYAAAIiArwAAgAAMxMTNvb2Arz9RAAAAAwAlgABAAAAAAABAAkAAAAB
    AAAAAAACAAcACQABAAAAAAADAAsAEAABAAAAAAAEABEAGwABAAAAAAAFAAwALAABAAAAAAAGABEAOAADAAEECQABABIASQAD
    AAEECQACAA4AWwADAAEECQADABYAaQADAAEECQAEACIAfwADAAEECQAFABgAoQADAAEECQAGACIAuUxpbGFTaGFwZVJlZ3Vs
    YXJMaWxhU2hhcGUtUkxpbGFTaGFwZSBSZWd1bGFyVmVyc2lvbiAxLjAwTGlsYVNoYXBlLVJlZ3VsYXIATABpAGwAYQBTAGgA
    YQBwAGUAUgBlAGcAdQBsAGEAcgBMAGkAbABhAFMAaABhAHAAZQAtAFIATABpAGwAYQBTAGgAYQBwAGUAIABSAGUAZwB1AGwA
    YQByAFYAZQByAHMAaQBvAG4AIAAxAC4AMAAwAEwAaQBsAGEAUwBoAGEAcABlAC0AUgBlAGcAdQBsAGEAcgAAAAACAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIAAAAkAAA=
    """
    private static let collection = """
    dHRjZgABAAAAAAACAAAAFAAAA5QAAQAAAAoAgAADACBPUy8yRSFENQAAAWQAAABgY21hcAAMAJQAAAHEAAAANGdseWYYsSmn
    AAAAwAAAABhoZWFkLaxLOAAAAQAAAAA2aGhlYQV6AcgAAAFAAAAAJGhtdHgCjgAAAAABOAAAAAZsb2NhAAwAAAAAAPgAAAAG
    bWF4cAAEAAUAAADYAAAAIG5hbWWDCg7CAAAB+AAAAXFwb3N0ACgAAAAAA2wAAAAmAAEANgAAAiICvAACAAAzExM29vYCvP1E
    AAEAAAACAAMAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAAAABAAAAAQAAd+8HYF8PPPUAAwPoAAAAAOThwAAAAAAA
    51xHnAA2AAACIgK8AAAAAwACAAAAAAAAAlgAAAA2AAAAAQAAAyD/OAAAAlgANgA2AiIAAQAAAAAAAAAAAAAAAAAAAAEAAwJY
    AZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAAEEAQQMg/zgAAAMg
    AMgAAAAAAAAAAAAAAAAAAAAgAAAAAAACAAAAAwAAABQAAwABAAAAFAAEACAAAAAEAAQAAQAAAEH//wAAAEH////AAAEAAAAA
    AAAADACWAAEAAAAAAAEACQAAAAEAAAAAAAIABwAJAAEAAAAAAAMACwAQAAEAAAAAAAQAEQAbAAEAAAAAAAUADAAsAAEAAAAA
    AAYAEQA4AAMAAQQJAAEAEgBJAAMAAQQJAAIADgBbAAMAAQQJAAMAFgBpAAMAAQQJAAQAIgB/AAMAAQQJAAUAGAChAAMAAQQJ
    AAYAIgC5TGlsYVNoYXBlUmVndWxhckxpbGFTaGFwZS1STGlsYVNoYXBlIFJlZ3VsYXJWZXJzaW9uIDEuMDBMaWxhU2hhcGUt
    UmVndWxhcgBMAGkAbABhAFMAaABhAHAAZQBSAGUAZwB1AGwAYQByAEwAaQBsAGEAUwBoAGEAcABlAC0AUgBMAGkAbABhAFMA
    aABhAHAAZQAgAFIAZQBnAHUAbABhAHIAVgBlAHIAcwBpAG8AbgAgADEALgAwADAATABpAGwAYQBTAGgAYQBwAGUALQBSAGUA
    ZwB1AGwAYQByAAAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAACQAAAABAAAACgCAAAMAIE9TLzJFIUQ1
    AAABZAAAAGBjbWFwAAwAlAAAAcQAAAA0Z2x5ZhixKacAAADAAAAAGGhlYWQtrEs4AAAEQAAAADZoaGVhBXoByAAAAUAAAAAk
    aG10eAKOAAAAAAE4AAAABmxvY2EADAAAAAAA+AAAAAZtYXhwAAQABQAAANgAAAAgbmFtZWrGTNgAAAR4AAABWXBvc3QAKAAA
    AAADbAAAACYAAQAAAAEAAKh2hYxfDzz1AAMD6AAAAADk4cAAAAAAAOdcR5wANgAAAiICvAAAAAMAAgAAAAAAAAAAAAwAlgAB
    AAAAAAABAAcAAAABAAAAAAACAAcABwABAAAAAAADAAkADgABAAAAAAAEAA8AFwABAAAAAAAFAAwAJgABAAAAAAAGAA8AMgAD
    AAEECQABAA4AQQADAAEECQACAA4ATwADAAEECQADABIAXQADAAEECQAEAB4AbwADAAEECQAFABgAjQADAAEECQAGAB4ApUxp
    bGFBbHRSZWd1bGFyTGlsYUFsdC1STGlsYUFsdCBSZWd1bGFyVmVyc2lvbiAxLjAwTGlsYUFsdC1SZWd1bGFyAEwAaQBsAGEA
    QQBsAHQAUgBlAGcAdQBsAGEAcgBMAGkAbABhAEEAbAB0AC0AUgBMAGkAbABhAEEAbAB0ACAAUgBlAGcAdQBsAGEAcgBWAGUA
    cgBzAGkAbwBuACAAMQAuADAAMABMAGkAbABhAEEAbAB0AC0AUgBlAGcAdQBsAGEAcgAAAA==
    """
}
