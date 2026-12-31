// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// How a generated tunnel configuration reaches the packet-tunnel
/// extension, end to end.
///
/// The start-options dictionary iOS hands to the extension is only
/// relied on for small payloads, so it carries at most
/// `inlineByteLimit` bytes. Larger configurations (a 20,000-rule
/// import groups into a ~389 KB domain array alone) travel through
/// the App Group container instead: the app writes the configuration
/// to a generation-specific file, atomically publishes a small
/// manifest naming that file, and passes the same manifest in the
/// start options. On-demand restarts carry no start options, so the
/// extension reads the published manifest from the container. The
/// manifest records the exact byte count, so a torn or stale file is
/// rejected instead of being started half-written, and publishing a
/// new generation never overwrites the file a previous, still
/// usable configuration points at.
public enum HubTunnelTransport {
    /// Largest configuration passed inline in start options.
    public static let inlineByteLimit = 262_144
    /// Largest generated configuration accepted at all. Custom rules
    /// are capped at 4 MiB of text and rule feeds at 4 x 128 KiB, so
    /// a legitimate generated configuration stays well under this;
    /// the cap exists so the extension never tries to parse an
    /// unbounded file from the shared container.
    public static let generatedByteLimit = 8 * 1024 * 1024
    /// Custom-rule import limits, mirrored by the rule parser.
    public static let ruleLineLimit = 20_000
    public static let ruleTextByteLimit = 4 * 1024 * 1024

    public enum Delivery: Equatable, Sendable {
        /// Fits in start options; the shared container is only a
        /// mirror for on-demand restarts.
        case inline
        /// Too large for start options; must go through the App
        /// Group container, which is available.
        case sharedFile
        /// Too large for start options and the App Group container
        /// is unavailable (entitlement mismatch in a re-signed
        /// build): this configuration cannot be started complete.
        case sharedContainerUnavailable
        /// Larger than the extension will ever accept.
        case exceedsGeneratedLimit
    }

    public static func delivery(
        configurationBytes: Int, sharedContainerAvailable: Bool
    ) -> Delivery {
        if configurationBytes > generatedByteLimit { return .exceedsGeneratedLimit }
        if configurationBytes <= inlineByteLimit { return .inline }
        return sharedContainerAvailable ? .sharedFile : .sharedContainerUnavailable
    }

    /// Whether a configuration of this size can be started complete.
    public static func isUsable(
        configurationBytes: Int, sharedContainerAvailable: Bool
    ) -> Bool {
        switch delivery(
            configurationBytes: configurationBytes,
            sharedContainerAvailable: sharedContainerAvailable
        ) {
        case .inline, .sharedFile: true
        case .sharedContainerUnavailable, .exceedsGeneratedLimit: false
        }
    }
}

/// Pointer to one generation of the shared-container configuration.
/// Encoded as JSON; small enough to ride in start options and to be
/// atomically replaced in the container.
public struct HubTunnelConfigurationManifest: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    /// File name inside the App Group container. Generation-specific
    /// so publishing never clobbers the previous usable file.
    public static func fileName(generation: String) -> String {
        "lilashift-tunnel-configuration-\(generation).json"
    }
    /// The published manifest inside the App Group container.
    public static let pointerFileName = "lilashift-tunnel-configuration-manifest.json"
    /// Pre-manifest single file, still read on upgrade so an
    /// on-demand restart after updating keeps working.
    public static let legacyFileName = "lilashift-tunnel-configuration.json"

    public var version: Int
    public var generation: String
    public var byteCount: Int

    public init(generation: String, byteCount: Int) {
        version = Self.currentVersion
        self.generation = generation
        self.byteCount = byteCount
    }

    public var fileName: String { Self.fileName(generation: generation) }

    /// A manifest is only trusted when every field is in range and
    /// the generation cannot escape the container directory.
    public var isValid: Bool {
        version == Self.currentVersion
            && (1...HubTunnelTransport.generatedByteLimit).contains(byteCount)
            && !generation.isEmpty && generation.utf8.count <= 64
            && generation.lowercased() != "manifest"
            && generation.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0)
                    || (97...122).contains($0) || $0 == 45
            }
    }

    public func encoded() -> Data? {
        guard isValid else { return nil }
        return try? JSONEncoder().encode(self)
    }

    public static func decoded(from data: Data?) -> Self? {
        guard let data, data.count <= 4_096,
              let manifest = try? JSONDecoder().decode(Self.self, from: data),
              manifest.isValid else { return nil }
        return manifest
    }

    /// Validates framing only. A publisher also compares the original bytes.
    public func accepts(_ data: Data) -> Bool {
        isValid && data.count == byteCount
    }
}

/// Measured capacity of one custom-rule set against the real
/// generated configuration, computed before an import replaces the
/// previous rules or a connection is attempted.
public struct HubRuleCapacityReport: Equatable, Sendable {
    public let ruleCount: Int
    public let rulesTextBytes: Int
    /// Size of the generated tunnel configuration. Exact when the
    /// current node/settings were used; when rule-set feeds still
    /// have to be downloaded, `feedReserveBytes` is added on top of
    /// the generated size as a worst-case allowance.
    public let generatedBytes: Int
    public let feedReserveBytes: Int
    /// True when a placeholder node stood in for an unselected one,
    /// so the real outbound may differ by a few hundred bytes.
    public let isEstimate: Bool
    public let delivery: HubTunnelTransport.Delivery

    public var isUsable: Bool {
        delivery == .inline || delivery == .sharedFile
    }
    public var needsSharedFile: Bool { delivery == .sharedFile }
}
