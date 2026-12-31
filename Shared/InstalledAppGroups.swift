// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A plan is derived only from this installed product, never from imported
/// signing material, a server response, a certificate name or entitlement order.
struct InstalledGroupPlan: Sendable {
    enum Peer: String, CaseIterable, Sendable {
        case share = "com.apple.share-services"
        case widget = "com.apple.widgetkit-extension"
        case tunnel = "com.apple.networkextension.packet-tunnel"
    }

    struct Grants: Sendable {
        let team: String
        let groups: Set<String>

        init(team: String, groups: [String]) {
            self.team = team
            self.groups = InstalledGroupPlan.validGroups(groups)
        }
    }

    static func validGroups(_ values: [String]) -> Set<String> {
        Set(values.filter { value in
            value.hasPrefix("group.") && value.utf8.count <= 255 &&
            !value.hasSuffix(".") && !value.contains("..") &&
            value.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || $0 == 45 || $0 == 46 || $0 == 95
            }
        })
    }

    let host: Grants
    let peers: [Peer: Grants]

    /// Rank by number of eligible peers, then stable ASCII order. A group
    /// common to all wins; an absent/broken widget never blocks a share pair.
    /// Do not change the order based on the local process or discovery order.
    func candidates(for peer: Peer, effective: [String]?, excluding excluded: String?) -> [String] {
        guard !host.team.isEmpty, let other = peers[peer], other.team == host.team else { return [] }
        var common = host.groups.intersection(other.groups)
        if let effective { common.formIntersection(Self.validGroups(effective)) }
        if let excluded { common.remove(excluded) }
        func coverage(_ id: String) -> Int {
            peers.values.filter { $0.team == host.team && $0.groups.contains(id) }.count
        }
        return common.sorted { a, b in
            let first = coverage(a), second = coverage(b)
            return first == second ? a < b : first > second
        }
    }

    struct Route: Equatable, Sendable {
        let id: String
        let url: URL
    }

    func routes(for peer: Peer, effective: [String]?, excluding excluded: String?,
                resolve: (String) -> URL?) -> [Route] {
        var seen = Set<URL>()
        return candidates(for: peer, effective: effective, excluding: excluded).compactMap { id in
            guard let url = resolve(id), url.isFileURL, seen.insert(url.standardizedFileURL).inserted
            else { return nil }
            return Route(id: id, url: url)
        }
    }
}

#if os(iOS)
/// Only signed declarations are cached. Runtime access is checked on each
/// lookup, so temporarily unavailable containers are not remembered forever.
enum InstalledAppGroups {
    typealias Peer = InstalledGroupPlan.Peer
    typealias Route = InstalledGroupPlan.Route
    private static let groupsKey = "com.apple.security.application-groups"
    private static let teamKey = "com.apple.developer.team-identifier"

    private struct Installation {
        let id: String
        let process: Peer?
        let plan: InstalledGroupPlan
        let cacheable: Bool
    }

    private static let lock = NSLock()
    private static var cached: Installation?

    static func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        cached = nil
    }

    private static var installation: Installation? {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let result = load()
        // A protected extension executable can be unreadable until unlock.
        // Keep resolved pairs available now; retry incomplete reads next time.
        if let result, result.cacheable { cached = result }
        return result
    }

    private static func grants(_ bundle: Bundle) -> InstalledGroupPlan.Grants? {
        guard let executable = bundle.executableURL,
              let bytes = try? Data(contentsOf: executable, options: .mappedIfSafe),
              let values = GXEntitlementsReader.entitlements(inMachOData: bytes) as? [String: Any],
              let team = values[teamKey] as? String, !team.isEmpty else { return nil }
        return .init(team: team, groups: values[groupsKey] as? [String] ?? [])
    }

    private static func load() -> Installation? {
        let running = Bundle.main.bundleURL.standardizedFileURL
        let isExtension = running.pathExtension == "appex"
        let root = isExtension ? running.deletingLastPathComponent().deletingLastPathComponent() : running
        guard root.pathExtension == "app", let app = Bundle(url: root),
              let hostID = app.bundleIdentifier, !hostID.isEmpty,
              let host = grants(app),
              let directory = app.builtInPlugInsURL,
              let children = try? FileManager.default.contentsOfDirectory(at: directory,
                  includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return nil }
        var found = [Peer: [Bundle]]()
        var cacheable = true
        var process: Peer?
        for url in children where url.pathExtension == "appex" {
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let bundle = Bundle(url: url),
                  let metadata = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
                  let point = metadata["NSExtensionPointIdentifier"] as? String else {
                cacheable = false
                continue
            }
            guard let peer = Peer(rawValue: point) else { continue }
            found[peer, default: []].append(bundle)
            if isExtension && url.standardizedFileURL == running { process = peer }
        }
        if isExtension && process == nil { return nil }
        var peers = [Peer: InstalledGroupPlan.Grants]()
        for (peer, matches) in found {
            // Ambiguous, foreign and unsigned extensions cannot supply routes.
            guard matches.count == 1, let bundle = matches.first,
                  bundle.bundleIdentifier?.hasPrefix(hostID + ".") == true else { continue }
            guard let other = grants(bundle) else {
                cacheable = false
                continue
            }
            guard other.team == host.team else { continue }
            peers[peer] = other
        }
        return Installation(id: hostID, process: process,
                            plan: InstalledGroupPlan(host: host, peers: peers), cacheable: cacheable)
    }

    static func routes(for peer: Peer) -> [Route] {
        guard let current = installation,
              current.process == nil || current.process == peer else { return [] }
        if let team = GXEntitlementsReader.effectiveEntitlementValue(forKey: teamKey) as? String,
           team != current.plan.host.team { return [] }
        return current.plan.routes(for: peer, effective: GXEntitlementsReader.effectiveAppGroups(),
                                   excluding: GXEntitlementsReader.liveContainerActiveAppGroup()) {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
    }

    /// Only a known pair is measurable. If a peer is missing or its
    /// signature is still unavailable, do not turn that into "0 groups".
    static func measuredContainerCount(for peer: Peer) -> Int? {
        guard let current = installation, current.process == nil,
              current.plan.peers[peer] != nil else { return nil }
        return routes(for: peer).count
    }

    static func ids(for peer: Peer) -> Set<String> {
        Set(routes(for: peer).map(\.id))
    }

    static var hostNamespace: String {
        guard let current = installation else { return "" }
        return current.plan.host.team + "." + current.id
    }

    static var shareContainers: [URL] { routes(for: .share).map(\.url) }

    static func defaults(for peer: Peer) -> [UserDefaults] {
        routes(for: peer).compactMap { UserDefaults(suiteName: $0.id) }
    }

    /// Keep existing host-owned storage compatible. For additional authorized
    /// groups isolate tunnel files, rollback and cleanup by team and host.
    static var tunnelContainers: [URL] {
        guard let current = installation else { return [] }
        let namespace = "LilaShift.VPN." + current.plan.host.team + "." + current.id
        guard !namespace.contains("/"), namespace.utf8.count <= 255 else { return [] }
        return routes(for: .tunnel).compactMap { route in
            if route.id == "group." + current.id { return route.url }
            let folder = route.url.appendingPathComponent(namespace, isDirectory: true)
            do {
                let manager = FileManager.default
                if !manager.fileExists(atPath: folder.path) {
                    do { try manager.createDirectory(at: folder, withIntermediateDirectories: false) }
                    catch { guard manager.fileExists(atPath: folder.path) else { return nil } }
                }
                let properties = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard properties.isDirectory == true, properties.isSymbolicLink == false else { return nil }
                return folder
            } catch { return nil }
        }
    }
}
#endif
