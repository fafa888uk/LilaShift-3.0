// SPDX-License-Identifier: GPL-3.0-only
// Audit 1-12: Mach-O information viewer. The parsing itself is
// the IPA audit line's existing work — `IPAAuditMachOParser`
// for architecture, linked libraries and the code-signature
// blob, `IPAAuditCSBlobParser` for the signature facts and
// entitlements. This file only adds the read-only info page
// (plus a small segment walk over the same bounds-checked
// reader, since the audit report does not keep segments) and
// registers it in the browser's Open As hub.
import Foundation
import SwiftUI

struct W6MachOSegment: Identifiable, Equatable {
    let name: String
    let vmaddr: UInt64
    let vmsize: UInt64
    let fileOffset: UInt64
    let fileSize: UInt64
    let protections: String
    var id: String { "\(name)-\(vmaddr)-\(fileOffset)" }
}

struct W6MachOSliceInfo: Identifiable {
    let report: IPAAuditMachOReport
    let segments: [W6MachOSegment]
    let signature: IPAAuditCodeSignature?
    let signatureFailure: String?
    var id: String { report.architecture + "-\(report.sliceCount)" }
}

enum W6MachOInfo {
    static func load(url: URL) throws -> [W6MachOSliceInfo] {
        let data = try Data(contentsOf: url)
        let reports = try IPAAuditMachOParser.parse(data)
        let segmentsPerSlice = segments(in: data, sliceCount: reports.count)
        return reports.enumerated().map { index, report in
            var signature: IPAAuditCodeSignature?
            var failure: String?
            if let blob = report.codeSignature {
                do { signature = try IPAAuditCSBlobParser.parse(blob) }
                catch { failure = error.localizedDescription }
            }
            return W6MachOSliceInfo(
                report: report,
                segments: index < segmentsPerSlice.count ? segmentsPerSlice[index] : [],
                signature: signature,
                signatureFailure: failure)
        }
    }

    /// Segment walk per slice (fat slices in header order, which
    /// is the parser's report order). Bounds-checked through the
    /// audit line's reader; a malformed slice yields no segments
    /// rather than failing the page.
    static func segments(in data: Data, sliceCount: Int) -> [[W6MachOSegment]] {
        let reader = IPAAuditDataReader(data: data)
        var bases: [Int] = [0]
        if let magic = reader.uint32BE(at: 0), magic == 0xcafe_babe,
           let count = reader.uint32BE(at: 4), count > 0, count <= 1024 {
            bases = (0..<Int(count)).compactMap { index in
                reader.uint32BE(at: 8 + index * 20 + 8).map(Int.init)
            }
        }
        return bases.map { segments(in: reader, base: $0) }
    }

    private static func segments(in reader: IPAAuditDataReader, base: Int) -> [W6MachOSegment] {
        guard let magic = reader.uint32LE(at: base) else { return [] }
        let is64: Bool
        switch magic {
        case 0xfeed_facf: is64 = true
        case 0xfeed_face: is64 = false
        default: return []
        }
        guard let ncmds = reader.uint32LE(at: base + 16) else { return [] }
        var cursor = base + (is64 ? 32 : 28)
        var result: [W6MachOSegment] = []
        for _ in 0..<min(Int(ncmds), 10_000) {
            guard let cmd = reader.uint32LE(at: cursor),
                  let cmdsize = reader.uint32LE(at: cursor + 4), cmdsize >= 8 else { break }
            if cmd == IPAAuditMachOParser.lcSegment64 || cmd == IPAAuditMachOParser.lcSegment {
                let name = fixedString(reader, at: cursor + 8) ?? "?"
                if cmd == IPAAuditMachOParser.lcSegment64 {
                    guard let vmaddr = reader.uint64LE(at: cursor + 24),
                          let vmsize = reader.uint64LE(at: cursor + 32),
                          let fileoff = reader.uint64LE(at: cursor + 40),
                          let filesize = reader.uint64LE(at: cursor + 48),
                          let maxprot = reader.uint32LE(at: cursor + 56),
                          let initprot = reader.uint32LE(at: cursor + 60) else { break }
                    result.append(W6MachOSegment(
                        name: name, vmaddr: vmaddr, vmsize: vmsize,
                        fileOffset: fileoff, fileSize: filesize,
                        protections: "\(protectionText(initprot))/\(protectionText(maxprot))"))
                } else {
                    guard let vmaddr = reader.uint32LE(at: cursor + 24),
                          let vmsize = reader.uint32LE(at: cursor + 28),
                          let fileoff = reader.uint32LE(at: cursor + 32),
                          let filesize = reader.uint32LE(at: cursor + 36),
                          let maxprot = reader.uint32LE(at: cursor + 40),
                          let initprot = reader.uint32LE(at: cursor + 44) else { break }
                    result.append(W6MachOSegment(
                        name: name, vmaddr: UInt64(vmaddr), vmsize: UInt64(vmsize),
                        fileOffset: UInt64(fileoff), fileSize: UInt64(filesize),
                        protections: "\(protectionText(initprot))/\(protectionText(maxprot))"))
                }
            }
            cursor += Int(cmdsize)
        }
        return result
    }

