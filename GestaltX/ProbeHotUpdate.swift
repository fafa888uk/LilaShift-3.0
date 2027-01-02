// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation

/// Probe hot-update configuration (checklist items 22 and 153-160).
///
/// Groups, copy, ordering, visibility, the app list, experiment keys,
/// schemes, announcements and icon URLs can all be updated from a remote
/// JSON document. Decoding is tolerant per field: a malformed field falls
/// back to the previous (or built-in fallback) value instead of failing
/// the whole document. The remote source is this project's own hosting.
///
/// The file at the URL below is NOT published yet (audit P2-8):
/// every fetch 404s. Until it goes live, refresh is manual-only
/// (the probe page's "检查热更新" button) and its failure copy
/// says plainly that the remote config is not online, instead
/// of firing an automatic request on every page visit.
///
/// Go-live gate (audit R2-01 / R1 P1-1): a fetched config is
/// applied ONLY after its Ed25519 signature verifies against
/// the built-in OTA keyring — the same fail-closed rule the OTA
/// root manifest follows. The signature lives next to the
/// config at `config.json.sig` (plain-text Base64 over the
/// exact config bytes, signed with the release chain's key).
/// Publishing config.json without a valid .sig publishes
/// nothing: clients keep the built-in fallback.
enum ProbeRemoteConfig {
    /// Project-owned URL; the config file itself is not
    /// published yet — see the note above.
    static let remoteURL = URL(string: "https://fafa888.uk/probe/config.json")
    /// Sidecar signature for `remoteURL`, mirroring the OTA
    /// root manifest's manifest.sig convention.
    static let remoteSignatureURL = remoteURL?.appendingPathExtension("sig")

    struct Group: Codable, Sendable {
        var id: String
        var title: String?
        var subtitle: String?
        var visible: Bool?
        var order: Int?
    }
    struct AppScheme: Codable, Sendable {
        var name: String?
        var status: String?
        var group: String?
        var category: String?
        var note: String?
        /// Chinese counterpart of `note`, so the built-in
        /// schemes do not show English notes on a Chinese UI.
        /// Remote configs may omit it; the display then falls
        /// back to `note`.
        var noteZH: String?
        var keys: [String]?

        /// The note in the UI language: the Chinese text on a
        /// Chinese UI when the scheme carries one, otherwise
        /// whichever text exists.
        var displayNote: String? {
            if let noteZH, let note {
                return LilaCopy.localized(noteZH, note)
            }
            return noteZH ?? note
        }
    }
    struct ExtraApp: Codable, Sendable { var name: String; var bundleID: String }
    struct UI: Codable, Sendable {
        var groups: [Group]?
        var featuredBundleIDs: [String]?
        var hiddenBundleIDs: [String]?
        var pinnedBundleIDs: [String]?
        var moduleOrder: [String]?
        var announcementVisible: Bool?
    }
    struct Experiment: Codable, Sendable {
        var excludeKeySubstrings: [String]?
        var extraKeys: [String]?
    }
    struct Config: Codable, Sendable {
        var version: Int = 0
        var announcement: String?
        var experimentKeys: [String]?
        var extraApps: [ExtraApp]?
        var appSchemes: [String: AppScheme]?
        var ui: UI?
        var experiment: Experiment?
        var iconURLs: [String: String]?

