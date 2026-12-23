// SPDX-License-Identifier: GPL-3.0-only
// EMP (em_proxy) WireGuard loopback responder, pure Swift.
//
// Shadowrocket's "Include Route 10.7.0.1/32" (and the official
// WireGuard app with the standard SideStore.conf) encapsulates
// packets for 10.7.0.1 in WireGuard and sends them to a
// companion app listening on UDP 127.0.0.1:51820. The companion
// answers as the WireGuard peer, swaps each IPv4 packet's
// source/destination and sends it back, so iOS sees the packet
// as coming from 10.7.0.1 — a second device. This file is that
// companion, so virtual location no longer needs SideStore or
// LocalDevVPN to provide the responder.
//
// Independent implementation from the WireGuard protocol
// specification (Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s).
// Behaviour cross-checked against jkcoxson/em_proxy
// (AGPL-3.0, design reference only — no code copied) and the
// standard, intentionally public demonstration keys it ships
// (keys/README.md upstream: "You can't do anything with
// them"), reused here as data so the standard client config
// interoperates. CryptoKit provides Curve25519 and
// ChaCha20-Poly1305; BLAKE2s is implemented below because
// CryptoKit does not expose it. No Rust toolchain is needed
// in CI, unlike boringtun (BSD-3-Clause) / em_proxy builds.
import CryptoKit
import Darwin
import Foundation

// MARK: - BLAKE2s (RFC 7693)

enum EMPBlake2s {
    private static let iv: [UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
    ]
    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
    ]

    static func hash(_ data: Data, key: Data = Data(), outLength: Int = 32) -> Data {
        precondition((1...32).contains(outLength) && key.count <= 32)
        var h = iv
        h[0] ^= 0x0101_0000 ^ (UInt32(key.count) << 8) ^ UInt32(outLength)
        var blocks: [Data] = []
        if !key.isEmpty {
            var keyBlock = key
            keyBlock.append(Data(count: 64 - key.count))
            blocks.append(keyBlock)
        }
        var offset = 0
        while offset < data.count {
            let end = min(offset + 64, data.count)
            blocks.append(data.subdata(in: offset..<end))
            offset = end
        }
        if blocks.isEmpty { blocks.append(Data()) }
        var compressed: UInt64 = 0
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            compressed += UInt64(block.count)
            var padded = block
            if padded.count < 64 { padded.append(Data(count: 64 - padded.count)) }
            compress(&h, block: padded, count: compressed, isLast: isLast)
        }
        var out = Data()
        for word in h {
            var le = word.littleEndian
            Swift.withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        return out.prefix(outLength)
    }

    private static func compress(_ h: inout [UInt32], block: Data,
                                 count: UInt64, isLast: Bool) {
        var m = [UInt32](repeating: 0, count: 16)
        for i in 0..<16 {
            m[i] = UInt32(block[i * 4]) | UInt32(block[i * 4 + 1]) << 8
                | UInt32(block[i * 4 + 2]) << 16 | UInt32(block[i * 4 + 3]) << 24
        }
        var v = h + iv
        v[12] ^= UInt32(truncatingIfNeeded: count)
        v[13] ^= UInt32(truncatingIfNeeded: count >> 32)
        if isLast { v[14] = ~v[14] }
        func g(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt32, _ y: UInt32) {
            v[a] = v[a] &+ v[b] &+ x
            v[d] = (v[d] ^ v[a]).rotatedRight(16)
            v[c] = v[c] &+ v[d]
            v[b] = (v[b] ^ v[c]).rotatedRight(12)
            v[a] = v[a] &+ v[b] &+ y
            v[d] = (v[d] ^ v[a]).rotatedRight(8)
            v[c] = v[c] &+ v[d]
            v[b] = (v[b] ^ v[c]).rotatedRight(7)
        }
        for round in 0..<10 {
            let s = sigma[round]
            g(0, 4, 8, 12, m[s[0]], m[s[1]])
            g(1, 5, 9, 13, m[s[2]], m[s[3]])
            g(2, 6, 10, 14, m[s[4]], m[s[5]])
            g(3, 7, 11, 15, m[s[6]], m[s[7]])
            g(0, 5, 10, 15, m[s[8]], m[s[9]])
            g(1, 6, 11, 12, m[s[10]], m[s[11]])
            g(2, 7, 8, 13, m[s[12]], m[s[13]])
            g(3, 4, 9, 14, m[s[14]], m[s[15]])
        }
        for i in 0..<8 { h[i] ^= v[i] ^ v[i + 8] }
    }

    static func hmac(key: Data, _ data: Data) -> Data {
        var keyBlock = key.count > 64 ? hash(key) : key
        keyBlock.append(Data(count: 64 - keyBlock.count))
        let inner = Data(keyBlock.map { $0 ^ 0x36 }) + data
        let outer = Data(keyBlock.map { $0 ^ 0x5c }) + hash(inner)
        return hash(outer)
    }
}

