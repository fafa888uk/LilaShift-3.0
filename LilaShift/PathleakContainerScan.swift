// SPDX-License-Identifier: GPL-3.0-only
//
//  PathleakContainerScan.swift
//  pathleak 兜底扫描 (1-17): when the LaunchServices graph
//  cannot name containers, fall back to brute-force inode
//  enumeration (fsgetpath) to find app / extension / system
//  service containers, merge the two sources, and label every
//  row with where it came from.
//
//  Mechanism reference: Regitela by ichitaso (GPL-3.0,
//  https://github.com/ichitaso/Regitela), whose
//  ContainerBrowser uses Taj C (forcequit)'s pathleak —
//  enumerate inodes via fsgetpath up to a baseline inode and
//  keep a parent's direct children — with results cached for
//  the rest of the session. The enumeration itself lives in
//  `GXCustomizationAccess.pathleakChildPaths(ofParent:)`; this
//  file is the merge, identity and presentation layer, written
//  for LilaShift. No upstream code is copied.
//
//  Honesty rules: the fallback only ever ADDS rows the graph
//  did not have; a row's source label (graph / fallback) is
//  part of the data, not a display guess; an empty fallback
//  result is reported as empty, never dressed up.

import Foundation
import SwiftUI

/// Where a container row was found.
enum PathleakContainerSource: Equatable, Sendable {
    /// The LaunchServices graph named this container.
    case graph
    /// The inode-enumeration fallback found this container.
    case fallback

    var label: String {
        switch self {
        case .graph: return L("From the app graph")
        case .fallback: return L("From the fallback scan")
        }
    }
}

/// One container found by either source.
struct PathleakContainer: Identifiable, Equatable, Sendable {
    let path: String
    /// Bundle / group identifier read from the container's
    /// identity xattr or metadata plist, when readable.
    let identifier: String?
    let source: PathleakContainerSource

    var id: String { path }

    var displayName: String {
        identifier ?? (path as NSString).lastPathComponent
    }
}

enum PathleakContainerScan {
    /// Container parents the fallback enumerates: app data,
    /// app extensions, shared groups, and system services.
    static let parents: [String] = [
        "/private/var/mobile/Containers/Data/Application",
        "/private/var/mobile/Containers/Data/PluginKitPlugin",
        "/private/var/mobile/Containers/Shared/AppGroup",
        "/private/var/containers/Data/System",
    ]

    /// Session cache (Regitela's rule: the first scan is slow,
    /// results are cached until the app exits).
    private static var sessionCache: [PathleakContainer]?

    static func clearSessionCache() { sessionCache = nil }

    /// The graph's containers: installed apps whose container
    /// the LaunchServices inventory could name.
    static func graphContainers() -> [PathleakContainer] {
        W6CrossAppBrowser.installedApps().compactMap { app in
            guard let path = app.containerPath else { return nil }
            return PathleakContainer(path: path, identifier: app.bundleID,
                                     source: .graph)
        }
    }

    /// One fallback pass over all parents. Identity comes from
    /// the container's own xattr / metadata plist
    /// (`AppGroupDiscovery.groupID`), read under a lease where
    /// the container is not directly readable — the scan never
    /// invents an identity it could not read.
    static func fallbackContainers() -> [PathleakContainer] {
        var found: [PathleakContainer] = []
        for parent in parents {
            let paths = GXCustomizationAccess.pathleakChildPaths(ofParent: parent)
            for path in paths {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                let identifier = AppGroupDiscovery.groupID(for: url)
                found.append(PathleakContainer(path: path, identifier: identifier,
                                               source: .fallback))
            }
        }
        return found
    }

    /// Merge rule: graph rows win on the same standardized
    /// path; fallback rows only add what the graph missed.
    /// The result is sorted by display name.
    static func merged(graph: [PathleakContainer],
                       fallback: [PathleakContainer]) -> [PathleakContainer] {
        var byPath: [String: PathleakContainer] = [:]
        for container in fallback {
            byPath[(container.path as NSString).standardizingPath] = container
        }
        for container in graph {
            byPath[(container.path as NSString).standardizingPath] = container
        }
        return byPath.values.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Full scan with the session cache: graph first, fallback
    /// for what the graph could not name.
    static func scan(force: Bool = false) -> [PathleakContainer] {
        if !force, let cached = sessionCache { return cached }
        let result = merged(graph: graphContainers(), fallback: fallbackContainers())
        sessionCache = result
        return result
    }
}

/// The fallback-scan page: merged container results, each row
/// labelled with its source (graph / fallback).
struct PathleakContainerScanView: View {
    @State private var containers: [PathleakContainer] = []
    @State private var hasScanned = false
    @State private var isScanning = false
    @State private var search = ""

    private var filtered: [PathleakContainer] {
        guard !search.isEmpty else { return containers }
        return containers.filter {
            $0.displayName.localizedCaseInsensitiveContains(search)
                || $0.path.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            Section {
                Button(L("Scan fallback containers")) { runScan(force: true) }
                    .disabled(isScanning)
                if isScanning { ProgressView() }
                if hasScanned && containers.isEmpty {
                    Text(L("No apps found"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(filtered) { container in
                VStack(alignment: .leading, spacing: 2) {
                    Text(container.displayName).font(.subheadline).lineLimit(1)
                    Text(container.path)
                        .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                    Text(container.source.label)
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .searchable(text: $search)
        .navigationTitle(L("Container Fallback Scan"))
        .task { runScan(force: false) }
    }

    private func runScan(force: Bool) {
        guard !isScanning else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let result = PathleakContainerScan.scan(force: force)
            await MainActor.run {
                containers = result
                hasScanned = true
                isScanning = false
            }
        }
    }
}
