// SPDX-License-Identifier: GPL-3.0-only
// W10 AirCard (LilaShift 5.0.0 Wave 2) — wallet card preview,
// lock-screen passcode theme preview (.passthm), and pairing-file
// structure check.
//
// Adapted from Mak5er/AirCard-iOS 1.3.2 (MIT, Copyright (c) 2026
// Johnny Franks; see THIRD_PARTY_NOTICES.md): the card sizes and
// file names, the AID → network prefixes, the keypad geometry and
// subtext tables, the .passthm entry naming, and the pairing-file
// sources. The port is LilaShift's own Swift: image work uses the
// W9 loader and UIKit renderers, archives use ZIPFoundation, and
// pairing files are only parsed, never used.
// NOT ported, on purpose: RespringHelper (NeoSpring, no license),
// AirliftFFI (precompiled Rust), LocalDevVPN, live card discovery,
// and every write path — this feature previews and exports only.
// Applying card or passcode artwork needs the airlift path, which
// is undecided (airlift stops working on iOS 27.2 beta 3); nothing
// here writes to Wallet, the lock screen, or another app's
// container.
import CoreGraphics
import Foundation
import UIKit
import ZIPFoundation

enum W10AirCard {
    // MARK: - Errors

    enum Failure: Error, Equatable {
        case unreadable
        case tooLarge
        case renderFailed
        case invalidTheme(String)
        case invalidPairingFile(String)
    }

    // MARK: - Wallet card network (AirCard WalletScanParser)

    /// The payment network of a card, detected from its applet
    /// AID prefix (AirCard-iOS `WalletScanParser.PaymentNetwork`).
    /// The AID is typed or pasted by the user: without the airlift
    /// path there is no live card discovery, so no AID is ever
    /// read from Wallet by this app.
    enum WalletCardNetwork: String, CaseIterable, Sendable {
        case visa = "Visa"
        case mastercard = "Mastercard"
        case amex = "American Express"
        case unionPay = "UnionPay"
        case discover = "Discover"
        case jcb = "JCB"
        case unknown = "Unknown"

        var displayName: String { rawValue }

        static func fromAID(_ aid: String) -> WalletCardNetwork {
            let upper = aid.uppercased()
            if upper.hasPrefix("A000000003") { return .visa }
            if upper.hasPrefix("A000000004") { return .mastercard }
            if upper.hasPrefix("A000000025") { return .amex }
            if upper.hasPrefix("A000000333") { return .unionPay }
            if upper.hasPrefix("A000000152") { return .discover }
            if upper.hasPrefix("A000000065") { return .jcb }
            return .unknown
        }
    }

