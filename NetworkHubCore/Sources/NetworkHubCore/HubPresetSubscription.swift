// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The free subscription LilaShift ships built in, so a fresh install
/// can connect without the user hunting for a subscription link first.
/// It behaves like any other remote subscription after seeding (same
/// refresh machinery, same quota display) with three differences: the
/// library re-seeds it when missing, its nodes get uniform display
/// names (see `displayNames(forRawNames:)`), and the app refuses to
/// delete it. The source address lives in exactly this one place.
public enum HubPresetSubscription {
    public static let name = "紫序免费订阅"
    public static let displayPrefix = "紫序免费 · "
    public static let autoRefreshHours = 24

    /// The one and only place the built-in subscription address is
    /// written down. Do not copy it into tests, docs or logs.
    public static let source = URL(string: "https://isdbh.xueshanlink.com/api/xueshanlink/68d7cf11b5ce57f9349a61a130c3addd")!

    public static func makeSubscription() -> HubSubscription {
        var subscription = HubSubscription(name: name, source: source, nodes: [])
        subscription.autoRefreshHours = autoRefreshHours
        subscription.presetProvenance = true
        return subscription
    }

    public static func isPreset(_ subscription: HubSubscription) -> Bool {
        subscription.source == source && subscription.hasPresetProvenance
    }

    /// The same identity check by address alone, for call sites that
    /// hold the URL rather than the subscription (an edit-and-refetch
    /// in flight, an import about to be filed).
    public static func isPresetSource(_ url: URL?) -> Bool {
        url == source
    }

    // MARK: - Display naming

    /// Whole-name shapes that carry account information instead of a
    /// region (remaining quota, reset countdown, expiry, update nags).
    /// They collapse to a single "信息提示" core and are numbered by
    /// the de-duplication pass like any other repeated name.
    private static let infoMarkers = ["剩余流量", "重置剩余", "套餐到期", "每日更新订阅", "请重启网络"]
    /// Marketing descriptors dropped wherever they appear.
    private static let promoTokens = ["专线"]
    private static let multiplierRegex = try! NSRegularExpression(
        pattern: "[0-9]+(?:\\.[0-9]+)?\\s*倍率")

    /// Display names for a whole node list, in order. Cleaning only
    /// ever touches the display name; connection parameters live in
    /// the node's configuration and are never rewritten. Repeated
    /// cleaned names are disambiguated with an incrementing suffix
    /// (" 02", " 03", ...). The transform is idempotent: feeding its
    /// own output back in returns the same list, so re-applying it on
    /// every refresh is stable.
    public static func displayNames(forRawNames rawNames: [String]) -> [String] {
        var used = Set<String>()
        var counts: [String: Int] = [:]
        return rawNames.map { raw in
            let base = displayPrefix + cleanedCoreName(forRawName: raw)
            var candidate = base
            if used.contains(candidate) {
                var number = (counts[base] ?? 1) + 1
                candidate = "\(base) \(numbered(number))"
                while used.contains(candidate) {
                    number += 1
                    candidate = "\(base) \(numbered(number))"
                }
                counts[base] = number
            } else {
                counts[base] = 1
            }
            used.insert(candidate)
            return candidate
        }
    }

    /// The cleaned core (without the display prefix) for one raw
    /// provider name: symbols and flag emoji removed, information and
    /// marketing text dropped, separators normalized, region and
    /// sequence information kept.
    public static func cleanedCoreName(forRawName rawName: String) -> String {
        var text = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix(displayPrefix) { text = String(text.dropFirst(displayPrefix.count)) }
        text = strippingSymbols(text)
        if infoMarkers.contains(where: { text.contains($0) }) { return "信息提示" }
        text = multiplierRegex.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        for token in promoTokens { text = text.replacingOccurrences(of: token, with: "") }
        // Country abbreviations glued to a carrier or city expand to
        // the full region name ("韩SK" is a Korean carrier prefix).
        if text.hasPrefix("韩SK") {
            text = "韩国" + String(text.dropFirst(3))
        } else if text.hasPrefix("韩"), !text.hasPrefix("韩国") {
            text = "韩国" + String(text.dropFirst())
        } else if text.hasPrefix("美"), !text.hasPrefix("美国") {
            text = "美国" + String(text.dropFirst())
        }
        for separator in ["|", "｜", "·", "•", "・", "/", "\\", "_"] {
            text = text.replacingOccurrences(of: separator, with: " ")
        }
        text = spacingCJKAndLatin(text)
        text = spacingCJKDigitHyphen(text)
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map { token -> String in
            var token = String(token)
            if token.hasPrefix("-"), token.count > 1 {
                let rest = token.dropFirst()
                if rest.allSatisfy({ $0.isNumber })
                    || (rest.first.map { $0.isASCII && $0.isLetter } ?? false) {
                    token = String(rest)
                }
            }
            return token
        }
        text = tokens.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return text.isEmpty ? "节点" : text
    }