        /// Per-field tolerant decoding: every field is decoded
        /// independently; a type error in one field yields nil for that
        /// field only, never a whole-document failure.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? container.decode(Int.self, forKey: .version)) ?? 0
            announcement = try? container.decode(String.self, forKey: .announcement)
            experimentKeys = try? container.decode([String].self, forKey: .experimentKeys)
            extraApps = try? container.decode([ExtraApp].self, forKey: .extraApps)
            appSchemes = try? container.decode([String: AppScheme].self, forKey: .appSchemes)
            ui = try? container.decode(UI.self, forKey: .ui)
            experiment = try? container.decode(Experiment.self, forKey: .experiment)
            iconURLs = try? container.decode([String: String].self, forKey: .iconURLs)
        }
        init(version: Int, announcement: String?, experimentKeys: [String]?,
             extraApps: [ExtraApp]?, appSchemes: [String: AppScheme]?,
             ui: UI?, experiment: Experiment?, iconURLs: [String: String]?) {
            self.version = version; self.announcement = announcement
            self.experimentKeys = experimentKeys; self.extraApps = extraApps
            self.appSchemes = appSchemes; self.ui = ui
            self.experiment = experiment; self.iconURLs = iconURLs
        }
    }

    /// Built-in fallback used before any remote fetch succeeds. Carries
    /// the eight experimental schemes (items 153-160); every scheme is
    /// experimental and is managed together with its probe entry.
    static let fallback = Config(
        version: 1,
        announcement: nil,
        experimentKeys: [],
        extraApps: [],
        appSchemes: [
            "com.netease.cloudmusic": AppScheme(
                name: "NetEase Cloud Music", status: "experimental", group: "experiment",
                category: "Music", note: "Tightened scheme: pure liquid_glass/glass keys only.",
                noteZH: "收紧方案：只含纯液态玻璃/玻璃键。",
                keys: ["liquid_glass", "liquidGlass", "liquidGlassEnabled", "enable_liquid_glass",
                       "liquid_glass_enabled", "duo_liquid_glass", "foldable_liquid_glass",
                       "ios26_liquid_glass", "ios27_liquid_glass", "netease_liquid_glass",
                       "cloudmusic_liquid_glass", "ncm_liquid_glass", "music_liquid_glass",
                       "player_liquid_glass", "mini_player_glass", "floating_player_glass",
                       "ios_liquid_glass_adapter_enable", "clicfg_ios26_liquid_glass_enabled",
                       "enable_home_liquid_glass"]),
            "com.ss.iphone.ugc.Aweme": genericScheme(name: "Douyin"),
            "com.xunmeng.pinduoduo": genericScheme(name: "Pinduoduo"),
            "com.meituan.imeituan": genericScheme(name: "Meituan"),
            "com.zhihu.ios": genericScheme(name: "Zhihu"),
            "com.tencent.QQMusic": genericScheme(name: "QQ Music"),
            "com.kugou.kugou1002": genericScheme(name: "Kugou Music"),
            "com.jiangjia.gif": genericScheme(name: "Kuaishou"),
        ],
        ui: nil,
        experiment: Experiment(excludeKeySubstrings: ProbeStore.remoteExcludeSubstrings, extraKeys: []),
        iconURLs: [:])

    private static func genericScheme(name: String) -> AppScheme {
        AppScheme(name: name, status: "experimental", group: "experiment", category: nil,
                  note: "Derived generic keys; not guaranteed to take effect.",
                  noteZH: "推导的通用键，不保证生效。",
                  keys: ["liquid_glass", "liquidGlassEnabled", "enable_liquid_glass",
                         "ios_liquid_glass_adapter_enable", "clicfg_ios26_liquid_glass_enabled",
                         "enable_home_liquid_glass"])
    }

    /// Merges a freshly decoded remote config over the current one:
    /// fields the remote document omitted keep their current values.
    static func merging(remote: Config, over base: Config) -> Config {
        Config(version: max(remote.version, base.version),
               announcement: remote.announcement ?? base.announcement,
               experimentKeys: remote.experimentKeys ?? base.experimentKeys,
               extraApps: remote.extraApps ?? base.extraApps,
               appSchemes: remote.appSchemes ?? base.appSchemes,
               ui: remote.ui ?? base.ui,
               experiment: remote.experiment ?? base.experiment,
               iconURLs: remote.iconURLs ?? base.iconURLs)
    }
}

final class ProbeHotUpdateStore: ObservableObject {
    static let shared = ProbeHotUpdateStore()
    @Published var config: ProbeRemoteConfig.Config = ProbeRemoteConfig.fallback
    @Published var status: String = LilaCopy.localized("使用内置回退配置", "Using the built-in fallback config")

