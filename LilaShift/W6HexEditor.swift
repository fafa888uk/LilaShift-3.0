// SPDX-License-Identifier: GPL-3.0-only
// W-20b: hex viewer and editor for files of any size. The file
// is read one page at a time through a FileHandle, so memory
// stays flat; edits are an offset->byte overlay, highlighted in
// the grid, and saving overwrites those ranges in place — the
// file size can never change. Save = safety-net backup first,
// then range writes, then read-back verification of every
// edited range plus a size check.
import Foundation
import SwiftUI
import Combine

final class W6HexDocument: ObservableObject {
    static let pageSize = 512

    let url: URL
    let fileSize: Int64
    @Published private(set) var pageOffset: UInt64 = 0
    @Published private(set) var pageData: Data = Data()
    @Published var edits: [UInt64: UInt8] = [:]

    init(url: URL) throws {
        self.url = url
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw W6FileInfoError(code: errno, operation: "lstat")
        }
        self.fileSize = Int64(info.st_size)
        try loadPage(offset: 0)
    }

    var pageCount: Int {
        guard fileSize > 0 else { return 1 }
        return Int((fileSize + Int64(Self.pageSize) - 1) / Int64(Self.pageSize))
    }

    var currentPage: Int { Int(pageOffset / UInt64(Self.pageSize)) }

    func loadPage(offset: UInt64) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        pageData = try handle.read(upToCount: Self.pageSize) ?? Data()
        pageOffset = offset
    }

    func goToPage(_ page: Int) {
        let clamped = min(max(page, 0), pageCount - 1)
        try? loadPage(offset: UInt64(clamped) * UInt64(Self.pageSize))
    }

    func jump(toOffset offset: UInt64) {
        let page = Int(offset / UInt64(Self.pageSize))
        goToPage(page)
    }

    /// The effective byte: an unsaved edit wins over the page.
    func byte(at absoluteOffset: UInt64) -> UInt8? {
        if let edited = edits[absoluteOffset] { return edited }
        guard absoluteOffset >= pageOffset else { return nil }
        let index = Int(absoluteOffset - pageOffset)
        guard index < pageData.count else { return nil }
        return pageData[index]
    }

    func setByte(at absoluteOffset: UInt64, value: UInt8) {
        edits[absoluteOffset] = value
    }

    func isChanged(_ absoluteOffset: UInt64) -> Bool { edits[absoluteOffset] != nil }

    /// Parse "DEADBEEF", "DE AD BE EF" or "0xDE 0xAD" into bytes.
    static func parseHexPattern(_ text: String) -> Data? {
        var cleaned = text.replacingOccurrences(of: "0x", with: "")
        cleaned = cleaned.replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else { return nil }
        var data = Data()
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            guard let byte = UInt8(cleaned[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        return data
    }

    /// Chunked scan for `pattern`, starting at `start`, wrapping
    /// once. Chunk overlap keeps matches that straddle a chunk
    /// boundary findable.
    func find(pattern: Data, from start: UInt64) -> UInt64? {
        guard !pattern.isEmpty, fileSize > 0 else { return nil }
        if let hit = scan(pattern: pattern, from: start, to: UInt64(fileSize)) { return hit }
        if start > 0, let hit = scan(pattern: pattern, from: 0, to: start) { return hit }
        return nil
    }

    private func scan(pattern: Data, from start: UInt64, to end: UInt64) -> UInt64? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let chunk = 1 << 20
        var position = start
        var carry = Data()
        while position < end {
            try? handle.seek(toOffset: position)
            let wanted = min(chunk, Int(end - position))
            guard let data = try? handle.read(upToCount: wanted), !data.isEmpty else { return nil }
            let window = carry + data
            let windowBase = position - UInt64(carry.count)
            if let range = window.range(of: pattern) {
                return windowBase + UInt64(window.distance(from: window.startIndex, to: range.lowerBound))
            }
            carry = Data(window.suffix(pattern.count - 1))
            position += UInt64(data.count)
        }
        return nil
    }

    /// Backup, overwrite the edited ranges in place, then read
    /// every range back and confirm the size is unchanged.
    func save() throws {
        guard !edits.isEmpty else { return }
        _ = try W6EditorSafety.backup(url)
        let sorted = edits.keys.sorted()
        var ranges: [(start: UInt64, bytes: Data)] = []
        for offset in sorted {
            if var last = ranges.last, last.start + UInt64(last.bytes.count) == offset {
                last.bytes.append(edits[offset]!)
                ranges[ranges.count - 1] = last
            } else {
                ranges.append((offset, Data([edits[offset]!])))
            }
        }
        for range in ranges {
            try W6EditorSafety.writeRangeInPlace(url, offset: range.start, data: range.bytes)
        }
        var info = stat()
        guard lstat(url.path, &info) == 0, Int64(info.st_size) == fileSize else {
            throw W6HexSaveError.sizeChanged
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        for range in ranges {
            try handle.seek(toOffset: range.start)
            let readback = try handle.read(upToCount: range.bytes.count) ?? Data()
            guard readback == range.bytes else { throw W6HexSaveError.readbackMismatch }
        }
        W6OperationLog.record(action: "hex-save", path: url.path,
                              detail: "\(edits.count) bytes in \(ranges.count) ranges verified")
        edits = [:]
        try loadPage(offset: pageOffset)
    }
}

enum W6HexSaveError: LocalizedError {
    case sizeChanged
    case readbackMismatch
    var errorDescription: String? {
        switch self {
        case .sizeChanged:
            return L("The file size changed during the save, so the save is reported as failed.")
        case .readbackMismatch:
            return L("The saved bytes did not read back as written, so the save is reported as failed.")
        }
    }
}

// MARK: - View

struct W6HexEditorView: View {
    let url: URL

    @StateObject private var holder: W6HexDocumentHolder
    @State private var selected: UInt64?
    @State private var byteText: String = ""
    @State private var jumpText: String = ""
    @State private var findText: String = ""
    @State private var findAsText = false
    @State private var status: String?
    @State private var failure: String?

    init(url: URL) {
        self.url = url
        _holder = StateObject(wrappedValue: W6HexDocumentHolder(url: url))
    }

    var body: some View {
        Group {
            if let document = holder.document {
                editor(document)
            } else if let error = holder.error {
                ContentUnavailableView(
                    L("Could not read this item."),
                    systemImage: "exclamationmark.triangle",
                    description: Text(error))
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("Hex Editor"))
    }

    @ViewBuilder
    private func editor(_ document: W6HexDocument) -> some View {
        VStack(spacing: 8) {
            controls(document)
            grid(document)
            if let selected, let value = document.byte(at: selected) {
                HStack {
                    Text(String(format: L("Offset %@"), String(format: "0x%llX", selected)))
                    TextField("FF", text: $byteText)
                        .frame(width: 56)
                        .autocorrectionDisabled()
                    Button(L("Apply")) {
                        if let parsed = UInt8(byteText, radix: 16) {
                            document.setByte(at: selected, value: parsed)
                        }
                    }
                    Text(String(format: "0x%02X", value)).foregroundStyle(.secondary)
                }
                .font(.callout.monospaced())
                .padding(.horizontal)
            }
            if !document.edits.isEmpty {
                Text(String(format: L("%d unsaved byte changes"), document.edits.count))
                    .font(.caption).foregroundStyle(.orange)
            }
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(L("Save")) { save(document) }
                    .disabled(document.edits.isEmpty)
            }
        }
    }

    @ViewBuilder
    private func controls(_ document: W6HexDocument) -> some View {
        VStack(spacing: 6) {
            HStack {
                Button(L("Previous Page")) { document.goToPage(document.currentPage - 1) }
                    .disabled(document.currentPage <= 0)
                Spacer()
                Text("\(document.currentPage + 1) / \(document.pageCount)")
                    .font(.caption.monospaced())
                Spacer()
                Button(L("Next Page")) { document.goToPage(document.currentPage + 1) }
                    .disabled(document.currentPage >= document.pageCount - 1)
            }
            HStack {
                TextField(L("Offset"), text: $jumpText).autocorrectionDisabled()
                Button(L("Jump")) {
                    let text = jumpText.trimmingCharacters(in: .whitespaces)
                    if let value = UInt64(text, radix: 16) ?? UInt64(text) {
                        document.jump(toOffset: value)
                    }
                }
            }
            HStack {
                TextField(L("Find"), text: $findText).autocorrectionDisabled()
                Toggle(L("Text"), isOn: $findAsText).labelsHidden()
                Button(L("Find Next")) { findNext(document) }
            }
            Text(L("The file size never changes: edits overwrite bytes in place."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .font(.callout)
    }

    @ViewBuilder
    private func grid(_ document: W6HexDocument) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows(document), id: \.self) { rowStart in
                    HStack(spacing: 4) {
                        Text(String(format: "%08llX", rowStart))
                            .foregroundStyle(.secondary)
                        ForEach(0..<16, id: \.self) { column in
                            let offset = rowStart + UInt64(column)
                            if let value = document.byte(at: offset) {
                                Text(String(format: "%02X", value))
                                    .foregroundStyle(document.isChanged(offset) ? .red : .primary)
                                    .background(selected == offset ? Color.accentColor.opacity(0.25) : Color.clear)
                                    .onTapGesture {
                                        selected = offset
                                        byteText = String(format: "%02X", value)
                                    }
                            } else {
                                Text("  ").foregroundStyle(.clear)
                            }
                        }
                        Text(asciiRow(document, rowStart: rowStart))
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.monospaced())
                }
            }
            .padding(.horizontal)
        }
    }

    private func rows(_ document: W6HexDocument) -> [UInt64] {
        let count = document.pageData.count
        guard count > 0 else { return [] }
        return stride(from: 0, to: count, by: 16).map { document.pageOffset + UInt64($0) }
    }

    private func asciiRow(_ document: W6HexDocument, rowStart: UInt64) -> String {
        var result = ""
        for column in 0..<16 {
            guard let value = document.byte(at: rowStart + UInt64(column)) else { break }
            result += (value >= 0x20 && value < 0x7F) ? String(UnicodeScalar(value)) : "."
        }
        return result
    }

    private func findNext(_ document: W6HexDocument) {
        let pattern: Data?
        if findAsText {
            pattern = findText.data(using: .utf8)
        } else {
            pattern = W6HexDocument.parseHexPattern(findText)
        }
        guard let pattern, !pattern.isEmpty else {
            failure = L("Enter a hex pattern or text to find.")
            return
        }
        let from = (selected ?? document.pageOffset) + 1
        if let hit = document.find(pattern: pattern, from: from) {
            document.jump(toOffset: hit)
            selected = hit
            failure = nil
            status = String(format: L("Offset %@"), String(format: "0x%llX", hit))
        } else {
            failure = L("Not found.")
            status = nil
        }
    }

    private func save(_ document: W6HexDocument) {
        do {
            try document.save()
            status = L("Saved.")
            failure = nil
        } catch {
            failure = error.localizedDescription
            status = nil
        }
    }
}

final class W6HexDocumentHolder: ObservableObject {
    @Published var document: W6HexDocument?
    @Published var error: String?

    init(url: URL) {
        do { document = try W6HexDocument(url: url) }
        catch { self.error = error.localizedDescription }
    }
}
