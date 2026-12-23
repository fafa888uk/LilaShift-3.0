// SPDX-License-Identifier: GPL-3.0-only
// Tests for plugin injection pure logic: Mach-O dependency
// parsing, load-command insertion into header slack, the
// weak-link downgrade, dependency classification, deb
// (ar + tar / tar.gz) unpacking, the library store, and
// end-to-end injection into a synthetic .app copy.
// Real-device signing/install of an injected package is not
// exercised here and stays unverified until a device pass.
import Foundation
import XCTest
@testable import GestaltX

final class PluginInjectTests: XCTestCase {
    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PluginInjectTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Synthetic Mach-O

    /// Thin 64-bit Mach-O: __TEXT segment with one section
    /// whose data starts after `slack` zero bytes past the
    /// load commands, plus the given dylib load commands.
    private func machO(
        dependencies: [(name: String, weak: Bool)] = [],
        slack: Int = 512, encrypted: Bool = false
    ) -> Data {
        func loadCommand(_ name: String, weak: Bool) -> Data {
            let size = PluginMachO.loadCommandSize(
                installName: name, is64Bit: true)
            var command = Data(count: size)
            func put(_ offset: Int, _ value: UInt32) {
                command[offset] = UInt8(value & 0xff)
                command[offset + 1] = UInt8((value >> 8) & 0xff)
                command[offset + 2] = UInt8((value >> 16) & 0xff)
                command[offset + 3] = UInt8((value >> 24) & 0xff)
            }
            put(0, weak ? PluginMachO.lcLoadWeakDylib
                        : PluginMachO.lcLoadDylib)
            put(4, UInt32(size))
            put(8, 24)
            command.replaceSubrange(
                24..<(24 + name.utf8.count), with: Array(name.utf8))
            return command
        }
        let depCommands = dependencies.map {
            loadCommand($0.name, weak: $0.weak)
        }
        var encryption = Data()
        if encrypted {
            encryption = Data(count: 24)
            encryption[0] = 0x2c // LC_ENCRYPTION_INFO_64
            encryption[4] = 24
            encryption[16] = 1   // cryptid
        }
        let segmentSize = 72 + 80
        let commandsSize = segmentSize
            + depCommands.reduce(0) { $0 + $1.count }
            + encryption.count
        let sectionOffset = 32 + commandsSize + slack
        var segment = Data(count: segmentSize)
        func putSegment(_ offset: Int, _ value: UInt32) {
            segment[offset] = UInt8(value & 0xff)
            segment[offset + 1] = UInt8((value >> 8) & 0xff)
            segment[offset + 2] = UInt8((value >> 16) & 0xff)
            segment[offset + 3] = UInt8((value >> 24) & 0xff)
        }
        putSegment(0, PluginMachO.lcSegment64)
        putSegment(4, UInt32(segmentSize))
        segment.replaceSubrange(8..<14, with: Array("__TEXT".utf8))
        putSegment(64, 1) // nsects
        // Section64: offset field at +48 within the section.
        putSegment(72 + 48, UInt32(sectionOffset))

        var header = Data(count: 32)
        func putHeader(_ offset: Int, _ value: UInt32) {
            header[offset] = UInt8(value & 0xff)
            header[offset + 1] = UInt8((value >> 8) & 0xff)
            header[offset + 2] = UInt8((value >> 16) & 0xff)
            header[offset + 3] = UInt8((value >> 24) & 0xff)
        }
        putHeader(0, 0xFEED_FACF)
        putHeader(4, 0x0100_000c) // arm64
        putHeader(16, UInt32(1 + depCommands.count
                             + (encrypted ? 1 : 0)))
        putHeader(20, UInt32(commandsSize))

        var data = header + segment
        for command in depCommands { data += command }
        data += encryption
        data += Data(count: slack)
        data += Data(repeating: 0xaa, count: 64) // section data
        return data
    }

    func testDependencyParsingStrongAndWeak() throws {
        let data = machO(dependencies: [
            ("/usr/lib/libSystem.B.dylib", false),
            ("@rpath/libellekit.dylib", false),
            ("@rpath/Optional.dylib", true),
        ])
        let deps = try PluginMachO.dependencies(of: data, name: "x.dylib")
        XCTAssertEqual(deps.count, 3)
        XCTAssertEqual(deps[1].installName, "@rpath/libellekit.dylib")
        XCTAssertFalse(deps[1].weak)
        XCTAssertTrue(deps[2].weak)
        XCTAssertFalse(try PluginMachO.isEncrypted(data, name: "x.dylib"))
        XCTAssertTrue(try PluginMachO.isEncrypted(
            machO(encrypted: true), name: "x.dylib"))
    }

