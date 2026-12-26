// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// QR export payloads: the mirror image of the import pipeline.
/// The payload is always the single link text the existing import
/// classifier accepts back (a standard node URI from HubShareLink,
/// or a subscription's original https source), never a truncated
/// or re-encoded subset. Content that cannot fit a QR code is
/// reported as `.tooLong` so the surface can name the overflow and
/// offer text sharing instead of pretending the code is complete.
public enum HubQRExport {
    /// Byte-mode capacity of a version-40 QR code at error
    /// correction level M — the level CIQRCodeGenerator uses by
    /// default. Payloads are measured in UTF-8 bytes, the unit the
    /// QR byte mode actually counts.
    public static let byteCapacity = 2331

    public enum Payload: Equatable, Sendable {
        /// Link text ready to encode, guaranteed within capacity.
        case link(String)
        /// A link exists but exceeds QR capacity; carries the link
        /// itself so the surface can offer text sharing of the
        /// complete content.
        case tooLong(link: String, bytes: Int)
        /// No single link can express this item (a node whose stored
        /// form HubShareLink cannot express, or a local subscription
        /// with no remote source).
        case notExpressible
    }

    public static func payload(for node: HubNode) -> Payload {
        guard let link = HubShareLink.uri(for: node) else { return .notExpressible }
        return fit(link)
    }

    /// The subscription's original https address: exactly what the
    /// import view's remote mode accepts back.
    public static func payload(for subscription: HubSubscription) -> Payload {
        guard let source = subscription.source else { return .notExpressible }
        return fit(source.absoluteString)
    }

    /// The sub:// wrapper form of a subscription source, for surfaces
    /// that offer both spellings; capacity rules are identical.
    public static func subPayload(for subscription: HubSubscription) -> Payload {
        guard let source = subscription.source else { return .notExpressible }
        return fit(HubShareLink.subLink(for: source))
    }

    private static func fit(_ link: String) -> Payload {
        let bytes = link.utf8.count
        return bytes <= byteCapacity ? .link(link) : .tooLong(link: link, bytes: bytes)
    }
}