    private var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("probe-remote-config.json")
    }

    private var cacheSignatureURL: URL? {
        cacheURL?.appendingPathExtension("sig")
    }

    init() {
        // The cache is only ever written after a verified
        // refresh, and it is re-verified here before use, so a
        // tampered cache file cannot smuggle an unsigned config
        // in through the back door.
        if let cacheURL, let cacheSignatureURL,
           let data = try? Data(contentsOf: cacheURL),
           let signatureData = try? Data(contentsOf: cacheSignatureURL) {
            let signature = String(decoding: signatureData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if OTASignatureVerifier.verifyRaw(signatureBase64: signature, data: data,
                                              keys: OTAConfig.signingKeys),
               let cached = try? JSONDecoder().decode(ProbeRemoteConfig.Config.self, from: data) {
                config = ProbeRemoteConfig.merging(remote: cached, over: ProbeRemoteConfig.fallback)
            }
        }
    }

    func refresh() async {
        guard let url = ProbeRemoteConfig.remoteURL else { return }
        status = LilaCopy.localized("检查中…", "Checking…")
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                status = LilaCopy.localized("远程配置未上线，继续使用内置配置", "Remote config is not published yet; keeping the built-in config")
                return
            }
            // Fail closed on signature verification (R2-01): a
            // config whose sidecar signature is missing or does
            // not verify is never applied, and the status says
            // exactly that instead of blaming publication.
            guard let signatureURL = ProbeRemoteConfig.remoteSignatureURL else { return }
            var signatureRequest = URLRequest(url: signatureURL)
            signatureRequest.cachePolicy = .reloadIgnoringLocalCacheData
            signatureRequest.timeoutInterval = 20
            let signature: String
            do {
                let (signatureData, signatureResponse) = try await URLSession.shared.data(for: signatureRequest)
                guard let sigHTTP = signatureResponse as? HTTPURLResponse, sigHTTP.statusCode == 200 else {
                    status = LilaCopy.localized("远程配置缺少签名，已忽略", "Remote config has no signature; ignored")
                    return
                }
                signature = String(decoding: signatureData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                if error is CancellationError { return }
                status = LilaCopy.localized("远程配置缺少签名，已忽略", "Remote config has no signature; ignored")
                return
            }
            guard !signature.isEmpty,
                  OTASignatureVerifier.verifyRaw(signatureBase64: signature, data: data,
                                                 keys: OTAConfig.signingKeys) else {
                status = LilaCopy.localized("远程配置签名验证失败，已忽略", "Remote config signature check failed; ignored")
                return
            }
            let decoded = try JSONDecoder().decode(ProbeRemoteConfig.Config.self, from: data)
            guard decoded.version >= config.version else {
                status = LilaCopy.localized("已忽略旧版远程配置", "Ignored an older remote config")
                return
            }
            config = ProbeRemoteConfig.merging(remote: decoded, over: config)
            // Only claim the new config once it is actually
            // cached; a failed write means the next launch
            // falls back to the previous config, and the
            // status line must say so (audit P3-9).
            var cached = false
            if let cacheURL {
                // Cache the RAW fetched bytes, not a re-encoded
                // merge: the signature covers exactly these
                // bytes, and init() re-verifies them before
                // applying the cache on the next launch.
                cached = (try? data.write(to: cacheURL)) != nil
                if cached, let cacheSignatureURL {
                    _ = try? Data(signature.utf8).write(to: cacheSignatureURL)
                }
            }
            status = cached
                ? LilaCopy.localized("远程配置 v\(config.version)", "Remote config v\(config.version)")
                : LilaCopy.localized("远程配置 v\(config.version)（未缓存，下次仍用旧配置）",
                                     "Remote config v\(config.version) (not cached; the previous config will be used next launch)")
        } catch {
            if error is CancellationError { return }
            status = LilaCopy.localized("远程配置未上线，继续使用内置配置", "Remote config is not published yet; keeping the built-in config")
        }
    }

    func scheme(for bundleID: String) -> ProbeRemoteConfig.AppScheme? { config.appSchemes?[bundleID] }
    func remoteKeys(for bundleID: String) -> [String] {
        (config.experimentKeys ?? []) + (config.experiment?.extraKeys ?? []) + (scheme(for: bundleID)?.keys ?? [])
    }
    var extraExclusions: [String] { config.experiment?.excludeKeySubstrings ?? [] }
    var hiddenBundleIDs: Set<String> { Set(config.ui?.hiddenBundleIDs ?? []) }
    var extraApps: [ProbeAppEntry] {
        (config.extraApps ?? []).filter { extra in !ProbeCatalog.apps.contains { $0.bundleID == extra.bundleID } }
            .map { ProbeAppEntry(name: $0.name, bundleID: $0.bundleID, highPriority: false,
                                 officialAdaptation: .none, scanHint: nil) }
    }
}