    func testAddLoadCommandIntoSlackAndIdempotent() throws {
        var data = machO(slack: 256)
        let changed = try PluginMachO.addLoadCommand(
            to: &data,
            installName: "@executable_path/Frameworks/Foo.dylib",
            weak: false, name: "App")
        XCTAssertTrue(changed)
        let deps = try PluginMachO.dependencies(of: data, name: "App")
        XCTAssertEqual(deps.map(\.installName),
                       ["@executable_path/Frameworks/Foo.dylib"])
        let again = try PluginMachO.addLoadCommand(
            to: &data,
            installName: "@executable_path/Frameworks/Foo.dylib",
            weak: false, name: "App")
        XCTAssertFalse(again)
        // Weak variant records as weak.
        var weakData = machO(slack: 256)
        try PluginMachO.addLoadCommand(
            to: &weakData,
            installName: "@executable_path/Frameworks/Bar.dylib",
            weak: true, name: "App")
        XCTAssertTrue(try PluginMachO.dependencies(
            of: weakData, name: "App").first?.weak == true)
    }

    func testAddLoadCommandWithoutSlackFails() {
        var data = machO(slack: 0)
        XCTAssertThrowsError(try PluginMachO.addLoadCommand(
            to: &data,
            installName: "@executable_path/Frameworks/Foo.dylib",
            weak: false, name: "App")) { error in
            XCTAssertEqual(error as? PluginInjectError,
                           .noHeaderSlack("App"))
        }
        // Nonzero slack is not padding we may overwrite.
        var dirty = machO(slack: 256)
        dirty[32 + 152 + 10] = 0xff
        XCTAssertThrowsError(try PluginMachO.addLoadCommand(
            to: &dirty,
            installName: "@executable_path/Frameworks/Foo.dylib",
            weak: false, name: "App"))
    }

    func testWeakenAndRewriteInstallNames() throws {
        var data = machO(dependencies: [
            ("/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
             false),
            ("@rpath/libellekit.dylib", false),
        ])
        let rewritten = try PluginMachO.rewriteInstallNames(
            in: &data,
            replacements: [
                "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate":
                    "@executable_path/Frameworks/CydiaSubstrate",
            ], name: "Foo.dylib")
        XCTAssertTrue(rewritten)
        var deps = try PluginMachO.dependencies(of: data, name: "Foo.dylib")
        XCTAssertEqual(deps[0].installName,
                       "@executable_path/Frameworks/CydiaSubstrate")
        let weakened = try PluginMachO.weakenLoadCommands(
            in: &data, installNames: ["@rpath/libellekit.dylib"],
            name: "Foo.dylib")
        XCTAssertTrue(weakened)
        deps = try PluginMachO.dependencies(of: data, name: "Foo.dylib")
        XCTAssertTrue(deps[1].weak)
        XCTAssertFalse(deps[0].weak)
    }

    func testMissingDependencyClassification() {
        let tweak = PluginRecord(
            name: "Foo.dylib", kind: .dylib, storedName: "x",
            dependencies: [
                PluginDependency(installName: "/usr/lib/libSystem.B.dylib",
                                 weak: false),
                PluginDependency(installName: "@rpath/libellekit.dylib",
                                 weak: false),
                PluginDependency(installName: "@rpath/Optional.dylib",
                                 weak: true),
            ])
        var missing = PluginDependencyCheck.missing(
            plugins: [tweak], hostProvidedNames: [])
        XCTAssertEqual(missing.map(\.installName),
                       ["@rpath/libellekit.dylib"])
        XCTAssertTrue(PluginDependencyCheck.label(for: missing[0])
            .contains("ElleKit"))
        // Provided by another selected plugin.
        let ellekit = PluginRecord(name: "libellekit.dylib", kind: .dylib,
                                   storedName: "y")
        missing = PluginDependencyCheck.missing(
            plugins: [tweak, ellekit], hostProvidedNames: [])
        XCTAssertTrue(missing.isEmpty)
        // Provided by the host app's Frameworks.
        missing = PluginDependencyCheck.missing(
            plugins: [tweak], hostProvidedNames: ["libellekit.dylib"])
        XCTAssertTrue(missing.isEmpty)
    }

    // MARK: deb fixtures

    private func tarEntry(path: String, data: Data,
                          type: UInt8 = 0x30) -> Data {
        var header = Data(count: 512)
        let pathBytes = Array(path.utf8)
        header.replaceSubrange(0..<pathBytes.count, with: pathBytes)
        let size = String(data.count, radix: 8)
        let sizeField = Array(
            (String(repeating: "0", count: 11 - size.count) + size + " ")
                .utf8)
        header.replaceSubrange(124..<(124 + sizeField.count),
                               with: sizeField)
        header[156] = type
        var entry = header + data
        let padding = (512 - data.count % 512) % 512
        entry += Data(count: padding)
        return entry
    }

