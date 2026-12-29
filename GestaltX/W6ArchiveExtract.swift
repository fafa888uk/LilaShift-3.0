// SPDX-License-Identifier: GPL-3.0-only
// Audit 1-15: extraction beyond zip — tar, tar.gz / .tgz,
// single-file .gz and .deb (ar container whose data.tar is
// extracted). Every entry passes the archive line's existing
// guards (`CustomizationFiles.relative` / `checked`): absolute
// paths, `..`, backslashes and NUL are refused, link entries
// (symlink AND hardlink) are refused outright, symlinked
// parents are refused by the checked walk, and the shared
// per-file / total size caps and an entry-count cap apply.
// Extraction lands in a fresh sibling folder and is reported
// with its file count; a failed extraction removes the partial
// folder.
import Compression
import Foundation
import SwiftUI

enum W6ArchiveKind: Equatable {
    case tar, tarGzip, gzipSingle, deb

    static func of(_ url: URL) -> W6ArchiveKind? {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".tar.gz") || name.hasSuffix(".tgz") { return .tarGzip }
        if name.hasSuffix(".tar") { return .tar }
        if name.hasSuffix(".deb") { return .deb }
        if name.hasSuffix(".gz") { return .gzipSingle }
        return nil
    }
}

enum W6ArchiveExtractError: LocalizedError {
    case unsupported
    case corrupt(String)
    case unsafeEntry

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return L("This archive type is not supported.")
        case .corrupt(let detail):
            return detail
        case .unsafeEntry:
            return L("The archive contains unsafe paths or links.")
        }
    }
}

enum W6ArchiveExtractor {
    static let maximumEntries = 4000

    struct Result: Equatable {
        let folder: URL
        let fileCount: Int
    }

