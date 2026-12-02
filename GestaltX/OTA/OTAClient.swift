// SPDX-License-Identifier: GPL-3.0-only
// OTA 网络客户端：带 ETag 协商缓存、指数退避重试的数据抓取，
// 以及根清单、通道清单等文档的防重放与签名校验。以 actor 隔离状态。

import Foundation

/// OTA 网络客户端（actor，天然串行化内部状态访问）。
actor OTAClient {
    private let store: OTAStore
    private let session: URLSession
    private let keys: [OTAPublicKey]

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
        var lastError: Error = OTAError.network("未知网络错误")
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
            throw OTAError.network("服务器响应格式异常")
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
                throw OTAError.network("服务器返回 304 但本地无缓存")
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
            throw OTAError.network("文档解析失败：\(error.localizedDescription)")
        }
    }

    /// 校验序号防重放：小于已见最大序号抛出 staleManifest，否则记录。
    private func checkSequence(_ sequence: Int64) throws {
        if sequence < store.highestSeenSequence {
            throw OTAError.staleManifest
        }
        store.recordSequence(sequence)
    }

    // MARK: - 文档抓取

    /// 抓取根清单并做轻校验与序号防重放。
    func fetchRootManifest() async throws -> OTARootManifest {
        let manifest: OTARootManifest = try await fetchJSON(OTAConfig.manifestURL)
        try manifest.validate()
        try checkSequence(manifest.sequence)
        return manifest
    }

    /// 抓取指定通道的发布清单：先校验字段，再做序号防重放，
    /// 最后强制验签——无签名抛 unsignedManifest，验签失败抛 signatureInvalid。
    func fetchChannelManifest(_ channel: OTAChannel) async throws -> OTAReleaseManifest {
        let manifest: OTAReleaseManifest = try await fetchJSON(OTAConfig.channelURL(channel))
        try manifest.validate()
        try checkSequence(manifest.sequence)
        if manifest.signature.isEmpty {
            throw OTAError.unsignedManifest
        }
        if !OTASignatureVerifier.verifyManifest(manifest, keys: keys) {
            throw OTAError.signatureInvalid
        }
        return manifest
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
        try await fetchJSON(OTAConfig.resourcesIndexURL)
    }

    /// 抓取撤销版本列表。
    func fetchRevoked() async throws -> OTARevokedList {
        try await fetchJSON(OTAConfig.revokedURL)
    }
}
