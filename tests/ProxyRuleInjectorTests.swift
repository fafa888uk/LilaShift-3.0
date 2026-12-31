import Foundation
import XCTest
@testable import GestaltX

/// Proxy module injection tests (P0-2): the injector's target is a
/// proxy client's AppGroup container — another app's container, so
/// it can never pass the lexical home/group path check, and the old
/// `ContainerAccess.grantAccess` gate refused every injection. The
/// source contract pins the gate's removal and the lease-held
/// write; the behavior tests run the inject/remove cycle against a
/// temp directory standing in for the group container, and pin the
/// two real checks that must survive: the module text must be
/// non-empty and the group must belong to a known proxy client.
final class ProxyRuleInjectorTests: XCTestCase {
    private func makeGroup(groupID: String = "group.com.nssurge.inc.surge-ios") throws -> (AppGroupContainer, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ProxyRuleInjectorTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let group = AppGroupContainer(id: root.path, groupID: groupID, path: root.path, clientName: "Surge")
        return (group, root)
    }

    func testInjectWritesModuleIntoExistingModuleDirectory() throws {
        let (group, root) = try makeGroup()
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = root.appendingPathComponent("Documents/Profiles/Modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)

        let written = try ProxyRuleInjector.inject(content: "#!name=test", into: group)
        XCTAssertEqual(written, modules.appendingPathComponent(ProxyRuleFormat.surgeModule.fileName))
        XCTAssertEqual(try String(contentsOf: written, encoding: .utf8), "#!name=test")
    }

    func testInjectFallsBackToDocumentsWhenNoModuleDirectoryExists() throws {
        let (group, root) = try makeGroup()
        defer { try? FileManager.default.removeItem(at: root) }

        let written = try ProxyRuleInjector.inject(content: "body", into: group)
        XCTAssertEqual(written.deletingLastPathComponent().lastPathComponent, "Documents")
        XCTAssertTrue(FileManager.default.fileExists(atPath: written.path))
    }

    func testRemoveDeletesInjectedModule() throws {
        let (group, root) = try makeGroup()
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try ProxyRuleInjector.inject(content: "body", into: group)
        XCTAssertTrue(try ProxyRuleInjector.removeInjectedModule(from: group))
        XCTAssertFalse(try ProxyRuleInjector.removeInjectedModule(from: group))
    }

    func testInjectRejectsUnknownProxyGroup() throws {
        let (group, root) = try makeGroup(groupID: "group.example.unknown")
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try ProxyRuleInjector.inject(content: "body", into: group))
    }

    func testInjectRejectsEmptyContent() throws {
        let (group, root) = try makeGroup()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try ProxyRuleInjector.inject(content: "", into: group))
    }
}

/// Source contract for the injector access path (P0-2): no lexical
/// gate anywhere in the file, and both write paths run while
/// holding the device-access lease.
final class ProxyRuleInjectorAccessContractTests: XCTestCase {
    func testInjectorHasNoLexicalGateAndWritesUnderLease() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("LilaShift/ProxyRuleInjector.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let code = text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        XCTAssertFalse(code.contains("ContainerAccess.grantAccess"),
                       "ProxyRuleInjector must not gate on the lexical path check")
        XCTAssertFalse(code.contains("ContainerAccess.releaseAccess"),
                       "ProxyRuleInjector must not pair a fake grant with a release")
        XCTAssertTrue(code.contains("GXCustomizationAccess.withLease(for:"),
                      "ProxyRuleInjector must write while holding a lease")
    }
}