    /// Normalizes a card identifier (AirCard `CardItem.cleanCardId`):
    /// strips paths, quotes and `.pkpass` / `.cache` / `.pkcache`
    /// extensions, and rejects UUIDs and short strings. `nil` means
    /// the value is not a usable card identifier.
    static func cleanCardID(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "'\",()<>;[]{}"))
        if value.contains("/") {
            value = (value as NSString).lastPathComponent
        }
        for ext in [".pkpass", ".cache", ".pkcache"] where value.hasSuffix(ext) {
            value = String(value.dropLast(ext.count))
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "'\",()<>;[]{}. "))
        guard value.count >= 20, value.count <= 64, !value.contains("/") else { return nil }
        if value.count == 36, value.filter({ $0 == "-" }).count == 4 { return nil }
        return value
    }

    /// A card nickname is shown on the preview only. It must be
    /// non-empty after trimming and at most 40 characters.
    static func isValidNickname(_ nickname: String) -> Bool {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 40
    }

    // MARK: - Wallet card artwork (AirCard ImageEngine)

    /// The two Passbook cache sizes: `cardBackgroundCombined@3x.png`
    /// is 1536×969 and `@2x.png` is 1024×646.
    enum CardScale: CaseIterable, Sendable {
        case threeX
        case twoX

        var size: CGSize {
            switch self {
            case .threeX: return CGSize(width: 1536, height: 969)
            case .twoX: return CGSize(width: 1024, height: 646)
            }
        }

        var fileName: String {
            switch self {
            case .threeX: return "cardBackgroundCombined@3x.png"
            case .twoX: return "cardBackgroundCombined@2x.png"
            }
        }
    }

    /// Renders `image` cover-fit into the card size for `scale`
    /// (the image fills the frame; the overflow is cropped).
    static func renderCardArtwork(_ image: UIImage, scale: CardScale) -> UIImage {
        let target = scale.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            let fill = max(target.width / image.size.width, target.height / image.size.height)
            let drawSize = CGSize(width: image.size.width * fill, height: image.size.height * fill)
            let origin = CGPoint(x: (target.width - drawSize.width) / 2,
                                 y: (target.height - drawSize.height) / 2)
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }

    /// The transit-card PDF variant (AirCard
    /// `prepareAllCardSkins`): the same artwork drawn into a
    /// 1536×969 PDF page, for Suica and other transit passes.
    static func cardPDF(_ image: UIImage) -> Data {
        let rect = CGRect(origin: .zero, size: CardScale.threeX.size)
        return UIGraphicsPDFRenderer(bounds: rect).pdfData { context in
            context.beginPage()
            image.draw(in: rect)
        }
    }

    /// Builds the wallet-skin export ZIP: the @3x and @2x card
    /// faces, the transit PDF, the untouched source image as
    /// `original.png` (the original-artwork backup), and a
    /// `card.json` summary. The ZIP only carries artwork out of
    /// the app; it never writes to Wallet.
    static func exportWalletSkin(
        source: UIImage, original: Data, nickname: String?, network: WalletCardNetwork
    ) throws -> Data {
        let threeX = renderCardArtwork(source, scale: .threeX)
        let twoX = renderCardArtwork(source, scale: .twoX)
        guard let threeXData = threeX.pngData(), let twoXData = twoX.pngData() else {
            throw Failure.renderFailed
        }
        let summary: [String: Any] = [
            "format": "lilashift-wallet-skin",
            "version": 1,
            "nickname": nickname ?? "",
            "network": network.displayName,
            "sizes": [
                CardScale.threeX.fileName: "1536x969",
                CardScale.twoX.fileName: "1024x646",
            ],
            "note": "Preview only. LilaShift does not write to Wallet; applying needs a tool that can write the Passbook cache.",
        ]
        let summaryData = try JSONSerialization.data(
            withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
        return try zipData(entries: [
            (CardScale.threeX.fileName, threeXData),
            (CardScale.twoX.fileName, twoXData),
            ("cardBackgroundCombined.pdf", cardPDF(source)),
            ("original.png", original),
            ("card.json", summaryData),
        ])
    }

    // MARK: - Passcode keypad (AirCard KeypadLayout / KeypadLocales)

    /// The slice mode: one image spanning all ten keys, or one
    /// circular cutout per key (AirCard `SliceMode`).
    enum PasscodeSliceMode: String, CaseIterable, Sendable {
        case poster
        case individual
    }

    /// The number-label language target (AirCard
    /// `PasscodeLanguageTarget`): the language whose subtext the
    /// exported theme carries. `all` is accepted on import only;
    /// export writes the selected language plus the `other`
    /// fallback, so an export stays bounded.
    enum PasscodeLanguage: String, CaseIterable, Sendable {
        case all, uk, ru, en, other, es, de, fr, pl, it, pt, tr, ja, ko, zh, ar, he

        var code: String { rawValue }

        var displayName: String {
            switch self {
            case .all: return "All Languages"
            case .uk: return "Ukrainian"
            case .ru: return "Russian"
            case .en: return "English"
            case .other: return "Other"
            case .es: return "Spanish"
            case .de: return "German"
            case .fr: return "French"
            case .pl: return "Polish"
            case .it: return "Italian"
            case .pt: return "Portuguese"
            case .tr: return "Turkish"
            case .ja: return "Japanese"
            case .ko: return "Korean"
            case .zh: return "Chinese"
            case .ar: return "Arabic"
            case .he: return "Hebrew"
            }
        }
    }

    /// One lock-screen key: its digit, its Latin subtext, and its
    /// grid position (AirCard `KeypadLayout.allButtons`). Ten keys:
    /// 1–9 in rows 0–2, 0 in row 3, column 1.
    struct KeypadButton: Equatable, Sendable {
        let digit: String
        let letters: String
        let row: Int
        let col: Int
    }

    enum KeypadLayout {
        static let posterWidth: CGFloat = 915.0
        static let posterHeight: CGFloat = 1148.0
        static let cellWidth: CGFloat = 305.0
        static let cellHeight: CGFloat = 287.0
        static let circleTile: CGFloat = 225.0

        static let allButtons: [KeypadButton] = [
            KeypadButton(digit: "1", letters: "", row: 0, col: 0),
            KeypadButton(digit: "2", letters: "A B C", row: 0, col: 1),
            KeypadButton(digit: "3", letters: "D E F", row: 0, col: 2),
            KeypadButton(digit: "4", letters: "G H I", row: 1, col: 0),
            KeypadButton(digit: "5", letters: "J K L", row: 1, col: 1),
            KeypadButton(digit: "6", letters: "M N O", row: 1, col: 2),
            KeypadButton(digit: "7", letters: "P Q R S", row: 2, col: 0),
            KeypadButton(digit: "8", letters: "T U V", row: 2, col: 1),
            KeypadButton(digit: "9", letters: "W X Y Z", row: 2, col: 2),
            KeypadButton(digit: "0", letters: "+", row: 3, col: 1),
        ]

        static let latinSubtexts: [String: String] = [
            "0": "+", "1": "", "2": "A B C", "3": "D E F",
            "4": "G H I", "5": "J K L", "6": "M N O",
            "7": "P Q R S", "8": "T U V", "9": "W X Y Z",
        ]

        static let cyrillicRU: [String: String] = [
            "2": "А Б В Г", "3": "Д Е Ж З", "4": "И Й К Л",
            "5": "М Н О П", "6": "Р С Т У", "7": "Ф Х Ц Ч",
            "8": "Ш Щ Ъ Ы", "9": "Ь Э Ю Я",
        ]

        static let cyrillicUK: [String: String] = [
            "2": "А Б В Г", "3": "Д Е Ж З", "4": "І Ї Й К",
            "5": "Л М Н О", "6": "П Р С Т", "7": "У Ф Х Ц",
            "8": "Ч Ш Щ Ь", "9": "Ю Я",
        ]

        /// The number subtext for one key in one language: the
        /// Cyrillic tables for `ru` / `uk`, Latin otherwise.
        static func subtext(for digit: String, language: PasscodeLanguage) -> String {
            switch language {
            case .ru: return cyrillicRU[digit] ?? latinSubtexts[digit] ?? ""
            case .uk: return cyrillicUK[digit] ?? latinSubtexts[digit] ?? ""
            default: return latinSubtexts[digit] ?? ""
            }
        }
    }

    /// Slices a poster image into per-key tiles (AirCard
    /// `ImageEngine.slicePoster`): poster tiles are 305×287 cells
    /// (the 0 key spans the full 915 width); circle tiles are
    /// 225×225 cutouts centred on each key. Zoom is clamped to
    /// 0.2–5.0 and the pan offset is scaled ×3, as upstream.
    static func slicePoster(
        _ image: UIImage, zoom: CGFloat = 1.0, offset: CGPoint = .zero, circles: Bool = false
    ) -> [String: UIImage] {
        let normalized = normalize(image, maxDimension: 2048)
        let imgW = normalized.size.width
        let imgH = normalized.size.height
        guard imgW > 0, imgH > 0 else { return [:] }
        let gridW = KeypadLayout.posterWidth
        let gridH = KeypadLayout.posterHeight
        let colW = KeypadLayout.cellWidth
        let rowH = KeypadLayout.cellHeight
        let imgAspect = imgW / imgH
        let gridAspect = gridW / gridH
        let safeZoom = max(0.2, min(5.0, zoom))
        let scaledW: CGFloat
        let scaledH: CGFloat
        if imgAspect > gridAspect {
            scaledH = gridH * safeZoom
            scaledW = scaledH * imgAspect
        } else {
            scaledW = gridW * safeZoom
            scaledH = scaledW / imgAspect
        }
        let imageX = (gridW - scaledW) / 2.0 + offset.x * 3.0
        let imageY = (gridH - scaledH) / 2.0 + offset.y * 3.0
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        var results: [String: UIImage] = [:]
        for button in KeypadLayout.allButtons {
            if circles {
                let d = KeypadLayout.circleTile
                let cellX = CGFloat(button.col) * colW
                let cellY = CGFloat(button.row) * rowH
                let originX = cellX + colW / 2.0 - d / 2.0
                let originY = cellY + rowH / 2.0 - d / 2.0
                let tile = UIGraphicsImageRenderer(size: CGSize(width: d, height: d), format: format).image { _ in
                    UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: d, height: d)).addClip()
                    normalized.draw(in: CGRect(x: imageX - originX, y: imageY - originY,
                                               width: scaledW, height: scaledH))
                }
                results[button.digit] = tile
            } else {
                let isZero = button.digit == "0"
                let tileW: CGFloat = isZero ? gridW : colW
                let cellX: CGFloat = isZero ? 0.0 : CGFloat(button.col) * colW
                let cellY = CGFloat(button.row) * rowH
                let tile = UIGraphicsImageRenderer(
                    size: CGSize(width: tileW, height: rowH), format: format).image { _ in
                    normalized.draw(in: CGRect(x: imageX - cellX, y: imageY - cellY,
                                               width: scaledW, height: scaledH))
                }
                results[button.digit] = tile
            }
        }
        return results
    }

    /// Composes sliced tiles into one 915×1148 keypad preview:
    /// poster tiles at their cells (0 spans the full width),
    /// circle tiles centred in their cells.
    static func previewKeypad(tiles: [String: UIImage], circles: Bool) -> UIImage? {
        guard !tiles.isEmpty else { return nil }
        let size = CGSize(width: KeypadLayout.posterWidth, height: KeypadLayout.posterHeight)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            for button in KeypadLayout.allButtons {
                guard let tile = tiles[button.digit] else { continue }
                if circles {
                    let d = KeypadLayout.circleTile
                    let origin = CGPoint(
                        x: CGFloat(button.col) * KeypadLayout.cellWidth
                            + (KeypadLayout.cellWidth - d) / 2,
                        y: CGFloat(button.row) * KeypadLayout.cellHeight
                            + (KeypadLayout.cellHeight - d) / 2)
                    tile.draw(in: CGRect(origin: origin, size: CGSize(width: d, height: d)))
                } else {
                    let isZero = button.digit == "0"
                    let origin = CGPoint(
                        x: isZero ? 0 : CGFloat(button.col) * KeypadLayout.cellWidth,
                        y: CGFloat(button.row) * KeypadLayout.cellHeight)
                    let drawSize = CGSize(
                        width: isZero ? KeypadLayout.posterWidth : KeypadLayout.cellWidth,
                        height: KeypadLayout.cellHeight)
                    tile.draw(in: CGRect(origin: origin, size: drawSize))
                }
            }
        }
    }

    /// Downsamples a large image so slicing never loads a full
    /// 48MP bitmap (AirCard `ImageEngine.normalizeAndDownsample`).
    static func normalize(_ image: UIImage, maxDimension: CGFloat = 2048) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(1.0, maxDimension / max(size.width, size.height))
        guard scale < 1.0 else { return image }
        let target = CGSize(width: max(1, floor(size.width * scale)),
                            height: max(1, floor(size.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    // MARK: - .passthm themes (AirCard PasscodeThemePackager/Reader)

    /// One imported theme: the key images by digit, how many
    /// files the archive held, and which languages and
    /// TelephonyUI versions its entries named.
    struct PasscodeThemeImport: Equatable, Sendable {
        let keys: [String: Data]
        let fileCount: Int
        let languages: Set<String>
        let versions: Set<String>
    }

    /// The largest theme archive accepted on import.
    static let maximumThemeFile = 100 * 1024 * 1024

    /// Builds a `.passthm` ZIP from sliced key PNGs, using the
    /// upstream entry naming: `<version>/<lang>-<digit>-<subtext>--white[-bold].png`,
    /// plus the empty `<version>/_big` marker. Only the selected
    /// language (plus the `other` fallback) and the selected
    /// TelephonyUI version are written — AirCard's default writes
    /// every language and version, which is thousands of copies
    /// of the same ten images; the entries written here are a
    /// subset with identical names, so an AirCard import reads
    /// them the same way.
    static func buildPassthm(
        keys: [String: Data], language: PasscodeLanguage,
        telephonyVersion: String = "TelephonyUI-10"
    ) throws -> Data {
        let version = telephonyVersion.isEmpty ? "TelephonyUI-10" : telephonyVersion
        var languages = [language.code]
        if language.code != "other" { languages.append("other") }
        let boldSuffixes = ["", "-bold"]
        var entries: [(name: String, data: Data)] = [(version + "/_big", Data())]
        for (digit, data) in keys.sorted(by: { $0.key < $1.key }) {
            guard DialerSkin.isValidPNGData(data) else { continue }
            let latin = KeypadLayout.latinSubtexts[digit] ?? ""
            let latinFlat = latin.replacingOccurrences(of: " ", with: "")
            for lang in languages {
                var subtexts = [""]
                if !latin.isEmpty {
                    subtexts.append(latin)
                    if latinFlat != latin { subtexts.append(latinFlat) }
                }
                if lang == "ru", let ru = KeypadLayout.cyrillicRU[digit] { subtexts.append(ru) }
                if lang == "uk", let uk = KeypadLayout.cyrillicUK[digit] { subtexts.append(uk) }
                for subtext in subtexts {
                    for bold in boldSuffixes {
                        let name: String
                        if subtext.isEmpty {
                            name = "\(version)/\(lang)-\(digit)---white\(bold).png"
                        } else {
                            name = "\(version)/\(lang)-\(digit)-\(subtext)--white\(bold).png"
                        }
                        entries.append((name, data))
                    }
                }
            }
        }
        return try zipData(entries: entries)
    }

    /// Reads a `.passthm` archive into key images by digit
    /// (AirCard `PasscodeThemeReader.inspect`, reimplemented over
    /// ZIPFoundation instead of the Rust extractor). Entry paths
    /// are checked before extraction, with the same traversal
    /// guard as `DialerSkin.importTheme`. A digit is taken from
    /// the file name; the first image found for a digit wins.
    /// Returns `nil` content as an error, never an empty theme.
    static func inspectPassthm(at url: URL) throws -> PasscodeThemeImport {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maximumThemeFile else { throw Failure.tooLarge }
        guard let archive = try? Archive(url: url, accessMode: .read) else {
            throw Failure.invalidTheme("Could not read the theme archive.")
        }
        let tempURL = fm.temporaryDirectory
            .appendingPathComponent("ImportedPassthm_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempURL) }
        let destPrefix = tempURL.standardizedFileURL.path.hasSuffix("/")
            ? tempURL.standardizedFileURL.path : tempURL.standardizedFileURL.path + "/"
        for entry in archive {
            let entryPath = entry.path
            if entryPath.hasPrefix("/")
                || entryPath.split(separator: "/").contains("..")
                || entryPath.split(separator: "\\").contains("..") {
                throw Failure.invalidTheme(
                    "Theme archive contains an illegal path entry (\(entryPath)); import refused.")
            }
            let resolved = tempURL.standardizedFileURL
                .appendingPathComponent(entryPath).standardizedFileURL.path
            if resolved != tempURL.standardizedFileURL.path && !resolved.hasPrefix(destPrefix) {
                throw Failure.invalidTheme(
                    "Theme archive entry escapes the extraction directory (\(entryPath)); import refused.")
            }
        }
        do {
            try fm.createDirectory(at: tempURL, withIntermediateDirectories: true)
            try fm.unzipItem(at: url, to: tempURL)
        } catch {
            throw Failure.invalidTheme("Could not read the theme archive.")
        }
        var keys: [String: Data] = [:]
        var fileCount = 0
        var languages: Set<String> = []
        var versions: Set<String> = []
        for relative in fm.subpaths(atPath: tempURL.path) ?? [] {
            guard !relative.hasPrefix("."), !relative.contains("__MACOSX") else { continue }
            let lower = relative.lowercased()
            guard lower.hasSuffix(".png") || lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") else { continue }
            fileCount += 1
            let fileURL = tempURL.appendingPathComponent(relative)
            guard let data = try? Data(contentsOf: fileURL), isImageData(data, lower: lower) else { continue }
            let fileName = (relative as NSString).lastPathComponent
            if let digit = extractDigit(from: fileName), keys[digit] == nil {
                keys[digit] = data
            }
            let first = relative.split(separator: "/").first.map(String.init) ?? ""
            if first.hasPrefix("TelephonyUI-") { versions.insert(first) }
            let lang = fileName.split(separator: "-").first.map(String.init) ?? ""
            if PasscodeLanguage.allCases.map(\.code).contains(lang) { languages.insert(lang) }
        }
        guard !keys.isEmpty else {
            throw Failure.invalidTheme("The archive was extracted, but no keypad files were found.")
        }
        return PasscodeThemeImport(keys: keys, fileCount: fileCount, languages: languages, versions: versions)
    }

    /// The digit a theme file name belongs to (AirCard
    /// `PasscodeThemeReader.extractDigit`): the `--white` / `-white`
    /// / `@3x` / `@2x` suffixes are stripped, then the first digit
    /// after an optional language prefix wins, with a plain
    /// first-digit scan as fallback.
    static func extractDigit(from filename: String) -> String? {
        let stem = (filename as NSString).deletingPathExtension
        let cleaned = stem
            .replacingOccurrences(of: "--white", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-white", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "@3x", with: "")
            .replacingOccurrences(of: "@2x", with: "")
        if let regex = try? NSRegularExpression(
            pattern: #"(?:^[a-zA-Z]+-)?([0-9*#])"#, options: .caseInsensitive) {
            let nsString = cleaned as NSString
            if let match = regex.firstMatch(
                in: cleaned, range: NSRange(location: 0, length: nsString.length)),
                match.numberOfRanges > 1 {
                let range = match.range(at: 1)
                if range.location != NSNotFound {
                    let digit = nsString.substring(with: range)
                    if "0123456789".contains(digit) { return digit }
                }
            }
        }
        for character in cleaned where "0123456789".contains(character) {
            return String(character)
        }
        return nil
    }

    private static func isImageData(_ data: Data, lower: String) -> Bool {
        if lower.hasSuffix(".png") { return DialerSkin.isValidPNGData(data) }
        return UIImage(data: data) != nil
    }

    /// Writes in-memory entries into a ZIP file and returns its
    /// bytes (ZIPFoundation 0.9.20 has no `addEntry(with:data:)`
    /// overload; in-memory data goes through the provider
    /// overload, as in `AppArchiveEngine`).
    static func zipData(entries: [(name: String, data: Data)]) throws -> Data {
        let fm = FileManager.default
        let url = fm.temporaryDirectory
            .appendingPathComponent("W10AirCard-\(UUID().uuidString).zip")
        do {
            let archive = try Archive(url: url, accessMode: .create)
            for entry in entries {
                let data = entry.data
                try archive.addEntry(with: entry.name, type: .file,
                                     uncompressedSize: Int64(data.count),
                                     compressionMethod: .deflate) { position, size in
                    let start = Int(position)
                    let end = min(start + size, data.count)
                    guard start < end else { return Data() }
                    return data.subdata(in: start..<end)
                }
            }
        } catch {
            try? fm.removeItem(at: url)
            throw error
        }
        defer { try? fm.removeItem(at: url) }
        return try Data(contentsOf: url)
    }

    // MARK: - Pairing files (structure check only)

    /// What a pairing-file structure check found. This is a
    /// local plist parse only: it never proves the file works —
    /// only a lockdownd session can prove that, and this app
    /// cannot open one. The file is never sent anywhere.
    struct PairingFileReport: Equatable, Sendable {
        let fileName: String
        let hostID: String?
        let systemBUID: String?
        let hasEscrowBag: Bool
        let missingKeys: [String]

        var isStructurallyValid: Bool { missingKeys.isEmpty }
    }

    /// The keys a lockdown pairing record must carry. The values
    /// are the standard `libimobiledevice` record keys; only
    /// their presence and shape are checked here.
    static let pairingRequiredKeys = [
        "HostCertificate", "HostPrivateKey", "DeviceCertificate", "SystemBUID",
    ]
    static let pairingExtensions = ["mobiledevicepairing", "plist", "mobilepair"]
    static let maximumPairingFile = 1024 * 1024

    /// Validates the structure of a pairing file
    /// (`.mobiledevicepairing` / `.plist` / `.mobilepair`): it
    /// must parse as a plist dictionary and carry every required
    /// key with a non-empty value. Throws on a wrong extension,
    /// an oversize file, or an unparsable plist.
    static func validatePairingFile(at url: URL) throws -> PairingFileReport {
        let ext = url.pathExtension.lowercased()
        guard pairingExtensions.contains(ext) else {
            throw Failure.invalidPairingFile("Pairing files end in .mobiledevicepairing, .plist or .mobilepair.")
        }
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size <= maximumPairingFile else { throw Failure.tooLarge }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw Failure.unreadable
        }
        let plist: Any
        do {
            var format = PropertyListSerialization.PropertyListFormat.xml
            plist = try PropertyListSerialization.propertyList(
                from: data, options: [], format: &format)
        } catch {
            throw Failure.invalidPairingFile("The file could not be read as a pairing plist.")
        }
        guard let record = plist as? [String: Any] else {
            throw Failure.invalidPairingFile("The file is not a pairing record dictionary.")
        }
        var missing: [String] = []
        for key in pairingRequiredKeys {
            switch key {
            case "SystemBUID":
                if (record[key] as? String)?.isEmpty ?? true { missing.append(key) }
            default:
                if (record[key] as? Data)?.isEmpty ?? true { missing.append(key) }
            }
        }
        let hostID = (record["HostID"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let systemBUID = (record["SystemBUID"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let hasEscrowBag = (record["EscrowBag"] as? Data)?.isEmpty == false
        return PairingFileReport(
            fileName: url.lastPathComponent, hostID: hostID, systemBUID: systemBUID,
            hasEscrowBag: hasEscrowBag, missingKeys: missing)
    }
}