    private static func fixedString(_ reader: IPAAuditDataReader, at offset: Int) -> String? {
        var bytes: [UInt8] = []
        for index in 0..<16 {
            guard let byte = reader.uint8(at: offset + index) else { return nil }
            if byte == 0 { break }
            bytes.append(byte)
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    private static func protectionText(_ prot: UInt32) -> String {
        var text = ""
        text += (prot & 1) != 0 ? "r" : "-"
        text += (prot & 2) != 0 ? "w" : "-"
        text += (prot & 4) != 0 ? "x" : "-"
        return text
    }
}

// MARK: - View

struct W6MachOInfoView: View {
    let url: URL

    @State private var slices: [W6MachOSliceInfo]?
    @State private var failure: String?

    var body: some View {
        Group {
            if let slices {
                List {
                    ForEach(slices) { slice in
                        Section {
                            row(L("Architecture"), slice.report.architecture)
                            row(L("Type"), slice.report.isFat ? L("Fat Binary") : L("Thin Binary"))
                            row(L("Encrypted"), slice.report.isFairPlayEncrypted ? L("True") : L("False"))
                            if let signature = slice.signature {
                                row(L("Signature"), signature.isAdHoc ? L("Ad Hoc") : L("Signed"))
                                if let ident = signature.codeDirectoryIdent {
                                    row("ID", ident)
                                }
                            } else if slice.report.codeSignature == nil {
                                row(L("Signature"), L("Unsigned"))
                            } else if let signatureFailure = slice.signatureFailure {
                                row(L("Signature"), signatureFailure)
                            }
                        } header: {
                            Text(slice.report.architecture)
                        }
                        if let signature = slice.signature, !signature.mergedEntitlements.isEmpty {
                            Section {
                                ForEach(signature.mergedEntitlements, id: \.key) { entitlement in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entitlement.key).font(.caption)
                                        Text(entitlement.value).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } header: {
                                Text(L("Entitlements"))
                            }
                        }
                        if !slice.segments.isEmpty {
                            Section {
                                ForEach(slice.segments) { segment in
                                    HStack {
                                        Text(segment.name).font(.callout.monospaced())
                                        Spacer()
                                        Text("\(W6Format.bytes(Int(segment.fileSize))) · \(segment.protections)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } header: {
                                Text(L("Segments"))
                            }
                        }
                        if !slice.report.linkedDylibs.isEmpty {
                            Section {
                                ForEach(slice.report.linkedDylibs, id: \.self) { library in
                                    Text(library).font(.caption.monospaced()).lineLimit(2)
                                }
                            } header: {
                                Text(L("Linked Libraries"))
                            }
                        }
                    }
                }
            } else if let failure {
                ContentUnavailableView(
                    L("Could not read this item."),
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure))
            } else {
                ProgressView(L("Loading…"))
            }
        }
        .navigationTitle(L("Mach-O Info"))
        .task {
            let target = url
            Task.detached(priority: .userInitiated) {
                do {
                    let loaded = try W6MachOInfo.load(url: target)
                    await MainActor.run { slices = loaded }
                } catch {
                    let message = error.localizedDescription
                    await MainActor.run { failure = message }
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }
}