private extension UInt32 {
    func rotatedRight(_ bits: UInt32) -> UInt32 {
        (self >> bits) | (self << (32 - bits))
    }
}

// MARK: - WireGuard responder (Noise IKpsk2)

/// Stateful responder for one EMP peer. Pure value logic:
/// feed it UDP datagrams, send back whatever it returns.
/// The standard demonstration keys make the stock
/// SideStore.conf / Shadowrocket EMP route interoperate.
final class EMPWireGuardResponder {
    /// Standard EMP server private key (public by design).
    static let serverPrivateKeyBase64 = "UI+sCDEketXDq6vOAidLe0mYiHogMh1TA2zg3CqlxEA="
    /// Standard EMP client public key (public by design).
    static let clientPublicKeyBase64 = "ow01dGyrgRSrjln9bGb6fx0FwY5XKSVMTaoKQ2GDSkM="
    /// Client config for the official WireGuard app; the same
    /// tunnel Shadowrocket's include-route drives.
    static let clientConfig = """
    [Interface]
    PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
    Address = 10.7.0.10/24

    [Peer]
    PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
    AllowedIPs = 10.7.0.1/32
    Endpoint = 127.0.0.1:51820
    """

    private let serverPrivate: Curve25519.KeyAgreement.PrivateKey
    private let clientPublic: Data
    private var session: Session?
    private var lastTimestamp = Data(count: 12)
    /// Injectable for deterministic tests.
    var ephemeralKeyFactory: () -> Curve25519.KeyAgreement.PrivateKey = {
        Curve25519.KeyAgreement.PrivateKey()
    }
    var senderIndexFactory: () -> UInt32 = { UInt32.random(in: 1...UInt32.max) }

    private struct Session {
        var peerIndex: UInt32
        var localIndex: UInt32
        var receivingKey: Data
        var sendingKey: Data
        var sendingCounter: UInt64 = 0
        var highestReceived: UInt64?
        /// Replay window bitmap: bit k marks counter
        /// (highestReceived - k) as already received, k in
        /// 0..<64. Without it (pre-60000009) any counter inside
        /// the window — including an exact duplicate of the
        /// highest — was processed and answered again, which is
        /// not WireGuard anti-replay semantics.
        var replayBitmap: UInt64 = 0

        /// True when `counter` is a replay or older than the
        /// window. Non-mutating: the window is only advanced
        /// by `recordCounter` after the packet authenticated,
        /// so a forged packet cannot burn a legitimate counter.
        func isReplay(_ counter: UInt64) -> Bool {
            guard let highest = highestReceived else { return false }
            if counter > highest { return false }
            let back = highest - counter
            if back >= 64 { return true }
            return replayBitmap & (1 << back) != 0
        }

        /// Records `counter` in the replay window after
        /// successful authentication.
        mutating func recordCounter(_ counter: UInt64) {
            guard let highest = highestReceived else {
                highestReceived = counter
                replayBitmap = 1
                return
            }
            if counter > highest {
                let shift = counter - highest
                replayBitmap = shift >= 64 ? 1 : (replayBitmap << shift) | 1
                highestReceived = counter
                return
            }
            let back = highest - counter
            if back < 64 { replayBitmap |= 1 << back }
        }
    }

