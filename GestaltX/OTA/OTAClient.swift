// SPDX-License-Identifier: GPL-3.0-only
// OTA 网络客户端：带 ETag 协商缓存、指数退避重试的数据抓取，
// 以及根清单、通道清单等文档的防重放与签名校验。以 actor 隔离状态。

import Foundation

/// OTA 网络客户端（actor，天然串行化内部状态访问）。
actor OTAClient {
    private let store: OTAStore
    private let session: URLSession
    private let keys: [OTAPublicKey]
    /// 已通过签名校验的根清单（其公告密钥可用于通道验签）。
    private var verifiedRoot: OTARootManifest?
    /// 服务端撤销的签名密钥标识集合（随撤销列表刷新）。
    private var revokedKeyIDs: Set<String> = []
    private(set) var latestRevocations: OTARevokedList?

    /// 指定存储与签名公钥；`session` 为 nil 时自建临时会话，
    /// 请求超时采用全局配置 `OTAConfig.requestTimeout`。
    init(store: OTAStore, session: URLSession? = nil, keys: [OTAPublicKey] = OTAConfig.signingKeys) {
        self.store = store
        self.keys = keys
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = OTAConfig.requestTimeout
            configuration.timeoutIntervalForResource = OTAConfig.requestTimeout * 4
            self.session = URLSession(configuration: configuration)
        }
    }

    // MARK: - 基础抓取

    /// 抓取指定 URL 的数据：
    /// - 携带本地缓存的 ETag 发送 If-None-Match；服务器返回 304 时用缓存，
    ///   无缓存则重新请求一次。
    /// - 200 时写入缓存（含 ETag）。
    /// - 网络错误与 5xx 最多重试 3 次，退避间隔 1、2、4 秒。
    /// - 其他非 2xx 状态码直接抛出 `OTAError.httpStatus`。
    func fetchData(_ url: URL) async throws -> Data {
        var lastError: Error = OTAError.network(LilaCopy.localized("未知网络错误", "Unknown network error"))
        let maxAttempts = 3
        for attempt in 0..<maxAttempts {
            if attempt > 0 {
                // 指数退避：1 秒、2 秒、4 秒。
                let delay = UInt64(1) << UInt64(attempt - 1)
                try await Task.sleep(nanoseconds: delay * 1_000_000_000)
            }
            do {
                return try await performRequest(url, allowNotModifiedRetry: true)
            } catch let error as OTAError {
                // 4xx 等确定性错误不重试。
                if case .httpStatus(let code) = error, (400..<500).contains(code) {
                    throw error
                }
                lastError = error
            } catch {
                lastError = OTAError.network(error.localizedDescription)
            }
        }
        throw lastError
    }

    /// 执行单次请求；`allowNotModifiedRetry` 控制 304 无缓存时是否允许再请求一次。
    private func performRequest(_ url: URL, allowNotModifiedRetry: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = OTAConfig.requestTimeout
        if let etag = store.etag(for: url) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OTAError.network(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw OTAError.network(LilaCopy.localized("服务器响应格式异常", "Malformed server response"))
        }
        switch http.statusCode {
        case 200..<300:
            store.storeCached(data: data, etag: http.value(forHTTPHeaderField: "ETag"), for: url)
            return data
        case 304:
            if let cached = store.cachedData(for: url) {
                return cached
            }
            // 服务器声称未修改但本地无缓存：去掉协商头重新请求一次。
            guard allowNotModifiedRetry else {
                throw OTAError.network(LilaCopy.localized("服务器返回 304 但本地无缓存", "Server returned 304 but there is no local cache"))
            }
            var plain = URLRequest(url: url)
            plain.cachePolicy = .reloadIgnoringLocalCacheData
            plain.timeoutInterval = OTAConfig.requestTimeout
            let (fresh, freshResponse) = try await session.data(for: plain)
            guard let freshHTTP = freshResponse as? HTTPURLResponse,
                  (200..<300).contains(freshHTTP.statusCode) else {
                let code = (freshResponse as? HTTPURLResponse)?.statusCode ?? -1
                throw OTAError.httpStatus(code)
            }
            store.storeCached(data: fresh, etag: freshHTTP.value(forHTTPHeaderField: "ETag"), for: url)
            return fresh
        default:
            throw OTAError.httpStatus(http.statusCode)
        }
    }

    /// 抓取并解码 JSON 文档的通用入口。
    private func fetchJSON<T: Decodable>(_ url: URL) async throws -> T {
        let data = try await fetchData(url)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw OTAError.network(LilaCopy.localized("文档解析失败：", "Document parsing failed: ") + error.localizedDescription)
        }
    }

    /// 只在验签后更新对应文档的防重放水位。
    private func acceptVerifiedSequence(_ sequence: Int64, for stream: OTAStore.SequenceStream) throws {
        guard store.recordSequence(sequence, for: stream) else { throw OTAError.staleManifest }
    }

    // MARK: - 文档抓取

    /// 当前有效密钥环：内置密钥 + 已验签根清单公告的轮换密钥 − 撤销密钥。
    private func effectiveKeys() -> [OTAPublicKey] {
        OTASigningKeyring.effectiveKeys(builtIn: keys,
                                        announced: verifiedRoot?.signing,
                                        revokedKeyIDs: revokedKeyIDs)
    }

    /// 抓取根清单：字段校验、序号防重放之外，强制校验 manifest.sig
    /// 对根清单原始字节的 Ed25519 签名（5.4.0 加固，5.3.0 服务端已发布
    /// 该签名文件，保持兼容）。签名文件缺失按验签失败处理（失败关闭）。
    func fetchRootManifest() async throws -> OTARootManifest {
        let data = try await fetchData(OTAConfig.manifestURL)
        let manifest: OTARootManifest
        do {
            manifest = try JSONDecoder().decode(OTARootManifest.self, from: data)
        } catch {
            throw OTAError.network(LilaCopy.localized("文档解析失败：", "Document parsing failed: ") + error.localizedDescription)
        }
        try manifest.validate()
        let signatureData: Data
        do {
            signatureData = try await fetchData(OTAConfig.manifestSignatureURL)
        } catch {
            throw OTAError.signatureInvalid
        }
        let signature = String(decoding: signatureData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if signature.isEmpty {
            throw OTAError.unsignedManifest
        }
        guard OTASignatureVerifier.verifyRaw(signatureBase64: signature, data: data, keys: keys) else {
            throw OTAError.signatureInvalid
        }
        try acceptVerifiedSequence(manifest.sequence, for: .root)
        verifiedRoot = manifest
        return manifest
    }

    /// 按当前安装包型获取更新清单：Free 只读 stable-free 类
    /// 包型清单、Full 只读 stable-full 类，包型不符的清单在
    /// 验签与序号推进之前即拦截。包型清单尚未发布（404）时
    /// 回退历史 Aurora 单包清单作迁移：同型清单可接受，
    /// Aurora 单包只迁移到 Full，Free 遇到 Aurora/Full 清单
    /// 一律拦截并说明，不会下载错误包型。
    func fetchChannelManifest(_ channel: OTAChannel,
                              installedVariant: OTAPackageVariant) async throws -> OTAReleaseManifest {
        do {
            return try await fetchManifest(channel, installedVariant: installedVariant,
                                           legacyFallback: false)
        } catch OTAError.httpStatus(404) {
            return try await fetchManifest(channel, installedVariant: installedVariant,
                                           legacyFallback: true)
        }
    }

    private func fetchManifest(_ channel: OTAChannel,
                               installedVariant: OTAPackageVariant,
                               legacyFallback: Bool) async throws -> OTAReleaseManifest {
        let url = legacyFallback
            ? OTAConfig.channelURL(channel)
            : OTAConfig.channelURL(channel, variant: installedVariant)
        let manifest: OTAReleaseManifest = try await fetchJSON(url)
        try manifest.validate()
        guard manifest.schemaVersion == 2,
              manifest.bundleIdentifier == OTAConfig.releaseBundleIdentifier else {
            throw OTAError.invalidManifest(LilaCopy.localized("更新需要当前安装身份的 Aurora 清单", "The update requires an Aurora manifest for the current install identity"))
        }
        guard manifest.channel == channel else {
            throw OTAError.invalidManifest(LilaCopy.localized("通道清单与请求通道不一致", "The channel manifest does not match the requested channel"))
        }
        guard let resolved = manifest.resolvedForInstalled(installedVariant) else {
            throw OTAError.variantMismatch(LilaCopy.localized(
                "服务器提供的更新包是 \(manifest.effectiveVariant.displayName) 包，当前安装的是 \(installedVariant.displayName) 包，已拦截，不会下载错误包型。",
                "The server offered a \(manifest.effectiveVariant.displayName) package but the installed package is \(installedVariant.displayName). It was blocked; nothing will be downloaded."))
        }
        try await verifyReleaseSignature(manifest)
        try acceptVerifiedSequence(manifest.sequence,
                                   for: .channelVariant(channel, installedVariant))
        return resolved
    }

    func verifyReleaseSignature(_ manifest: OTAReleaseManifest) async throws {
        if manifest.signature.isEmpty {
            throw OTAError.unsignedManifest
        }
        // 尽力刷新撤销密钥名单（失败时沿用最近一次结果与内置撤销标记）。
        _ = try? await fetchRevoked()
        _ = try? await fetchRootManifest()
        if !OTASignatureVerifier.verifyManifest(manifest, keys: effectiveKeys()) {
            throw OTAError.signatureInvalid
        }
    }

    /// 抓取历史发布文档。
    func fetchHistory() async throws -> OTAReleaseHistory {
        try await fetchJSON(OTAConfig.historyURL)
    }

    /// 抓取公告列表（解码公告文档后返回其条目数组）。
    func fetchAnnouncements() async throws -> [OTAAnnouncement] {
        let document: OTAAnnouncementsDocument = try await fetchJSON(OTAConfig.announcementsURL)
        return document.announcements
    }

    /// 抓取功能开关文档。
    func fetchFeatureFlags() async throws -> OTAFeatureFlagsDocument {
        try await fetchJSON(OTAConfig.featureFlagsURL)
    }

    /// 抓取资源索引。
    func fetchResourceIndex() async throws -> OTAResourceIndex {
        let response = try await LiveTransport.fetch(OTAConfig.resourcesIndexURL, limit: 65536,
            cached: nil, wifiOnly: store.wifiOnlyDownloads) { _ in }
        let index = try JSONDecoder().decode(OTAResourceIndex.self, from: response.data)
        guard index.schemaVersion == 1, index.resources.count <= OTAResourceCategory.allCases.count,
              Set(index.resources.map(\.id)).count == index.resources.count,
              index.resources.allSatisfy({ $0.id == $0.category.rawValue }) else { throw LiveFailure.invalid }
        return index
    }

    /// 最近一次撤销列表因签名验证失败被整份拒绝的原因；
    /// 成功采纳后清空。
    private(set) var lastRevocationError: String?

    /// 抓取撤销版本列表，并同步其中的撤销密钥名单。
    /// 签名口径与根清单一致（.sig 强校验）：签名文件可取到
    /// 时必须验过才采纳，验不过整份丢弃、记
    /// lastRevocationError 并抛 signatureInvalid（调用方
    /// verifyReleaseSignature 对本方法失败是容忍的，沿用
    /// 上次结果，不打断更新链）。签名文件取不到时
    /// （线上未发布为 404，或网络失败）维持现行 HTTPS +
    /// 固定主机的未签名口径采纳，待服务端补签后自动收紧。
    func fetchRevoked() async throws -> OTARevokedList {
        let data = try await fetchData(OTAConfig.revokedURL)
        if let signatureData = try? await fetchData(OTAConfig.revokedSignatureURL) {
            let signature = String(decoding: signatureData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !signature.isEmpty,
                  OTASignatureVerifier.verifyRaw(signatureBase64: signature, data: data, keys: keys) else {
                lastRevocationError = LilaCopy.localized(
                    "撤销列表签名验证失败，已整份丢弃并沿用上次结果",
                    "The revocation list failed signature verification; it was discarded and the previous result kept.")
                throw OTAError.signatureInvalid
            }
        }
        let list: OTARevokedList
        do {
            list = try JSONDecoder().decode(OTARevokedList.self, from: data)
        } catch {
            throw OTAError.network(LilaCopy.localized("文档解析失败：", "Document parsing failed: ") + error.localizedDescription)
        }
        lastRevocationError = nil
        latestRevocations = list
        revokedKeyIDs = Set(list.revokedKeyIDs ?? [])
        return list
    }

    // MARK: - 接口健康检测

    /// 逐一探测 OTA 接口可用性（根清单、根签名、当前通道清单、资源
    /// 索引、公告、撤销列表），返回每项状态与耗时；本方法不抛错，
    /// 单项失败记录为该项的异常状态，不影响其他项。
    func checkEndpointHealth(channel: OTAChannel,
                             variant: OTAPackageVariant = .aurora) async -> [OTAEndpointHealth] {
        let probes: [(String, URL)] = [
            (LilaCopy.localized("根清单", "Root manifest"), OTAConfig.manifestURL),
            (LilaCopy.localized("根清单签名", "Root manifest signature"), OTAConfig.manifestSignatureURL),
            (LilaCopy.localized("通道清单", "Channel manifest"), OTAConfig.channelURL(channel, variant: variant)),
            (LilaCopy.localized("资源索引", "Resource index"), OTAConfig.resourcesIndexURL),
            (LilaCopy.localized("公告", "Announcements"), OTAConfig.announcementsURL),
            (LilaCopy.localized("撤销列表", "Revocation list"), OTAConfig.revokedURL),
        ]
        var results: [OTAEndpointHealth] = []
        for (name, url) in probes {
            let start = Date()
            do {
                _ = try await fetchData(url)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                results.append(OTAEndpointHealth(name: name, url: url, status: .ok,
                                                 detail: LilaCopy.localized("正常", "OK"), latencyMilliseconds: ms))
            } catch let error as OTAError {
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                if case .httpStatus(let code) = error {
                    results.append(OTAEndpointHealth(name: name, url: url, status: .httpError,
                                                     detail: "HTTP \(code)", latencyMilliseconds: ms))
                } else {
                    results.append(OTAEndpointHealth(name: name, url: url, status: .unreachable,
                                                     detail: error.localizedDescription, latencyMilliseconds: ms))
                }
            } catch {
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                results.append(OTAEndpointHealth(name: name, url: url, status: .unreachable,
                                                 detail: error.localizedDescription, latencyMilliseconds: ms))
            }
        }
        return results
    }
}