    private static func numbered(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// Emoji and pictographs (Unicode category So, which covers the
    /// regional-indicator flags) plus the joiner/variation selectors
    /// that glue them together.
    private static func strippingSymbols(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if scalar.value == 0xFE0F || scalar.value == 0x200D { continue }
            if scalar.properties.generalCategory == .otherSymbol { continue }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
    }

    private static func isLatinLetter(_ character: Character) -> Bool {
        character.isASCII && character.isLetter
    }

    /// "香港HKT" reads as two words once a space separates the CJK and
    /// Latin runs; digits stay glued ("家宽1", "DS1").
    private static func spacingCJKAndLatin(_ text: String) -> String {
        var result: [Character] = []
        for character in text {
            if let last = result.last,
               (isCJK(last) && isLatinLetter(character)) || (isLatinLetter(last) && isCJK(character)) {
                result.append(" ")
            }
            result.append(character)
        }
        return String(result)
    }

    /// A hyphen between a CJK word and its sequence number is a word
    /// separator ("原生-1"); inside a Latin code ("SAK-1", "DC2-1")
    /// it is part of the code and stays.
    private static func spacingCJKDigitHyphen(_ text: String) -> String {
        let characters = Array(text)
        var result: [Character] = []
        for (index, character) in characters.enumerated() {
            if character == "-", index > 0, index + 1 < characters.count,
               isCJK(characters[index - 1]), characters[index + 1].isNumber {
                result.append(" ")
            } else {
                result.append(character)
            }
        }
        return String(result)
    }
}

/// Where a node came from, for the one conversion policy that is
/// deliberately scoped to a single source: Hysteria2 nodes from the
/// built-in free subscription may keep their `insecure` flag — their
/// servers use self-signed certificates and the allowance is what
/// makes the built-in subscription connect at all — while the same
/// flag on any user-supplied node stays refused. Callers determine
/// the origin from the subscription that owns the node (see
/// `HubLibrary.origin(of:)`), never from the node's name, address
/// or parameters.
public enum HubNodeOrigin: Sendable {
    case presetFreeSubscription
    case userProvided
}

public extension HubSubscription {
    /// True for the built-in free subscription (identified by its
    /// source, so an entry the user added manually with the same
    /// address counts as the same subscription).
    var isPresetFreeSubscription: Bool { HubPresetSubscription.isPreset(self) }

    /// Rewrite every node's display name with the preset naming
    /// scheme. Only `name` changes: ids, connection parameters,
    /// favourites, probe history and — via `displayName` precedence —
    /// any name the user chose themselves in `customName` all stay
    /// exactly as they were, so a refresh never overrides a manual
    /// rename.
    mutating func applyPresetDisplayNames() {
        let names = HubPresetSubscription.displayNames(forRawNames: nodes.map(\.name))
        nodes = zip(nodes, names).map { node, displayName in
            guard node.name != displayName else { return node }
            return HubNode(id: node.id, name: displayName, scheme: node.scheme, host: node.host,
                           port: node.port, format: node.format, configuration: node.configuration,
                           customName: node.customName, group: node.group, favorite: node.favorite,
                           samples: node.samples)
        }
    }
}

public extension HubLibrary {
    /// Seed the built-in free subscription when no entry carries its
    /// source yet. Existing subscriptions (and the user's current
    /// node selection, which lives outside the library) are left
    /// untouched; a subscription the user already added with the same
    /// address satisfies the seed and is kept as-is. Returns true
    /// when a new entry was inserted. Because this runs whenever the
    /// network hub opens, the preset also comes back on its own if
    /// the stored library ever loses it.
    @discardableResult
    mutating func ensurePresetFreeSubscription() -> Bool {
        guard !subscriptions.contains(where: { $0.source == HubPresetSubscription.source }) else {
            return false
        }
        subscriptions.append(HubPresetSubscription.makeSubscription())
        return true
    }

    /// One-time provenance migration for libraries written before
    /// the stamp existed (audit R2-04): the stored library only
    /// ever lives in the app's own encrypted vault, so a
    /// source-matching record in it was seeded by an older build
    /// of the app itself. Subscription import flows construct
    /// records directly and never pass through here, so an
    /// imported lookalike never gains the stamp.
    @discardableResult
    mutating func stampLegacyPresetProvenance() -> Bool {
        var changed = false
        for index in subscriptions.indices
        where subscriptions[index].source == HubPresetSubscription.source
            && subscriptions[index].presetProvenance == nil {
            subscriptions[index].presetProvenance = true
            changed = true
        }
        return changed
    }

    /// Ids of the nodes owned by the built-in free subscription.
    /// Node ids are unique across the whole library (enforced by
    /// `validated()`), so membership in this set is an exact source
    /// determination, suitable for threading into tunnel conversion.
    public var presetFreeSubscriptionNodeIDs: Set<UUID> {
        Set(subscriptions.filter(\.isPresetFreeSubscription).flatMap { $0.nodes.map(\.id) })
    }

    /// The origin of a stored node, by the subscription that owns it.
    /// A node no subscription owns counts as user-provided.
    public func origin(of node: HubNode) -> HubNodeOrigin {
        presetFreeSubscriptionNodeIDs.contains(node.id) ? .presetFreeSubscription : .userProvided
    }
}
