// SPDX-License-Identifier: GPL-3.0-only
// OTA 完整性与真实性校验：SHA-256 摘要与 Ed25519（Curve25519）签名验证。
// 摘要计算支持流式读取大文件，避免把整个安装包载入内存。

import Foundation
import CryptoKit

// MARK: - 签名公钥

/// 内置的清单签名公钥条目。
struct OTAPublicKey: Equatable, Sendable {
    var keyID: String
    /// 公钥原始表示的 Base64 编码（32 字节）。
    var base64: String
    /// 是否已撤销；撤销的密钥不得再用于验签。
    var revoked: Bool
}

// MARK: - SHA-256

/// SHA-256 摘要工具。
enum OTASHA256 {
    /// 计算内存数据的十六进制摘要（小写）。
    static func hexDigest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 流式计算文件的十六进制摘要，每次读取 1 MB 分块，
    /// 适用于安装包等大文件；读取失败时抛出错误。
    static func fileDigest(_ url: URL) throws -> String {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw OTAError.io("无法打开文件读取摘要：\(error.localizedDescription)")
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1 << 20 // 1 MB
        while true {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: chunkSize) ?? Data()
            } catch {
                throw OTAError.io("读取文件计算摘要失败：\(error.localizedDescription)")
            }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 签名验证

/// Ed25519 签名验证工具。
enum OTASignatureVerifier {
    /// 用指定公钥验证签名：公钥与签名均为 Base64 编码，
    /// 任一解码或构造失败均返回 false（不抛出，避免验签路径被异常绕过）。
    static func verify(signatureBase64: String, data: Data, key: OTAPublicKey) -> Bool {
        guard !key.revoked,
              let keyData = Data(base64Encoded: key.base64),
              let signature = Data(base64Encoded: signatureBase64),
              let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            return false
        }
        return publicKey.isValidSignature(signature, for: data)
    }

    /// 验证发布清单签名：按清单的 keyID 在密钥列表中查找未撤销密钥，
    /// 并对清单的规范化数据验签；找不到可用密钥时返回 false。
    static func verifyManifest(_ manifest: OTAReleaseManifest, keys: [OTAPublicKey]) -> Bool {
        guard let key = keys.first(where: { $0.keyID == manifest.keyID && !$0.revoked }) else {
            return false
        }
        let data = OTAReleaseManifest.canonicalData(for: manifest)
        return verify(signatureBase64: manifest.signature, data: data, key: key)
    }
}

// MARK: - 原始数据验签与密钥环

extension OTASignatureVerifier {
    /// 用密钥列表中任一未撤销密钥验证原始数据签名（根清单 manifest.sig 使用）。
    static func verifyRaw(signatureBase64: String, data: Data, keys: [OTAPublicKey]) -> Bool {
        keys.contains { verify(signatureBase64: signatureBase64, data: data, key: $0) }
    }
}

/// 密钥环组合规则（纯函数，便于单测）：
/// 有效密钥 = 内置密钥 + 根清单公告密钥 − 撤销名单（内置撤销标记与
/// 服务端 revokedKeyIDs 任一命中即撤销）。公告密钥仅在根清单已通过
/// 内置密钥验签后才被客户端采纳（见 OTAClient.fetchRootManifest）。
enum OTASigningKeyring {
    static func effectiveKeys(builtIn: [OTAPublicKey],
                              announced: OTARootSigning?,
                              revokedKeyIDs: Set<String>) -> [OTAPublicKey] {
        var result: [OTAPublicKey] = []
        var seen: Set<String> = []
        for key in builtIn where !key.revoked && !revokedKeyIDs.contains(key.keyID) {
            if seen.insert(key.keyID).inserted { result.append(key) }
        }
        if let announced,
           announced.algorithm.caseInsensitiveCompare("Ed25519") == .orderedSame,
           !revokedKeyIDs.contains(announced.keyID),
           !seen.contains(announced.keyID),
           let data = Data(base64Encoded: announced.publicKey), data.count == 32 {
            result.append(OTAPublicKey(keyID: announced.keyID, base64: announced.publicKey, revoked: false))
        }
        return result
    }
}