    static func extract(_ url: URL) throws -> Result {
        guard let kind = W6ArchiveKind.of(url) else { throw W6ArchiveExtractError.unsupported }
        let data = try Data(contentsOf: url)
        let parent = url.deletingLastPathComponent()
        let baseName = url.deletingPathExtension().lastPathComponent.isEmpty
            ? url.lastPathComponent
            : url.deletingPathExtension().lastPathComponent
        let folderName = W6FolderImport.uniqueName(for: "\(baseName) extracted", in: parent)
        let folder = parent.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let count: Int
            switch kind {
            case .tar:
                count = try extractTar(data, into: folder)
            case .tarGzip:
                count = try extractTar(try gunzip(data), into: folder)
            case .gzipSingle:
                let inflated = try gunzip(data)
                guard inflated.count <= CustomizationFiles.maximumFile else {
                    throw CustomizationFailure("The archive is invalid or exceeds the size limit.")
                }
                // baseName is already the file name minus ".gz".
                let target = try CustomizationFiles.checked(baseName, in: folder, missing: true)
                try inflated.write(to: target)
                count = 1
            case .deb:
                count = try extractDeb(data, into: folder)
            }
            W6OperationLog.record(action: "extract", path: url.path,
                                  detail: "\(count) files -> \(folder.path)")
            return Result(folder: folder, fileCount: count)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // MARK: - tar

    struct TarEntry {
        let name: String
        let size: Int
        let type: UInt8
        let dataOffset: Int
    }

    static func parseTar(_ data: Data) throws -> [TarEntry] {
        var entries: [TarEntry] = []
        var offset = 0
        var longName: String?
        var paxPath: String?
        while offset + 512 <= data.count {
            let header = data.subdata(in: offset..<(offset + 512))
            if header.allSatisfy({ $0 == 0 }) { break }
            // Header checksum: sum of the block with the
            // checksum field counted as spaces.
            let storedChecksum = parseOctal(header, at: 148, length: 8)
            var sum = 0
            for index in 0..<512 {
                sum += (148..<156).contains(index) ? 0x20 : Int(header[index])
            }
            guard sum == storedChecksum else {
                throw W6ArchiveExtractError.corrupt(L("A tar header checksum did not match."))
            }
            let name = longName ?? paxPath ?? fixedTarString(header, at: 0, length: 100)
            let prefix = fixedTarString(header, at: 345, length: 155)
            let fullName = prefix.isEmpty ? name : "\(prefix)/\(name)"
            let size = try parseTarSize(header)
            let type = header[156]
            let dataOffset = offset + 512
            longName = nil
            paxPath = nil
            switch type {
            case 0x4C: // 'L' GNU longname: body is the next name.
                longName = String(data: data.subdata(in: dataOffset..<min(dataOffset + size, data.count)), encoding: .utf8)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            case 0x78: // 'x' pax extended header: may carry path=
                let body = String(data: data.subdata(in: dataOffset..<min(dataOffset + size, data.count)), encoding: .utf8) ?? ""
                paxPath = parsePaxPath(body)
            case 0x67: // 'g' global header: skip.
                break
            case 0x31, 0x32: // '1' hardlink, '2' symlink: refused.
                throw W6ArchiveExtractError.unsafeEntry
            default:
                entries.append(TarEntry(name: fullName, size: size, type: type, dataOffset: dataOffset))
                guard entries.count <= maximumEntries else {
                    throw CustomizationFailure("The archive is invalid or exceeds the size limit.")
                }
            }
            offset = dataOffset + ((size + 511) / 512) * 512
        }
        return entries
    }

    static func extractTar(_ data: Data, into folder: URL) throws -> Int {
        let entries = try parseTar(data)
        let fm = FileManager.default
        var total = 0
        var files = 0
        for entry in entries {
            let target = try CustomizationFiles.checked(entry.name, in: folder, missing: true)
            if entry.type == 0x35 { // '5' directory
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard entry.type == 0x30 || entry.type == 0 else { continue }
            guard entry.size <= CustomizationFiles.maximumFile else {
                throw CustomizationFailure("The archive is invalid or exceeds the size limit.")
            }
            total += entry.size
            guard total <= CustomizationFiles.maximumTotal else {
                throw CustomizationFailure("The archive is invalid or exceeds the size limit.")
            }
            guard entry.dataOffset + entry.size <= data.count else {
                throw W6ArchiveExtractError.corrupt(L("A tar entry runs past the end of the archive."))
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.subdata(in: entry.dataOffset..<(entry.dataOffset + entry.size)).write(to: target)
            files += 1
        }
        return files
    }

    private static func fixedTarString(_ header: Data, at offset: Int, length: Int) -> String {
        let slice = header.subdata(in: offset..<(offset + length))
        let bytes = slice.prefix(while: { $0 != 0 })
        return String(bytes: bytes, encoding: .utf8) ?? ""
    }

    private static func parseOctal(_ header: Data, at offset: Int, length: Int) -> Int {
        let text = fixedTarString(header, at: offset, length: length)
            .trimmingCharacters(in: .whitespaces)
        return Int(text, radix: 8) ?? 0
    }

    /// Size field: octal text, or base-256 when the high bit of
    /// the first byte is set (GNU tar for very large files).
    private static func parseTarSize(_ header: Data) throws -> Int {
        if header[124] & 0x80 != 0 {
            var value: UInt64 = UInt64(header[124] & 0x7F)
            for index in 125..<136 {
                value = (value << 8) | UInt64(header[index])
            }
            guard value <= UInt64(CustomizationFiles.maximumTotal) else {
                throw CustomizationFailure("The archive is invalid or exceeds the size limit.")
            }
            return Int(value)
        }
        return parseOctal(header, at: 124, length: 12)
    }

    private static func parsePaxPath(_ body: String) -> String? {
        // Records are "<length> <key>=<value>\n".
        var rest = Substring(body)
        while !rest.isEmpty {
            guard let space = rest.firstIndex(of: " "),
                  let length = Int(rest[..<space]), length > 0, rest.count >= length else { return nil }
            let record = rest.prefix(length)
            if record.contains(" path="), let equals = record.firstIndex(of: "=") {
                return String(record[record.index(after: equals)...]).trimmingCharacters(in: .newlines)
            }
            rest = rest.dropFirst(length)
        }
        return nil
    }

    // MARK: - gzip

    /// Strip the gzip wrapper and inflate the raw deflate
    /// stream with the Compression framework (same approach as
    /// the bundle-import line), capped while streaming.
    static func gunzip(_ data: Data) throws -> Data {
        guard data.count > 18, data[0] == 0x1F, data[1] == 0x8B, data[2] == 0x08 else {
            throw W6ArchiveExtractError.corrupt(L("The gzip header is invalid."))
        }
        let flags = data[3]
        var cursor = 10
        if flags & 0x04 != 0 {
            guard cursor + 2 <= data.count else { throw W6ArchiveExtractError.corrupt(L("The gzip header is invalid.")) }
            cursor += 2 + (Int(data[cursor]) | (Int(data[cursor + 1]) << 8))
        }
        if flags & 0x08 != 0 {
            while cursor < data.count, data[cursor] != 0 { cursor += 1 }
            cursor += 1
        }
        if flags & 0x10 != 0 {
            while cursor < data.count, data[cursor] != 0 { cursor += 1 }
            cursor += 1
        }
        if flags & 0x02 != 0 { cursor += 2 }
        guard cursor < data.count - 8 else {
            throw W6ArchiveExtractError.corrupt(L("The gzip header is invalid."))
        }
        return try inflate(Data(data[cursor..<(data.count - 8)]), algorithm: COMPRESSION_ZLIB)
    }

    static func inflate(_ data: Data, algorithm: compression_algorithm) throws -> Data {
        var output = Data()
        let chunkSize = 1 << 16
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
            dst_size: 0, src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            throw W6ArchiveExtractError.corrupt(L("The compressed stream could not be opened."))
        }
        defer { compression_stream_destroy(&stream) }
        var status = COMPRESSION_STATUS_OK
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else {
                throw W6ArchiveExtractError.corrupt(L("The compressed stream could not be opened."))
            }
            stream.src_ptr = base.assumingMemoryBound(to: UInt8.self)
            stream.src_size = data.count
            var buffer = [UInt8](repeating: 0, count: chunkSize)
            repeat {
                let produced: Int = buffer.withUnsafeMutableBufferPointer { out in
                    stream.dst_ptr = out.baseAddress!
                    stream.dst_size = chunkSize
                    status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    return chunkSize - stream.dst_size
                }
                output.append(buffer, count: produced)
                guard output.count <= CustomizationFiles.maximumTotal else {
                    throw CustomizationFailure("The archive is invalid or exceeds the size limit.")
                }
            } while status == COMPRESSION_STATUS_OK
        }
        guard status == COMPRESSION_STATUS_END else {
            throw W6ArchiveExtractError.corrupt(L("The compressed stream ended early."))
        }
        return output
    }

    // MARK: - deb (ar)

    static func extractDeb(_ data: Data, into folder: URL) throws -> Int {
        guard data.count > 8, String(bytes: data[0..<8], encoding: .ascii) == "!<arch>\n" else {
            throw W6ArchiveExtractError.corrupt(L("The deb container is not an ar archive."))
        }
        var offset = 8
        while offset + 60 <= data.count {
            let header = data.subdata(in: offset..<(offset + 60))
            let name = fixedTarString(header, at: 0, length: 16)
                .trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let size = parseOctal(header, at: 48, length: 10)
            let bodyOffset = offset + 60
            guard bodyOffset + size <= data.count else { break }
            let body = data.subdata(in: bodyOffset..<(bodyOffset + size))
            if name.hasPrefix("data.tar") {
                if name.hasSuffix(".gz") {
                    return try extractTar(try gunzip(body), into: folder)
                }
                if name.hasSuffix(".xz") || name.hasSuffix(".lzma") {
                    return try extractTar(try inflate(body, algorithm: COMPRESSION_LZMA), into: folder)
                }
                if name == "data.tar" {
                    return try extractTar(body, into: folder)
                }
                throw W6ArchiveExtractError.unsupported
            }
            offset = bodyOffset + size + (size % 2)
        }
        throw W6ArchiveExtractError.corrupt(L("The deb container has no data archive."))
    }
}

// MARK: - View

struct W6ArchiveExtractView: View {
    let url: URL

    @State private var result: W6ArchiveExtractor.Result?
    @State private var failure: String?
    @State private var working = false

    var body: some View {
        List {
            Section {
                Text(url.lastPathComponent)
                Button(L("Extract Archive")) { run() }
                    .disabled(working || result != nil)
            }
            if let result {
                Section {
                    Text(String(format: L("Extracted %d files."), result.fileCount))
                    Text(result.folder.path).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let failure {
                Section { Text(failure).foregroundStyle(.red) }
            }
        }
        .navigationTitle(L("Extract Archive"))
    }

    private func run() {
        working = true
        let target = url
        Task.detached(priority: .userInitiated) {
            do {
                let extracted = try W6ArchiveExtractor.extract(target)
                await MainActor.run { result = extracted; working = false }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { failure = message; working = false }
            }
        }
    }
}