    private func deb(dataTar: Data, memberName: String = "data.tar") -> Data {
        func arMember(_ name: String, _ body: Data) -> Data {
            var header = Data(count: 60)
            let nameField = Array(
                (name + "/").padding(toLength: 16, withPad: " ",
                                     startingAt: 0).utf8)
            header.replaceSubrange(0..<16, with: nameField)
            let sizeField = Array(
                String(body.count).padding(toLength: 10, withPad: " ",
                                           startingAt: 0).utf8)
            header.replaceSubrange(48..<58, with: sizeField)
            header[58] = 0x60
            header[59] = 0x0a
            var member = header + body
            if body.count % 2 == 1 { member += Data([0x0a]) }
            return member
        }
        return Data("!<arch>\n".utf8)
            + arMember("debian-binary", Data("2.0\n".utf8))
            + arMember(memberName, dataTar)
    }

    func testDebUnpackInjectableGroups() throws {
        let dylib = machO(dependencies: [
            ("@rpath/libellekit.dylib", false)])
        let tar = tarEntry(
            path: "./Library/MobileSubstrate/DynamicLibraries/Foo.dylib",
            data: dylib)
            + tarEntry(
                path: "./Library/MobileSubstrate/DynamicLibraries/Foo.plist",
                data: Data("{}".utf8))
            + tarEntry(path: "./usr/bin/ignored", data: Data("x".utf8))
            + Data(count: 1024)
        let groups = try PluginDeb.injectableGroups(
            of: deb(dataTar: tar), name: "foo.deb")
        XCTAssertEqual(groups.map(\.itemName), ["Foo.dylib"])
        XCTAssertEqual(groups.first?.files.first?.data, dylib)
    }

    func testDebRejectsTraversalAndZstd() {
        let tar = tarEntry(path: "../evil.dylib", data: Data("x".utf8))
            + Data(count: 1024)
        XCTAssertThrowsError(try PluginDeb.payloadItems(
            of: deb(dataTar: tar), name: "evil.deb"))
        XCTAssertThrowsError(try PluginDeb.injectableGroups(
            of: deb(dataTar: Data(), memberName: "data.tar.zst"),
            name: "z.deb")) { error in
            XCTAssertEqual(error as? PluginInjectError,
                           .unsupportedDebCompression("zstd"))
        }
    }

    // MARK: Store + injection end to end

