// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum LiveFailure: Error {
    case invalid, signature, stale, incompatible, excluded, transport, unavailable, corruptState
}

enum LiveContract {
    static let maxBytes = 8 * 1024 * 1024
    static let maxAsset = 3 * 1024 * 1024
    static let minimum = OTASemanticVersion(major: 6, minor: 2, patch: 0)

    // The wire models have no catch-all dictionaries. Round-trip detects unrecognised
    // fields at every level, including an attempt to supply an explicit null.
    static func decode<T: Codable>(_ type: T.Type, _ data: Data) throws -> T {
        guard !data.isEmpty, data.count <= maxBytes else { throw LiveFailure.invalid }
        let value = try JSONDecoder().decode(type, from: data)
        let encoded = try JSONEncoder().encode(value)
        guard let input = try JSONSerialization.jsonObject(with: data) as? NSDictionary,
              input.isEqual(try JSONSerialization.jsonObject(with: encoded)) else { throw LiveFailure.invalid }
        return value
    }

    static func text(_ value: String, _ limit: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        value.utf8.count <= limit && !value.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0) || (0x202a...0x202e).contains($0.value) ||
                (0x2066...0x2069).contains($0.value)
        }
    }

    static func hex(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

struct LiveEnvelope: Codable {
    let manifest: Data
    let signature: String

    func verified(channel: OTAChannel, keys: [OTAPublicKey]) throws -> LiveManifest {
        guard manifest.count <= 8192,
              let key = keys.first(where: { $0.keyID == OTAConfig.currentKeyID }),
              OTASignatureVerifier.verify(signatureBase64: signature, data: manifest, key: key)
        else { throw LiveFailure.signature }
        let doc = try LiveContract.decode(LiveManifest.self, manifest)
        guard doc.schema == 1, doc.channel == channel, doc.product == "LilaShift.live",
              doc.keyID == key.keyID, (1...2147483647).contains(doc.sequence),
              (1...LiveContract.maxBytes).contains(doc.bytes), LiveContract.hex(doc.sha256),
              [5,10,25,50,100].contains(doc.rollout), LiveContract.text(doc.notes, 768),
              ISO8601DateFormatter().date(from: doc.publishedAt) != nil,
              let minApp = OTASemanticVersion(doc.minApp), minApp >= LiveContract.minimum,
              let maxApp = OTASemanticVersion(doc.maxApp), minApp <= maxApp,
              let minOS = OTASemanticVersion(doc.minOS), let maxOS = OTASemanticVersion(doc.maxOS),
              minOS >= OTASemanticVersion(major: 26, minor: 0, patch: 0), minOS <= maxOS
        else { throw LiveFailure.invalid }
        return doc
    }
}

struct LiveTarget: Sendable {
    let channel: OTAChannel
    let version: OTASemanticVersion
    let system: OTASemanticVersion
    let device: String
    let variant: String
    let installID: String
    let wifiOnly: Bool
}

struct LiveManifest: Codable {
    enum Action: String, Codable { case publish, pause, withdraw, rollback }
    enum Device: String, Codable { case any, phone, pad }
    enum Variant: String, Codable { case any, free, full }
    let schema, sequence, bytes, rollout: Int
    let product, keyID, sha256, notes, publishedAt: String
    let channel: OTAChannel
    let action: Action
    let minApp, maxApp, minOS, maxOS: String
    let device: Device
    let variant: Variant

    var revision: String { String(format: "R.%04d", sequence) }

    func eligible(_ target: LiveTarget) throws {
        guard channel == target.channel, let lower = OTASemanticVersion(minApp),
              let upper = OTASemanticVersion(maxApp), (lower...upper).contains(target.version),
              let floor = OTASemanticVersion(minOS), let ceiling = OTASemanticVersion(maxOS),
              (floor...ceiling).contains(target.system),
              device == .any || device.rawValue == target.device,
              variant == .any || variant.rawValue == target.variant else { throw LiveFailure.incompatible }
        guard OTARollout.isIncluded(installID: target.installID, percentage: rollout)
        else { throw LiveFailure.excluded }
    }
}

enum LivePreset: String, Codable, CaseIterable {
    case natural, soft, fast, minimal

    var label: String {
        switch self {
        case .natural: return LilaCopy.localized("原生自然", "Natural")
        case .soft: return LilaCopy.localized("柔和细腻", "Soft")
        case .fast: return LilaCopy.localized("快速响应", "Fast")
        case .minimal: return LilaCopy.localized("极简动效", "Minimal")
        }
    }
}

struct LiveStyle: Codable, Equatable {
    enum Accent: String, Codable { case lavender, lilac, iris }
    enum Canvas: String, Codable { case native, mist }
    enum Surface: String, Codable { case native, solid }
    var accent: Accent?
    var canvas: Canvas?
    var material: Surface?
    var radius, spacing, rimPercent, quickMS, pageMS: Int?
    var preset: LivePreset?

    func validate() throws {
        guard (22...30).contains(radius ?? 26), (16...20).contains(spacing ?? 18),
              (25...45).contains(rimPercent ?? 35), (120...180).contains(quickMS ?? 150),
              (240...320).contains(pageMS ?? 250) else { throw LiveFailure.invalid }
    }
}

struct LiveCopyEntry: Codable {
    enum Key: String, Codable { case libraryIntro, wallpaperIntro, walletIntro, updateIntro }
    let key: Key
    let locale, value: String
}

struct LiveResource: Codable, Identifiable {
    enum Kind: String, CaseIterable, Codable {
        case wallpaper, icon, wallet, ringtone, dialer, lock, artwork
        case network, dns, compatibility, recommendation, status, announcement, issue, tutorial

        var media: Bool { [.wallpaper,.icon,.wallet,.ringtone,.dialer,.lock,.artwork].contains(self) }
    }
    enum Format: String, Codable { case png, jpg, wav }
    let id, title, detail: String
    let kind: Kind
    let format: Format?
    let file: Data?
    let sha256: String?

    func validate() throws {
        guard id.range(of: #"^[a-z0-9][a-z0-9_-]{0,63}$"#, options: .regularExpression) != nil,
              LiveContract.text(id, 64), LiveContract.text(title, 128), LiveContract.text(detail, 1024)
        else { throw LiveFailure.invalid }
        guard kind.media else {
            guard format == nil, file == nil, sha256 == nil else { throw LiveFailure.invalid }
            return
        }
        guard let file, let format, let sha256, (44...LiveContract.maxAsset).contains(file.count),
              LiveContract.hex(sha256), OTASHA256.hexDigest(file) == sha256 else { throw LiveFailure.invalid }
        if kind == .ringtone {
            // Canonical PCM16 WAV only. No metadata chunks, playlists, external references or archives.
            guard format == .wav, Self.pcm(file) else { throw LiveFailure.invalid }
        } else {
            guard format != .wav, let image = Self.source(file, format: format),
                  Self.thumbnail(image, edge: 64) != nil else { throw LiveFailure.invalid }
        }
    }

    static func pcm(_ data: Data) -> Bool {
        guard data.count >= 46 else { return false }
        let b = Array(data.prefix(44))
        func number(_ offset: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(b[offset + $1]) << ($1 * 8) }
        }
        let channels = number(22, 2), rate = number(24, 4)
        return b[0..<4].elementsEqual("RIFF".utf8) && number(4, 4) == data.count-8 &&
            b[8..<16].elementsEqual("WAVEfmt ".utf8) && number(16, 4) == 16 &&
            number(20, 2) == 1 && (1...2).contains(channels) && (8000...48000).contains(rate) &&
            number(28, 4) == rate*channels*2 && number(32, 2) == channels*2 && number(34, 2) == 16 &&
            b[36..<40].elementsEqual("data".utf8) && number(40, 4) == data.count-44 &&
            (data.count-44) % (channels*2) == 0 && data.count-44 <= rate*channels*2*40
    }

    static func source(_ data: Data, format: Format) -> CGImageSource? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(src), type as String == (format == .png ? UTType.png : .jpeg).identifier,
              CGImageSourceGetCount(src) == 1, CGImageSourceGetStatus(src) == .statusComplete,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w*h <= 16000000 else { return nil }
        return src
    }

    static func thumbnail(_ source: CGImageSource, edge: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: edge,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

struct LiveDocument: Codable {
    let schema: Int
    let ui: LiveStyle
    let copy: [LiveCopyEntry]
    let items: [LiveResource]

    static func checked(_ data: Data, manifest: LiveManifest? = nil) throws -> LiveDocument {
        if let manifest {
            guard data.count == manifest.bytes, OTASHA256.hexDigest(data) == manifest.sha256
            else { throw LiveFailure.invalid }
        }
        let doc = try LiveContract.decode(Self.self, data)
        try doc.ui.validate()
        guard doc.schema == 1, doc.copy.count <= 36, doc.items.count <= 128,
              Set(doc.items.map(\.id)).count == doc.items.count,
              Set(doc.copy.map { $0.locale + "/" + $0.key.rawValue }).count == doc.copy.count
        else { throw LiveFailure.invalid }
        for entry in doc.copy {
            guard LilaLanguage.languages.contains(where: { $0.code == entry.locale }),
                  LiveContract.text(entry.value, 240) else { throw LiveFailure.invalid }
        }
        for item in doc.items {
            try Task.checkCancellation()
            try item.validate()
        }
        return doc
    }

    func message(_ key: LiveCopyEntry.Key) -> String? {
        copy.first { $0.key == key && $0.locale == LilaLanguage.selected }?.value
    }
}
