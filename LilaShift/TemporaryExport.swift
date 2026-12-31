// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct TemporaryExport: Identifiable, Sendable {
    let id: UUID
    let url: URL
    private let directory: URL

    init(data: Data, name: String, root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("GestaltXExports", isDirectory: true)) throws {
        id = UUID()
        directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        url = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            TempSpaceRegistry.register(directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Copies an existing file (e.g. a generated ZIP) into the
    /// export directory, so it can be shared without loading it
    /// into memory. The source file is left untouched.
    init(copying source: URL, name: String, root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("GestaltXExports", isDirectory: true)) throws {
        id = UUID()
        directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        url = directory.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: url)
            TempSpaceRegistry.register(directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func cleanUp() {
        TempSpaceRegistry.unregister(directory)
        // The immutable directory belongs to this one export. Never remove the
        // shared root, another export, or a destination chosen in the activity.
        try? FileManager.default.removeItem(at: directory)
    }
}