    init?() {
        guard let raw = Data(base64Encoded: Self.serverPrivateKeyBase64),
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw),
              let client = Data(base64Encoded: Self.clientPublicKeyBase64)
        else { return nil }
        serverPrivate = key
        clientPublic = client
    }

    var isEstablished: Bool { session != nil }

    /// Handles one datagram; returns a datagram to send back.
    func handle(_ datagram: Data) -> Data? {
        guard datagram.count >= 4 else { return nil }
        switch datagram.le32(at: 0) {
        case 1: return handleInitiation(datagram)
        case 4: return handleTransport(datagram)
        default: return nil
        }
    }

    private func handleInitiation(_ msg: Data) -> Data? {
        guard msg.count == 148 else { return nil }
        let serverPublic = serverPrivate.publicKey.rawRepresentation
        let macKey = EMPBlake2s.hash(Data("mac1----".utf8) + serverPublic)
        guard EMPBlake2s.hash(msg.prefix(116), key: macKey, outLength: 16)
                == msg.subdata(in: 116..<132) else { return nil }
        var ck = EMPBlake2s.hash(Data("Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s".utf8))
        var h = EMPBlake2s.hash(ck + Data("WireGuard v1 zx2c4 Jason@zx2c4.com".utf8))
        h = EMPBlake2s.hash(h + serverPublic)
        let peerIndex = msg.le32(at: 4)
        let ephemeral = msg.subdata(in: 8..<40)
        h = EMPBlake2s.hash(h + ephemeral)
        ck = Self.kdf(ck, ephemeral, count: 1)[0]
        guard let shared = dh(serverPrivate, ephemeral) else { return nil }
        var keys = Self.kdf(ck, shared, count: 2)
        ck = keys[0]
        guard let staticKey = Self.aeadOpen(key: keys[1], counter: 0,
                                            sealed: msg.subdata(in: 40..<88), aad: h),
              staticKey == clientPublic else { return nil }
        h = EMPBlake2s.hash(h + msg.subdata(in: 40..<88))
        guard let sharedStatic = dh(serverPrivate, staticKey) else { return nil }
        keys = Self.kdf(ck, sharedStatic, count: 2)
        ck = keys[0]
        guard let timestamp = Self.aeadOpen(key: keys[1], counter: 0,
                                            sealed: msg.subdata(in: 88..<116), aad: h),
              timestamp.count == 12,
              timestamp.lexicographicallyPrecedes(lastTimestamp) == false,
              timestamp != lastTimestamp else { return nil }
        h = EMPBlake2s.hash(h + msg.subdata(in: 88..<116))

        let localEphemeral = ephemeralKeyFactory()
        let localPublic = localEphemeral.publicKey.rawRepresentation
        let localIndex = senderIndexFactory()
        var response = Data()
        response.appendLE32(2)
        response.appendLE32(localIndex)
        response.appendLE32(peerIndex)
        response.append(localPublic)
        h = EMPBlake2s.hash(h + localPublic)
        ck = Self.kdf(ck, localPublic, count: 1)[0]
        guard let ee = dh(localEphemeral, ephemeral),
              let se = dh(localEphemeral, staticKey) else { return nil }
        ck = Self.kdf(ck, ee, count: 1)[0]
        ck = Self.kdf(ck, se, count: 1)[0]
        let pskKeys = Self.kdf(ck, Data(count: 32), count: 3)
        ck = pskKeys[0]
        h = EMPBlake2s.hash(h + pskKeys[1])
        guard let empty = Self.aeadSeal(key: pskKeys[2], counter: 0,
                                        plaintext: Data(), aad: h) else { return nil }
        response.append(empty)
        h = EMPBlake2s.hash(h + empty)
        let responseMacKey = EMPBlake2s.hash(Data("mac1----".utf8) + staticKey)
        response.append(EMPBlake2s.hash(response, key: responseMacKey, outLength: 16))
        response.append(Data(count: 16))
        let transport = Self.kdf(ck, Data(), count: 2)
        // KDF output 1 is initiator->responder, 2 is reverse.
        session = Session(peerIndex: peerIndex, localIndex: localIndex,
                          receivingKey: transport[0], sendingKey: transport[1])
        lastTimestamp = timestamp
        return response
    }

    private func handleTransport(_ msg: Data) -> Data? {
        guard var session, msg.count >= 32,
              msg.le32(at: 4) == session.localIndex else { return nil }
        let counter = msg.le64(at: 8)
        if session.isReplay(counter) { return nil }
        guard let plain = Self.aeadOpen(key: session.receivingKey, counter: counter,
                                        sealed: msg.subdata(in: 16..<msg.count),
                                        aad: Data()) else { return nil }
        session.recordCounter(counter)
        // Keepalive (empty / all padding): answer with our own
        // empty keepalive so the peer sees the tunnel alive.
        var packet = plain
        while packet.last == 0 { packet.removeLast() }
        if packet.count >= 20, packet[0] >> 4 == 4 {
            // Reflect: swap endpoints AND recompute checksums.
            // The address swap alone (the pre-60000009 code)
            // left the IPv4 header checksum and the TCP/UDP
            // pseudo-header checksums stale, so receiving
            // stacks dropped the reflected packets as corrupt
            // — handshakes completed but no traffic flowed.
            // Mirrors PacketTunnelProvider.swapIPv4Endpoints.
            guard let reflected = Self.reflectIPv4(packet) else {
                self.session = session
                return nil
            }
            packet = reflected
        } else if !packet.isEmpty {
            self.session = session
            return nil
        }
        let paddedLength = max(16, (packet.count + 15) / 16 * 16)
        if packet.count < paddedLength {
            packet.append(Data(count: paddedLength - packet.count))
        }
        guard let sealed = Self.aeadSeal(key: session.sendingKey,
                                         counter: session.sendingCounter,
                                         plaintext: packet, aad: Data()) else {
            self.session = session
            return nil
        }
        var out = Data()
        out.appendLE32(4)
        out.appendLE32(session.peerIndex)
        out.appendLE64(session.sendingCounter)
        out.append(sealed)
        session.sendingCounter += 1
        self.session = session
        return out
    }

    /// Swaps an IPv4 packet's source/destination and recomputes
    /// the header checksum plus the TCP/UDP checksum (which
    /// covers the pseudo-header containing the addresses).
    /// Same algorithm as PacketTunnelProvider.swapIPv4Endpoints;
    /// duplicated because the two live in different targets.
    private static func reflectIPv4(_ packet: Data) -> Data? {
        var bytes = [UInt8](packet)
        guard bytes.count >= 20, bytes[0] >> 4 == 4 else { return nil }
        let headerLength = Int(bytes[0] & 0x0F) * 4
        guard headerLength >= 20, bytes.count >= headerLength else { return nil }
        bytes.swapAt(12, 16); bytes.swapAt(13, 17)
        bytes.swapAt(14, 18); bytes.swapAt(15, 19)
        bytes[10] = 0; bytes[11] = 0
        let headerSum = internetChecksum(Array(bytes[0..<headerLength]))
        bytes[10] = UInt8(headerSum >> 8); bytes[11] = UInt8(headerSum & 0xFF)
        let proto = bytes[9]
        if proto == 6 || proto == 17, bytes.count > headerLength + 8 {
            let checksumOffset = headerLength + (proto == 6 ? 16 : 6)
            if bytes.count >= checksumOffset + 2 {
                let original = UInt16(bytes[checksumOffset]) << 8 | UInt16(bytes[checksumOffset + 1])
                if proto == 17, original == 0 {
                    // UDP checksum disabled: stays disabled.
                } else {
                    bytes[checksumOffset] = 0; bytes[checksumOffset + 1] = 0
                    var pseudo = Array(bytes[12..<20])
                    pseudo += [0, proto]
                    let length = bytes.count - headerLength
                    pseudo += [UInt8(length >> 8), UInt8(length & 0xFF)]
                    var sum = internetChecksum(pseudo + Array(bytes[headerLength...]))
                    if proto == 17, sum == 0 { sum = 0xFFFF }
                    bytes[checksumOffset] = UInt8(sum >> 8)
                    bytes[checksumOffset + 1] = UInt8(sum & 0xFF)
                }
            }
        }
        return Data(bytes)
    }

    private static func internetChecksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < bytes.count {
            sum += UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])
            index += 2
        }
        if index < bytes.count { sum += UInt32(bytes[index]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return UInt16(~sum & 0xFFFF)
    }

    private func dh(_ key: Curve25519.KeyAgreement.PrivateKey, _ peer: Data) -> Data? {
        guard let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer),
              let secret = try? key.sharedSecretFromKeyAgreement(with: peerKey)
        else { return nil }
        return secret.withUnsafeBytes { Data($0) }
    }

    static func kdf(_ chainingKey: Data, _ input: Data, count: Int) -> [Data] {
        let temp = EMPBlake2s.hmac(key: chainingKey, input)
        var outputs: [Data] = []
        var previous = Data()
        for index in 1...count {
            previous = EMPBlake2s.hmac(key: temp, previous + Data([UInt8(index)]))
            outputs.append(previous)
        }
        return outputs
    }

    static func aeadSeal(key: Data, counter: UInt64,
                         plaintext: Data, aad: Data) -> Data? {
        var nonceData = Data(count: 4)
        nonceData.appendLE64(counter)
        guard let nonce = try? ChaChaPoly.Nonce(data: nonceData),
              let box = try? ChaChaPoly.seal(plaintext,
                                             using: SymmetricKey(data: key),
                                             nonce: nonce, authenticating: aad)
        else { return nil }
        return box.ciphertext + box.tag
    }

    static func aeadOpen(key: Data, counter: UInt64,
                         sealed: Data, aad: Data) -> Data? {
        guard sealed.count >= 16 else { return nil }
        var nonceData = Data(count: 4)
        nonceData.appendLE64(counter)
        guard let nonce = try? ChaChaPoly.Nonce(data: nonceData),
              let box = try? ChaChaPoly.SealedBox(
                nonce: nonce,
                ciphertext: sealed.prefix(sealed.count - 16),
                tag: sealed.suffix(16))
        else { return nil }
        return try? ChaChaPoly.open(box, using: SymmetricKey(data: key),
                                    authenticating: aad)
    }
}