    private func makeApp(in root: URL, slack: Int = 1024) throws -> URL {
        let app = root.appendingPathComponent("Host.app")
        try FileManager.default.createDirectory(
            at: app, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.host",
            "CFBundleExecutable": "Host",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
        ]
        try PropertyListSerialization.data(
            fromPropertyList: info, format: .binary, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try machO(slack: slack).write(to: app.appendingPathComponent("Host"))
        return app
    }

    func testStoreImportEnableRemoveAndResolve() throws {
        let root = try tempDirectory()
        let store = PluginLibraryStore(
            root: root.appendingPathComponent("library"))
        let source = root.appendingPathComponent("Foo.dylib")
        try machO(dependencies: [("@rpath/libellekit.dylib", false)])
            .write(to: source)
        let record = try store.importPlugin(from: source)
        XCTAssertEqual(record.kind, .dylib)
        XCTAssertEqual(record.dependencies.map(\.installName),
                       ["@rpath/libellekit.dylib"])
        XCTAssertEqual(store.load().count, 1)
        try store.setEnabled(record.id, enabled: false)
        XCTAssertEqual(store.load().first?.enabled, false)
        XCTAssertEqual(try store.resolve(ids: [record.id.uuidString]).count, 1)
        try store.remove(record.id)
        XCTAssertTrue(store.load().isEmpty)
        XCTAssertThrowsError(
            try store.resolve(ids: [record.id.uuidString]))
        // Unsupported extension and encrypted payload refused.
        let text = root.appendingPathComponent("note.txt")
        try Data("x".utf8).write(to: text)
        XCTAssertThrowsError(try store.importPlugin(from: text))
        let encrypted = root.appendingPathComponent("Enc.dylib")
        try machO(encrypted: true).write(to: encrypted)
        XCTAssertThrowsError(try store.importPlugin(from: encrypted)) {
            XCTAssertEqual($0 as? PluginInjectError,
                           .encryptedBinary("Enc.dylib"))
        }
    }

    func testInjectDylibIntoAppCopy() throws {
        let root = try tempDirectory()
        let store = PluginLibraryStore(
            root: root.appendingPathComponent("library"))
        let source = root.appendingPathComponent("Foo.dylib")
        try machO().write(to: source)
        let record = try store.importPlugin(from: source)
        let app = try makeApp(in: root)
        let outcome = try PluginInjector.inject(
            into: app, plugins: [record], storeRoot: store.root,
            weakDowngradeMissing: false)
        XCTAssertEqual(outcome.injectedNames, ["Foo.dylib"])
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: app.appendingPathComponent(
                "Frameworks/Foo.dylib").path))
        let host = try Data(contentsOf: app.appendingPathComponent("Host"))
        let deps = try PluginMachO.dependencies(of: host, name: "Host")
        XCTAssertEqual(deps.map(\.installName),
                       ["@executable_path/Frameworks/Foo.dylib"])
        // Idempotent: renewing the same copy adds nothing twice.
        _ = try PluginInjector.inject(
            into: app, plugins: [record], storeRoot: store.root,
            weakDowngradeMissing: false)
        let hostAgain = try Data(
            contentsOf: app.appendingPathComponent("Host"))
        XCTAssertEqual(try PluginMachO.dependencies(
            of: hostAgain, name: "Host").count, 1)
    }

    func testInjectMissingDependencyBlocksUnlessDowngrade() throws {
        let root = try tempDirectory()
        let store = PluginLibraryStore(
            root: root.appendingPathComponent("library"))
        let source = root.appendingPathComponent("Foo.dylib")
        try machO(dependencies: [("@rpath/libellekit.dylib", false)])
            .write(to: source)
        let record = try store.importPlugin(from: source)
        let app = try makeApp(in: root)
        XCTAssertThrowsError(try PluginInjector.inject(
            into: app, plugins: [record], storeRoot: store.root,
            weakDowngradeMissing: false)) { error in
            guard case PluginInjectError.missingDependencies(let names)
                    = error else {
                return XCTFail("expected missingDependencies, got \(error)")
            }
            XCTAssertTrue(names.first?.contains("ElleKit") == true)
        }
        let outcome = try PluginInjector.inject(
            into: app, plugins: [record], storeRoot: store.root,
            weakDowngradeMissing: true)
        XCTAssertEqual(outcome.weakenedDependencies.count, 1)
        let injected = try Data(contentsOf: app.appendingPathComponent(
            "Frameworks/Foo.dylib"))
        let deps = try PluginMachO.dependencies(
            of: injected, name: "Foo.dylib")
        XCTAssertTrue(deps.first?.weak == true)
    }

    func testInjectAppexRewritesIdentifier() throws {
        let root = try tempDirectory()
        let store = PluginLibraryStore(
            root: root.appendingPathComponent("library"))
        let appex = root.appendingPathComponent("Widget.appex")
        try FileManager.default.createDirectory(
            at: appex, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.other.app.widget",
            "CFBundleExecutable": "Widget",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
        ]
        try PropertyListSerialization.data(
            fromPropertyList: info, format: .binary, options: 0)
            .write(to: appex.appendingPathComponent("Info.plist"))
        try machO().write(to: appex.appendingPathComponent("Widget"))
        let record = try store.importPlugin(from: appex)
        XCTAssertEqual(record.kind, .appex)
        let app = try makeApp(in: root)
        let outcome = try PluginInjector.inject(
            into: app, plugins: [record], storeRoot: store.root,
            weakDowngradeMissing: false)
        XCTAssertEqual(outcome.renamedExtensions.first?.from,
                       "com.other.app.widget")
        XCTAssertEqual(outcome.renamedExtensions.first?.to,
                       "com.example.host.widget")
        let injectedInfo = try PluginInjector.bundleInfo(
            at: app.appendingPathComponent("PlugIns/Widget.appex"),
            name: "Widget.appex")
        XCTAssertEqual(injectedInfo["CFBundleIdentifier"] as? String,
                       "com.example.host.widget")
    }

    func testHomeAndCatalogWiring() {
        // The 58000062 regrouping leads the signing section
        // with the app source store; the invariant is that the
        // page sits in the signing section, not that it is first.
        XCTAssertTrue(AuroraHomeCore.sections
            .first { $0.id == "signing" }?.entryIDs
            .contains("page.pluginInject") == true)
        XCTAssertEqual(
            AuroraDestination.resolve("page.pluginInject"),
            .official(.pluginInject))
        XCTAssertNotNil(LilaFeatureRegistry.feature(id: "page.pluginInject"))
        XCTAssertTrue(LilaFeatureRegistry.search("dylib")
            .contains { $0.id == "page.pluginInject" })
    }
}
