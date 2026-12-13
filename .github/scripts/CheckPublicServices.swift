// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CryptoKit

/// Read-only smoke checks against the public project website, releases and branch feed.
/// The local comparator is the actual Info.plist from the accepted 5.5.1 binary.
@main
struct CheckPublicServices {
    enum Issue: Error { case invalidMetadata, response, unexpectedResult, digest, evidence }

    static func read(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https" else { throw Issue.response }
        return data
    }

    static func main() async throws {
        if CommandLine.arguments[1] == "network" {
            let report = try await DoctorRunner.run(.project)
            print("fafa888.uk", report.verdict.rawValue, "HTTP", report.status ?? 0)
            for (layer, outcome) in report.rows {
                switch outcome {
                case .notRun: print(layer, "not run")
                case .ok(let ms): print(layer, String(format: "%.2f ms", ms))
                case .failed(let reason): print(layer, reason)
                }
            }
            guard report.verdict == .healthy, report.evidence.http.succeeded else { throw Issue.evidence }
            return
        }
        let base = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        guard let info = try PropertyListSerialization.propertyList(from: base, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, let version = info["CFBundleShortVersionString"] as? String,
              version == "5.5.1", id == "com.fafa.lilashift.aurora" else { throw Issue.invalidMetadata }
        let app = TrackedApp(id: id, name: "LilaShift", installedVersion: version, githubRepo: "fafa888uk/LilaShift-3.0")
        let decoder = JSONDecoder()
        let releases = try decoder.decode([GitHubRelease].self, from: try await read(SideloadUpdateTracker.releasesURL(repo: app.githubRepo!)!))
        let feedURL = URL(string: "https://raw.githubusercontent.com/fafa888uk/LilaShift-3.0/\(CommandLine.arguments[3])/Distribution/AltSource.json")!
        let source = try decoder.decode(SideloadUpdateTracker.AltStoreSource.self, from: try await read(feedURL))
        guard let fromGitHub = SideloadUpdateTracker.update(from: releases, for: app),
              let fromFeed = SideloadUpdateTracker.update(from: source, for: app),
              let url = fromGitHub.downloadURL, fromFeed.downloadURL == url,
              url.absoluteString == "https://github.com/fafa888uk/LilaShift-3.0/releases/download/v5.6.0/LilaShift_Aurora_5.6.0_56000001_unsigned.ipa",
              VersionCompare.compare(fromGitHub.version, fromFeed.version) == 0 else { throw Issue.unexpectedResult }
        let actual = try await read(url)
        let hash = SHA256.hash(data: actual).map { String(format: "%02x", $0) }.joined()
        guard actual.count == 23567691, hash == "20164a1fba9a65f04a67f9f386b23708f3b09e10af2e160166c8cbd7b27d0386"
        else { throw Issue.digest }
        let accepted = TrackedApp(id: id, name: app.name, installedVersion: fromFeed.version)
        guard SideloadUpdateTracker.update(from: source, for: accepted) == nil,
              SideloadUpdateTracker.update(from: releases, for: accepted) == nil else { throw Issue.unexpectedResult }
        print("Binary reference", version, "GitHub", fromGitHub.version, "AltStore", fromFeed.version,
              "bytes", actual.count, "SHA-256", hash)
    }
}