private extension Data {
    func le32(at offset: Int) -> UInt32 {
        UInt32(self[offset]) | UInt32(self[offset + 1]) << 8
            | UInt32(self[offset + 2]) << 16 | UInt32(self[offset + 3]) << 24
    }
    func le64(at offset: Int) -> UInt64 {
        UInt64(le32(at: offset)) | UInt64(le32(at: offset + 4)) << 32
    }
    mutating func appendLE32(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
    mutating func appendLE64(_ value: UInt64) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}

// MARK: - UDP server on 127.0.0.1:51820

/// Owns the EMP socket. One at a time: if another app
/// (SideStore) already answers on 51820, start() reports
/// .portInUse instead of pretending.
final class EMPServer: @unchecked Sendable {
    static let shared = EMPServer()
    static let port: UInt16 = 51820

    enum State: Equatable {
        case stopped
        case listening
        case portInUse
        case failed
    }

    private let lock = NSLock()
    private var fd: Int32 = -1
    private var responder: EMPWireGuardResponder?
    private(set) var state: State = .stopped

    @discardableResult
    func start() -> State {
        lock.lock()
        defer { lock.unlock() }
        if state == .listening { return state }
        guard let responder = EMPWireGuardResponder() else {
            state = .failed
            return state
        }
        let socketFD = socket(AF_INET, SOCK_DGRAM, 0)
        guard socketFD >= 0 else {
            state = .failed
            return state
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            close(socketFD)
            state = code == EADDRINUSE ? .portInUse : .failed
            return state
        }
        fd = socketFD
        self.responder = responder
        state = .listening
        Thread.detachNewThread { [weak self] in
            self?.receiveLoop(socketFD: socketFD, responder: responder)
        }
        return state
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        if fd >= 0 { close(fd) }
        fd = -1
        responder = nil
        state = .stopped
    }

    var isEstablished: Bool { responder?.isEstablished ?? false }

    private func receiveLoop(socketFD: Int32, responder: EMPWireGuardResponder) {
        var buffer = [UInt8](repeating: 0, count: 65535)
        while true {
            var peer = sockaddr_in()
            var peerLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &peer) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(socketFD, &buffer, buffer.count, 0, $0, &peerLength)
                }
            }
            if received <= 0 { return }
            guard let reply = responder.handle(Data(buffer[0..<received])) else { continue }
            _ = reply.withUnsafeBytes { raw in
                withUnsafePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(socketFD, raw.baseAddress, reply.count, 0, $0, peerLength)
                    }
                }
            }
        }
    }
}
