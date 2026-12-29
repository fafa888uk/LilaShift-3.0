// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation
import ZSignBridge

/// Free Apple ID signing: anisette v3 provisioning, GrandSlam SRP sign-in,
/// two-factor verification and Xcode developer-services provisioning.
///
/// Protocol behaviour follows the public wire formats also implemented by
/// MIT-licensed isideload (nab138); no third-party code is copied here, and
/// no AGPL code (AltStore/SideStore) is used. The Apple ID password is only
/// ever used locally to derive the SRP proof; it is never sent to the
/// anisette server or to Apple, and nothing in this file logs credentials.

public enum AppleIDError: Error, Equatable, Sendable {
    case invalidServer
    /// Local input validation failed before any network call
    /// (empty account/password, malformed UDID or bundle ID).
    /// The payload names the field, never the credential value.
    case localValidation(String)
    /// GrandSlam rejected the credentials; payload is Apple's
    /// error code. Public protocol reports: -20101 at the SRP init
    /// step (account not recognised), -22406 at the proof step
    /// ("enter the correct password"), -5000 generic credential
    /// failure. None of these is an anisette problem, and retrying
    /// them unchanged only risks locking the account.
    case invalidCredentials(Int)
    /// GrandSlam rejected the anisette machine identity, not the
    /// account or password: -23782 claimed Mac too old (public
    /// servers report Mac OS X 10.12.6, some accounts require
    /// 10.13+), -22410 identity/device mismatch, -80009/-80044
    /// invalid anisette, -80045 claimed platform does not match
    /// the ADI, -80046 platform not accepted for Xcode tokens.
    /// These arrive before the password proof is judged, so one
    /// retry with a corrected identity is safe; a second failure
    /// must stop instead of looping.
    case anisetteIdentity(Int)
    /// GrandSlam answered -29004: the anisette machine identity's
    /// claimed environment does not match what Apple expects
    /// (environment mismatch). Not a credential problem — it
    /// arrives before the password proof is judged — so exactly
    /// one retry with a rotated identity is allowed (see
    /// `AppleIDProvisioner.maxEnvironmentMismatchRetries`); a
    /// second rejection surfaces as this error.
    case environmentMismatch(Int)
    /// GrandSlam answered -20970. That code's meaning is not
    /// verified anywhere in this repository or in the signing
    /// feasibility notes, so it is carried honestly as an
    /// unclassified Apple rejection code: never retried
    /// automatically, and never described to the user as a
    /// specific cause.
    case unclassifiedRejection(Int, String)
    case twoFactorRejected
    case anisette(String)
    case grandSlam(Int, String)
    case developer(Int, String)
    case http(Int)
    case invalidResponse
    case noPersonalTeam
    case certificateLimit
    case appIDLimit
    /// Several teams and no installed/preferred match, and
    /// no chooser was supplied (or the choice was cancelled).
    case teamChoiceRequired
}

public enum TwoFactorKind: Sendable {
    case trustedDevice
    case sms(String)
}

/// Persisted anisette identity. Contains no Apple ID credential: the
/// identifier and adi.pb blob only prove a provisioned virtual machine to
/// GrandSlam. Store it with the account material, never in logs.
public struct AnisetteState: Codable, Sendable, Equatable {
    public var server: String
    public var identifier: Data
    public var adiPb: Data?
    public var clientInfo: String
    public var userAgent: String
    /// Newer Mac identity adopted after Apple answered -23782 for
    /// the server-reported one. Optional so states persisted by
    /// older builds (without this key) still decode.
    public var clientInfoOverride: String?
    /// Serial number presented as `X-Apple-I-SRL-NO`, when a real
    /// source supplied one. Optional so states persisted by
    /// older builds (without this key) still decode.
    ///
    /// No source exists for this package today: SigningEngine
    /// contains no MobileGestalt / serial-number reader, and the
    /// app-side `SystemDeviceIdentitySource` exposes only product
    /// type, OS version and OS build — no serial number — and is
    /// not visible to this package anyway. No new reading path is
    /// invented here: until a caller can inject a real value this
    /// stays nil and `effectiveSerialNumber` falls back to "0",
    /// exactly what builds before this field sent.
    public var serialNumber: String?

    public var effectiveClientInfo: String { clientInfoOverride ?? clientInfo }

    /// The value actually sent as `X-Apple-I-SRL-NO`: the stored
    /// serial when a real one was supplied, otherwise the
    /// historical fallback "0" (see `serialNumber`).
    public var effectiveSerialNumber: String {
        guard let serialNumber, !serialNumber.isEmpty else { return "0" }
        return serialNumber
    }

    public init(server: String) {
        self.server = server
        self.identifier = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        self.adiPb = nil
        self.clientInfo = ""
        self.userAgent = ""
        self.clientInfoOverride = nil
        self.serialNumber = nil
    }

    public var deviceID: String {
        let b = [UInt8](identifier)
        guard b.count == 16 else { return UUID().uuidString }
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])).uuidString
    }

    public var localUserID: String {
        // X-Apple-I-MD-LU is the uppercase hex SHA-256 of the
        // 16-byte identifier (the shape akd and every public
        // anisette client send); lowercase is a different value
        // to GrandSlam's identity matching.
        SHA256.hash(data: identifier).map { String(format: "%02X", $0) }.joined()
    }
}

extension AppleIDError {
    /// -29004: anisette environment mismatch. Singled out of the
    /// generic GrandSlam bucket so `signInOnce` can apply its
    /// one rotated-identity retry to exactly this code.
    static let environmentMismatchCode = -29004
    /// -20970: meaning unverified (see `unclassifiedRejection`).
    /// Singled out so it is never silently lumped in with a
    /// known cause, and never retried.
    static let unclassifiedRejectionCode = -20970

    static func classifyGrandSlam(code: Int, message: String) -> AppleIDError {
        switch code {
        case -5000, -20101, -22406:
            return .invalidCredentials(code)
        case -23782, -22410, -80009, -80044, -80045, -80046:
            return .anisetteIdentity(code)
        case environmentMismatchCode:
            return .environmentMismatch(code)
        case unclassifiedRejectionCode:
            return .unclassifiedRejection(code, message)
        default:
            return .grandSlam(code, message)
        }
    }
}

public struct AppleIDProvisionResult: Sendable {
    public let archive: Data
    public let archivePassword: String
    public let profiles: [Data]
    public let teamID: String
    public let teamName: String
    /// False when the account's only team is a paid team: the
    /// free-team tunnel limitation must not be claimed for it.
    public let teamIsFree: Bool
    public let state: AnisetteState
    /// Whether the shared App Group was actually assigned.
    /// False is reported, never hidden: the share extension
    /// then has no shared container.
    public let appGroupGranted: Bool
}

/// One Apple Developer team on the signed-in account.
public struct AppleTeam: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let isFree: Bool
    public init(id: String, name: String, isFree: Bool) {
        self.id = id
        self.name = name
        self.isFree = isFree
    }
}

/// Team choice policy. Priority: an explicit user choice,
/// then the team that signed the currently installed copy
/// (renewal must stay on that team), then a lone team.
/// Multiple teams with no match need the user's pick; a free
/// team is never preferred just for being free, because that
/// silently downgrades a paid install's capabilities.
public enum AppleTeamSelection {
    public static func select(teams: [AppleTeam], preferredTeamID: String?,
                              installedTeamID: String?) -> AppleTeam? {
        if let preferredTeamID,
           let chosen = teams.first(where: { $0.id == preferredTeamID }) {
            return chosen
        }
        if let installedTeamID,
           let installed = teams.first(where: { $0.id == installedTeamID }) {
            return installed
        }
        return teams.count == 1 ? teams[0] : nil
    }

    /// Bundle identifiers worth requesting from a team. A
    /// free personal team is never granted packet-tunnel, so
    /// registering the tunnel App ID only burns its weekly
    /// App ID quota; the Free package does not contain it.
    public static func requestableBundleIDs(_ bundleIDs: [String],
                                            teamIsFree: Bool) -> [String] {
        teamIsFree
            ? bundleIDs.filter { $0 != SigningPolicy.tunnelID }
            : bundleIDs
    }
}

// MARK: - Small helpers

enum ApplePlist {
    static func parse(_ data: Data) throws -> [String: Any] {
        guard data.count <= 8 << 20,
              let value = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = value as? [String: Any] else { throw AppleIDError.invalidResponse }
        return dict
    }

    static func data(_ dict: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }
}

func sha256(_ parts: Data...) -> Data {
    var hasher = SHA256()
    for part in parts { hasher.update(data: part) }
    return Data(hasher.finalize())
}

func hmacSHA256(key: Data, message: Data) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
}

/// PBKDF2-HMAC-SHA256 with a 32-byte output (single block), as GrandSlam's
/// s2k password derivation requires.
func pbkdf2SHA256(password: Data, salt: Data, iterations: Int) -> Data {
    var block = salt
    block.append(contentsOf: [0, 0, 0, 1])
    var u = hmacSHA256(key: password, message: block)
    var result = u
    for _ in 1..<max(1, iterations) {
        u = hmacSHA256(key: password, message: u)
        for i in result.indices { result[i] ^= u[i] }
    }
    return result
}

private final class SameHostRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Never carry identity headers to a different host.
        completionHandler(request.url?.host == task.originalRequest?.url?.host ? request : nil)
    }
}

/// One ephemeral session per request: GrandSlam's edge answers at most two
/// requests per keep-alive connection and then returns an HTML 503, and a
/// fresh session also keeps cookies and credentials from pooling.
func appleRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForRequest = 45
    let session = URLSession(configuration: config, delegate: SameHostRedirects(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, data.count <= 8 << 20 else {
        throw AppleIDError.invalidResponse
    }
    return (data, http)
}

// MARK: - Anisette v3

/// Reference type so one headers provider can serve every request in a
/// flow. State is only mutated from that flow's serial execution.
public final class AnisetteClient: @unchecked Sendable {
    var state: AnisetteState
    let onState: @Sendable (AnisetteState) -> Void

    init(state: AnisetteState, onState: @escaping @Sendable (AnisetteState) -> Void) {
        self.state = state
        self.onState = onState
    }

    /// Fresh one-time anisette headers for a single Apple request.
    func provider() -> @Sendable () async throws -> [String: String] {
        { try await self.headers() }
    }

    public static let defaultServers = [
        "https://mac-ani.jkcoxson.com",
        "https://new.ani.sidestore.io",
        "https://ani3.stikstore.app",
    ]

    var baseURL: URL? {
        guard let url = URL(string: state.server), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    func fetchClientInfo() async throws {
        guard let base = baseURL else { throw AppleIDError.invalidServer }
        var request = URLRequest(url: base.appendingPathComponent("v3/client_info"))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, http) = try await appleRequest(request)
        guard http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = json["client_info"] as? String, !info.isEmpty, info.count <= 512,
              let agent = json["user_agent"] as? String, !agent.isEmpty, agent.count <= 512 else {
            throw AppleIDError.anisette("client_info HTTP \(http.statusCode)")
        }
        // Since 2026-10 Apple rejects anisette whose claimed platform does
        // not match the ADI that produced it (-80045), and refuses Xcode
        // tokens for Android claims (-80046). Only accept identities that
        // claim a Mac or Windows machine, and always send exactly the
        // client_info/user_agent pair the server reports.
        let lowered = info.lowercased()
        guard lowered.contains("mac") || lowered.contains("windows") else {
            throw AppleIDError.anisette("unsupported client_info platform")
        }
        // GrandSlam's edge drops (HTTP 503, before any credential
        // check) requests whose client_info names com.apple.dt.Xcode;
        // public servers still hand out that stale token. Report akd,
        // the daemon that really makes these requests on a Mac. Only
        // the app token changes, never the claimed platform, so the
        // ADI/platform match Apple checks (-80045) is untouched.
        let sanitizedInfo = AnisetteClient.sanitizedClientInfo(info)
        if state.clientInfo != sanitizedInfo || state.userAgent != agent {
            state.clientInfo = sanitizedInfo
            state.userAgent = agent
            state.adiPb = nil
            onState(state)
        }
    }

    /// Headers every Apple request carries. `otp` adds the one-time
    /// anisette values; provisioning requests go without them.
    func metaHeaders(otp: [String: String]? = nil) -> [String: String] {
        var headers = [
            "X-MMe-Client-Info": state.effectiveClientInfo,
            "User-Agent": state.userAgent,
            "X-Apple-I-MD-LU": state.localUserID,
            "X-Mme-Device-Id": state.deviceID,
            "X-Apple-I-Client-Time": ISO8601DateFormatter().string(from: Date()),
            "X-Apple-Locale": "en_US",
            "X-Apple-I-TimeZone": "UTC",
            // From the identity state, not an unconditional
            // literal: a real serial supplied through
            // `AnisetteState.serialNumber` is sent as-is; with no
            // source (the case today) it falls back to "0".
            "X-Apple-I-SRL-NO": state.effectiveSerialNumber,
            // GrandSlam's edge rejects text/x-xml-plist on the provisioning
            // host and application/x-xml-plist on the sign-in host;
            // text/xml is accepted by both (observed 2026-10-30).
            "Content-Type": "text/xml",
            "Accept": "*/*",
            "Connection": "close",
        ]
        if let otp { for (key, value) in otp { headers[key] = value } }
        return headers
    }

    /// Identity presented after -23782: same class of Mac the
    /// public servers describe, on a macOS version Apple accepts
    /// (10.13+ required), spelled "Mac OS X" as Apple's own akd
    /// sends it. Only adopted after Apple asks for it, so accounts
    /// that sign in with the server identity are never switched.
    static let modernClientInfo =
        "<MacBookPro13,3> <Mac OS X;13.6.7;22G720> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"

    static func sanitizedClientInfo(_ info: String) -> String {
        info.replacingOccurrences(
            of: #"com\.apple\.dt\.Xcode/[^)\s>]+"#,
            with: "com.apple.akd/1.0", options: .regularExpression)
    }

    /// True when the claimed Mac system is older than 10.13, the
    /// floor -23782 enforces (public servers report 10.12.6).
    static func isLegacyMacClientInfo(_ info: String) -> Bool {
        let fields = info.split(separator: ";")
        guard fields.count >= 2 else { return false }
        let system = fields[0].lowercased()
        guard system.contains("mac") else { return false }
        let version = fields[1].split(separator: ".").map { Int($0) ?? -1 }
        guard version.count >= 2, version[0] >= 0, version[1] >= 0 else { return false }
        return version[0] < 10 || (version[0] == 10 && version[1] < 13)
    }

    /// Adopt the modern Mac identity and persist it, so renewals
    /// keep using it. The adi.pb/identifier pair is kept: it is
    /// bound to this provisioned identity, and reprovisioning on
    /// the same server would only reproduce the rejected claim.
    func adoptModernIdentity() {
        guard state.clientInfoOverride != Self.modernClientInfo else { return }
        state.clientInfoOverride = Self.modernClientInfo
        onState(state)
    }

    /// Fresh anisette identity for -22410 (identity/device
    /// mismatch): new identifier, reprovision on next headers().
    /// The adopted modern claim, if any, is kept.
    func resetIdentity() {
        state.identifier = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        state.adiPb = nil
        onState(state)
    }

    /// Rotated identity for -29004 (environment mismatch): a new
    /// one-time identifier and a fresh provisioning on the next
    /// headers() call, so the retry presents a different machine
    /// identity instead of resending the rejected one. The serial
    /// follows the state policy (`AnisetteState.serialNumber`): a
    /// real serial, when one was supplied, belongs to the device
    /// rather than to this one-time identity and is kept; with no
    /// source it stays unset and the "0" fallback applies. No
    /// serial value is invented here. The adopted modern claim,
    /// if any, is kept.
    func rotateIdentity() {
        state.identifier = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        state.adiPb = nil
        onState(state)
    }

    /// Servers to try for one headers fetch, in order. A server
    /// the user picked from the built-in list fails over to the
    /// remaining built-in servers (a dead public anisette must
    /// not dead-end sign-in); a custom server is used alone, so
    /// a self-hosted identity is never silently replaced by a
    /// public one. Failover only happens at the anisette stage,
    /// before any credential reaches GrandSlam.
    static func failoverOrder(current: String,
                              defaults: [String] = AnisetteClient.defaultServers) -> [String] {
        guard defaults.contains(current) else { return [current] }
        return [current] + defaults.filter { $0 != current }
    }

    func headers() async throws -> [String: String] {
        let order = Self.failoverOrder(current: state.server)
        var lastError: Error = AppleIDError.invalidServer
        for (index, server) in order.enumerated() {
            if index > 0 {
                // The adi.pb/client identity belong to the server
                // that provisioned them; a new server reprovisions
                // from the same identifier. The adopted modern
                // claim, if any, is kept.
                state.server = server
                state.adiPb = nil
                state.clientInfo = ""
                state.userAgent = ""
                onState(state)
            }
            do {
                return try await headersFromCurrentServer()
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func headersFromCurrentServer() async throws -> [String: String] {
        try await fetchClientInfo()
        if state.adiPb == nil { try await provision() }
        do {
            return try await fetchHeaders()
        } catch AppleIDError.anisette(let message) where message.contains("-45061") {
            // Server no longer recognises this identity: reprovision once.
            state.adiPb = nil
            onState(state)
            try await provision()
            return try await fetchHeaders()
        }
    }

    private func fetchHeaders() async throws -> [String: String] {
        guard let base = baseURL, let adiPb = state.adiPb else { throw AppleIDError.invalidServer }
        var request = URLRequest(url: base.appendingPathComponent("v3/get_headers"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "identifier": state.identifier.base64EncodedString(),
            "adi_pb": adiPb.base64EncodedString(),
        ])
        let (data, http) = try await appleRequest(request)
        guard http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppleIDError.anisette("get_headers HTTP \(http.statusCode)")
        }
        if json["result"] as? String == "GetHeadersError" {
            throw AppleIDError.anisette(String((json["message"] as? String ?? "get_headers").prefix(160)))
        }
        var otp: [String: String] = [:]
        for key in ["X-Apple-I-MD", "X-Apple-I-MD-M", "X-Apple-I-MD-RINFO"] {
            guard let value = json[key] as? String, !value.isEmpty, value.count <= 4096 else {
                throw AppleIDError.anisette("get_headers missing \(key)")
            }
            otp[key] = value
        }
        return metaHeaders(otp: otp)
    }

    /// Provisions a dedicated anisette identity through the server's
    /// websocket, relaying Apple's machine-provisioning exchange. The
    /// server sees only this virtual identity, never the Apple ID.
    private func provision() async throws {
        guard let base = baseURL, var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw AppleIDError.invalidServer
        }
        components.scheme = "wss"
        components.path = (components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path)
            + "/v3/provisioning_session"
        guard let socketURL = components.url else { throw AppleIDError.invalidServer }
        let bag = try await GrandSlam.urlBag(headers: { self.metaHeaders() })
        guard let start = bag["midStartProvisioning"], let finish = bag["midFinishProvisioning"] else {
            throw AppleIDError.invalidResponse
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let socket = session.webSocketTask(with: socketURL)
        socket.resume()
        defer { socket.cancel(with: .goingAway, reason: nil) }
        for _ in 0..<8 {
            try Task.checkCancellation()
            let message = try await socket.receive()
            let text: String
            switch message {
            case .string(let value): text = value
            case .data(let value): text = String(decoding: value, as: UTF8.self)
            @unknown default: throw AppleIDError.invalidResponse
            }
            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let result = json["result"] as? String else { throw AppleIDError.invalidResponse }
            switch result {
            case "GiveIdentifier":
                try await socket.send(.string(jsonText(["identifier": state.identifier.base64EncodedString()])))
            case "GiveStartProvisioningData":
                let response = try await GrandSlam.plistPost(start, body: ["Header": [:], "Request": [:]],
                                                             headers: { self.metaHeaders() })
                guard let spim = (response["Response"] as? [String: Any])?["spim"] as? String
                        ?? response["spim"] as? String else { throw AppleIDError.invalidResponse }
                try await socket.send(.string(jsonText(["spim": spim])))
            case "GiveEndProvisioningData":
                guard let cpim = json["cpim"] as? String else { throw AppleIDError.invalidResponse }
                let response = try await GrandSlam.plistPost(
                    finish, body: ["Header": [:], "Request": ["cpim": cpim]],
                    headers: { self.metaHeaders() })
                let inner = (response["Response"] as? [String: Any]) ?? response
                guard let ptm = inner["ptm"] as? String, let tk = inner["tk"] as? String else {
                    throw AppleIDError.invalidResponse
                }
                try await socket.send(.string(jsonText(["ptm": ptm, "tk": tk])))
            case "ProvisioningSuccess":
                guard let encoded = json["adi_pb"] as? String,
                      let adiPb = Data(base64Encoded: encoded), !adiPb.isEmpty, adiPb.count <= 1 << 20 else {
                    throw AppleIDError.invalidResponse
                }
                state.adiPb = adiPb
                onState(state)
                return
            default:
                let detail = (json["message"] as? String) ?? result
                throw AppleIDError.anisette(String(detail.prefix(160)))
            }
        }
        throw AppleIDError.anisette("provisioning did not finish")
    }

    private func jsonText(_ object: [String: String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - GrandSlam SRP

enum SRP {
    // RFC 5054 2048-bit group, generator 2: the group GrandSlam uses.
    static let modulusHex =
        "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B225" +
        "14A087982E3404DDEF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B" +
        "0BFF5CB6F406B7EDEE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A" +
        "69163FA8FD24CF5F83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C" +
        "32905E462E36CE3BE39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE" +
        "15D2261898FA051015728E5A8AACAA68FFFFFFFFFFFFFFFF"
    static var modulus: Data { Data(hex: modulusHex) }
    static let generator = Data([2])

    static func padded(_ data: Data) -> Data {
        data.count >= 256 ? data : Data(repeating: 0, count: 256 - data.count) + data
    }

    static func multiplier() -> Data {
        sha256(padded(modulus), padded(generator))
    }

    /// s2k derivation: PBKDF2-HMAC-SHA256 over SHA256(password)
    /// (s2k_fo feeds the lowercase hex digest instead), giving P,
    /// then x = SHA256(salt || SHA256(":" || P)). The inner
    /// hash is corecrypto's noUsernameInX form — textbook SRP
    /// hashes "username:password", GrandSlam hashes only
    /// ":P". Omitting it (x = SHA256(salt || P)) makes every
    /// M1 proof wrong, so Apple answers -22406 ("enter the
    /// correct password") even for the correct password; that
    /// was the 57000009 login failure.
    static func privateKey(password: String, salt: Data, iterations: Int, protocolName: String = "s2k") -> Data {
        let digest = sha256(Data(password.utf8))
        let input = protocolName == "s2k_fo"
            ? Data(digest.map { String(format: "%02x", $0) }.joined().utf8)
            : digest
        let derived = pbkdf2SHA256(password: input, salt: salt, iterations: iterations)
        return sha256(salt, sha256(Data(":".utf8), derived))
    }

    struct Proof {
        let clientProof: Data
        let sessionKey: Data
        let expectedServerProof: Data
    }

    static func proof(username: String, salt: Data, privateKey x: Data,
                      serverPublic B: Data, privateEphemeral a: Data, publicEphemeral A: Data) throws -> Proof {
        // SRP requires B mod N != 0; a zero or out-of-range B would
        // collapse the shared secret to a known value.
        let paddedB = padded(B)
        guard !B.isEmpty, B.count <= 256, paddedB.contains(where: { $0 != 0 }),
              paddedB.lexicographicallyPrecedes(modulus),
              A.contains(where: { $0 != 0 }) else { throw AppleIDError.invalidResponse }
        guard let verifier = LSModPow(generator, x, modulus) else { throw AppleIDError.invalidResponse }
        let u = sha256(padded(A), padded(B))
        guard u.contains(where: { $0 != 0 }),
              let secret = LSSRPSharedSecret(B, multiplier(), verifier, a, u, x, modulus) else {
            throw AppleIDError.invalidResponse
        }
        // Every group element that is hashed is left-padded to
        // 256 bytes (corecrypto's SRP6a hashing): K = H(PAD(S)),
        // M1 over PAD(A)/PAD(B), M2 over PAD(A). Hashing the
        // minimal-length encoding instead only agrees when the
        // value happens to fill 256 bytes, so roughly 1 in 256
        // attempts per value would fail proof verification.
        let sessionKey = sha256(padded(secret))
        let xor = zip(sha256(padded(modulus)), sha256(padded(generator))).map { $0 ^ $1 }
        let clientProof = sha256(Data(xor), sha256(Data(username.utf8)), salt,
                                 padded(A), padded(B), sessionKey)
        let serverProof = sha256(padded(A), clientProof, sessionKey)
        return Proof(clientProof: clientProof, sessionKey: sessionKey, expectedServerProof: serverProof)
    }
}

extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        self.init(bytes)
    }
}

struct GrandSlamSession {
    let adsid: String
    let idmsToken: String
    let sessionKey: Data
    let cookie: Data
}

enum GrandSlam {
    static let service = URL(string: "https://gsa.apple.com/grandslam/GsService2")!

    static func urlBag(headers: @Sendable () async throws -> [String: String]) async throws -> [String: String] {
        var request = URLRequest(url: service.appendingPathComponent("lookup"))
        for (key, value) in try await headers() { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue(nil, forHTTPHeaderField: "Content-Type")
        let (data, http) = try await appleRequest(request)
        guard http.statusCode == 200 else { throw AppleIDError.http(http.statusCode) }
        let plist = try ApplePlist.parse(data)
        let urls = (plist["urls"] as? [String: Any]) ?? plist
        var result: [String: String] = [:]
        for (key, value) in urls {
            if let value = value as? String, value.hasPrefix("https://") { result[key] = value }
        }
        return result
    }

    static func plistPost(_ urlString: String, body: [String: Any],
                          headers: @Sendable () async throws -> [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: urlString), url.scheme == "https" else {
            throw AppleIDError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (key, value) in try await headers() { request.setValue(value, forHTTPHeaderField: key) }
        request.httpBody = try ApplePlist.data(body)
        let (data, http) = try await appleRequest(request)
        guard http.statusCode == 200 else { throw AppleIDError.http(http.statusCode) }
        return try ApplePlist.parse(data)
    }

    /// `cpd` (client provided data) for one GrandSlam request.
    /// The anisette machine values must ride inside the plist
    /// body as well as in the HTTP headers — that is the shape
    /// akd sends and the identity GrandSlam binds the SRP
    /// session to; headers alone leave the session unbound.
    /// `X-MMe-Client-Info` deliberately stays out: it is the
    /// header identity, and a cpd copy that disagrees with it
    /// is what -80044 rejects. The same fetched header set
    /// feeds both places so the one-time MD values match.
    static func clientProvidedData(headers: [String: String]) -> [String: Any] {
        var cpd: [String: Any] = ["bootstrap": true, "icscrec": true, "pbe": false,
                                  "prkgen": true, "svct": "iCloud",
                                  "loc": headers["X-Apple-Locale"] ?? "en_US"]
        for key in ["X-Apple-I-MD", "X-Apple-I-MD-M", "X-Apple-I-MD-RINFO",
                    "X-Apple-I-MD-LU", "X-Mme-Device-Id"] {
            if let value = headers[key] { cpd[key] = value }
        }
        return cpd
    }

    private static func operation(_ name: String, parameters: [String: Any],
                                  headers: @Sendable () async throws -> [String: String]) async throws -> [String: Any] {
        let fetched = try await headers()
        var request = parameters
        request["o"] = name
        request["cpd"] = clientProvidedData(headers: fetched)
        let response = try await plistPost(service.absoluteString,
                                           body: ["Header": ["Version": "1.0.1"], "Request": request],
                                           headers: { fetched })
        guard let inner = response["Response"] as? [String: Any] else {
            throw AppleIDError.invalidResponse
        }
        if let status = inner["Status"] as? [String: Any],
           let code = (status["ec"] as? NSNumber)?.intValue, code != 0 {
            // A second-factor challenge is not a failure: it
            // arrives with Status.au (and hsc 409) alongside the
            // session data, and the caller branches on it.
            let isSecondFactor = status["au"] as? String != nil
                || (status["hsc"] as? NSNumber)?.intValue == 409
            if !isSecondFactor {
                let message = String(((status["em"] as? String) ?? "").prefix(160))
                throw AppleIDError.classifyGrandSlam(code: code, message: message)
            }
        }
        return inner
    }

    /// Negotiation proof `np` from the complete reply: an HMAC
    /// binding the offered/chosen s2k variant and the `spd`/`sc`
    /// blobs to the session key, so the negotiation cannot be
    /// downgraded in transit. It is not the server proof M2;
    /// comparing `np` against M2 (the old code) rejects every
    /// successful sign-in. Transcript: the `ps` list joined by
    /// commas, then `sp`, then each binary blob framed as a
    /// little-endian length prefix + bytes (absent blobs append
    /// nothing), fields separated by `|`.
    static func negotiationProof(sessionKey: Data, protocols: [String], selected: String,
                                 spd: Data?, sc: Data?) -> Data {
        var transcript = Data((protocols.joined(separator: ",") + "||" + selected + "|").utf8)
        for blob in [spd, sc] {
            if let blob {
                let length = UInt32(blob.count)
                transcript.append(contentsOf: [UInt8(length & 0xff),
                                               UInt8((length >> 8) & 0xff),
                                               UInt8((length >> 16) & 0xff),
                                               UInt8((length >> 24) & 0xff)])
                transcript.append(blob)
            }
            transcript.append(Data("|".utf8))
        }
        let key = hmacSHA256(key: sessionKey, message: Data("HMAC key:".utf8))
        return hmacSHA256(key: key, message: sha256(transcript))
    }

    /// SRP sign-in. Returns the session plus whether a second factor is
    /// still required (`au` in the complete response).
    static func signIn(username: String, password: String,
                       headers: @Sendable () async throws -> [String: String]) async throws -> (GrandSlamSession, String?) {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var ephemeral = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        while ephemeral.allSatisfy({ $0 == 0 }) {
            ephemeral = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
        }
        guard let publicEphemeral = LSModPow(SRP.generator, ephemeral, SRP.modulus) else {
            throw AppleIDError.invalidResponse
        }
        let offered = ["s2k", "s2k_fo"]
        let initResponse = try await operation("init", parameters: [
            "u": username, "A2k": SRP.padded(publicEphemeral), "ps": offered,
        ], headers: headers)
        guard let salt = initResponse["s"] as? Data, !salt.isEmpty,
              let serverPublic = initResponse["B"] as? Data, !serverPublic.isEmpty,
              let challenge = initResponse["c"] as? String, !challenge.isEmpty,
              let iterations = (initResponse["i"] as? NSNumber)?.intValue,
              (1...1_000_000).contains(iterations),
              let selected = initResponse["sp"] as? String, offered.contains(selected) else {
            throw AppleIDError.invalidResponse
        }
        let x = SRP.privateKey(password: password, salt: salt, iterations: iterations, protocolName: selected)
        let proof = try SRP.proof(username: username, salt: salt, privateKey: x,
                                  serverPublic: serverPublic, privateEphemeral: ephemeral,
                                  publicEphemeral: publicEphemeral)
        let complete = try await operation("complete", parameters: [
            "u": username, "c": challenge, "M1": proof.clientProof,
        ], headers: headers)
        // M2 proves the server derived the same session key;
        // np separately binds the negotiation (see
        // negotiationProof). Verify each against its own value
        // when Apple sends it, before trusting spd.
        if let serverProof = complete["M2"] as? Data, serverProof != proof.expectedServerProof {
            throw AppleIDError.invalidResponse
        }
        guard let encrypted = complete["spd"] as? Data else { throw AppleIDError.invalidResponse }
        if let negotiation = complete["np"] as? Data,
           negotiation != negotiationProof(sessionKey: proof.sessionKey, protocols: offered,
                                           selected: selected, spd: encrypted,
                                           sc: complete["sc"] as? Data) {
            throw AppleIDError.invalidResponse
        }
        let spd = try decryptSessionData(encrypted, sessionKey: proof.sessionKey)
        guard let adsid = spd["adsid"] as? String ?? (spd["dsid"] as? NSNumber)?.stringValue,
              let token = spd["GsIdmsToken"] as? String,
              let sessionKey = spd["sk"] as? Data, sessionKey.count == 32 else {
            throw AppleIDError.invalidResponse
        }
        let cookie = complete["c"] as? Data ?? Data()
        // The second-factor mode rides in Status.au, not at the
        // top level of the response; reading only the top level
        // meant 2FA was never triggered and token exchange
        // failed on every 2FA account.
        let authType = ((complete["Status"] as? [String: Any])?["au"] as? String)
            ?? (complete["au"] as? String)
        return (GrandSlamSession(adsid: adsid, idmsToken: token, sessionKey: sessionKey, cookie: cookie),
                authType)
    }

    static func decryptSessionData(_ encrypted: Data, sessionKey: Data) throws -> [String: Any] {
        let key = hmacSHA256(key: sessionKey, message: Data("extra data key:".utf8))
        let iv = hmacSHA256(key: sessionKey, message: Data("extra data iv:".utf8)).prefix(16)
        guard let plain = LSAES256CBCDecrypt(encrypted, key, Data(iv)) else {
            throw AppleIDError.invalidResponse
        }
        // spd is an XML plist fragment without the outer plist element in
        // some responses; accept both shapes.
        if let parsed = try? ApplePlist.parse(plain) { return parsed }
        let wrapped = Data("<plist version=\"1.0\">".utf8) + plain + Data("</plist>".utf8)
        return try ApplePlist.parse(wrapped)
    }

    static func appTokenChecksum(sessionKey: Data, adsid: String, apps: [String]) -> Data {
        hmacSHA256(key: sessionKey, message: Data(("apptokens" + adsid + apps.joined()).utf8))
    }

    /// Decrypts the `et` blob: 3-byte AAD, 16-byte IV, AES-256-GCM
    /// ciphertext with the tag appended, keyed by the session key.
    static func decryptAppToken(_ encrypted: Data, sessionKey: Data) throws -> [String: Any] {
        guard encrypted.count > 3 + 16 + 16 else { throw AppleIDError.invalidResponse }
        let aad = Data(encrypted.prefix(3))
        let iv = Data(encrypted.dropFirst(3).prefix(16))
        let sealed = encrypted.dropFirst(3 + 16)
        // CryptoKit only accepts 12-byte GCM nonces; Apple's IV is 16
        // bytes, so decryption goes through the OpenSSL bridge.
        guard let plain = LSAES256GCMDecrypt(Data(sealed.dropLast(16)), sessionKey, iv,
                                             aad, Data(sealed.suffix(16))) else {
            throw AppleIDError.invalidResponse
        }
        return try ApplePlist.parse(plain)
    }

    static func xcodeToken(session: GrandSlamSession, headers: @Sendable () async throws -> [String: String]) async throws -> String {
        let app = "com.apple.gs.xcode.auth"
        let response = try await operation("apptokens", parameters: [
            "u": session.adsid, "t": session.idmsToken, "app": [app],
            "c": session.cookie,
            "checksum": appTokenChecksum(sessionKey: session.sessionKey, adsid: session.adsid, apps: [app]),
        ], headers: headers)
        guard let encrypted = response["et"] as? Data else { throw AppleIDError.invalidResponse }
        let tokens = try decryptAppToken(encrypted, sessionKey: session.sessionKey)
        // Shape: {app: {token: "...", expiry: ...}} or {tokens: {...}}.
        let entry = (tokens[app] as? [String: Any])
            ?? ((tokens["tokens"] as? [String: Any])?[app] as? [String: Any])
        guard let token = entry?["token"] as? String, !token.isEmpty else {
            throw AppleIDError.invalidResponse
        }
        return token
    }

    // MARK: Two-factor

    private static func identityHeaders(session: GrandSlamSession,
                                        headers: @Sendable () async throws -> [String: String]) async throws -> [String: String] {
        var result = try await headers()
        let identity = Data("\(session.adsid):\(session.idmsToken)".utf8).base64EncodedString()
        result["X-Apple-Identity-Token"] = identity
        result["X-Apple-App-Info"] = "com.apple.gs.xcode.auth"
        result["Content-Type"] = "text/xml"
        return result
    }

    /// Triggers the trusted-device prompt and/or discovers SMS numbers.
    /// Returns the SMS options Apple offers (empty when trusted-device
    /// verification is the only route).
    static func beginTwoFactor(session: GrandSlamSession,
                               headers: @Sendable () async throws -> [String: String]) async throws -> [(id: Int, label: String)] {
        let identity = try await identityHeaders(session: session, headers: headers)
        var request = URLRequest(url: URL(string: "https://gsa.apple.com/auth/verify/trusteddevice")!)
        for (key, value) in identity { request.setValue(value, forHTTPHeaderField: key) }
        _ = try? await appleRequest(request)
        var smsRequest = URLRequest(url: URL(string: "https://gsa.apple.com/auth")!)
        for (key, value) in try await identityHeaders(session: session, headers: headers) {
            smsRequest.setValue(value, forHTTPHeaderField: key)
        }
        guard let (data, http) = try? await appleRequest(smsRequest), http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let numbers = (json["phoneNumbers"] as? [[String: Any]])
                ?? ((json["trustedPhoneNumbers"] as? [[String: Any]])) else { return [] }
        return numbers.compactMap { entry in
            guard let id = (entry["id"] as? NSNumber)?.intValue else { return nil }
            let label = (entry["numberWithDialCode"] as? String) ?? (entry["obfuscatedNumber"] as? String) ?? "SMS"
            return (id, label)
        }
    }

    static func sendSMS(session: GrandSlamSession, phoneID: Int,
                        headers: @Sendable () async throws -> [String: String]) async throws {
        var request = URLRequest(url: URL(string: "https://gsa.apple.com/auth/verify/phone")!)
        request.httpMethod = "PUT"
        for (key, value) in try await identityHeaders(session: session, headers: headers) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "phoneNumber": ["id": phoneID], "mode": "sms",
        ])
        let (_, http) = try await appleRequest(request)
        guard (200...299).contains(http.statusCode) else { throw AppleIDError.http(http.statusCode) }
    }

    static func submitTwoFactor(session: GrandSlamSession, code: String, phoneID: Int?,
                                headers: @Sendable () async throws -> [String: String]) async throws {
        let trimmed = code.filter(\.isNumber)
        guard trimmed.count == 6 else { throw AppleIDError.twoFactorRejected }
        var request: URLRequest
        if let phoneID {
            request = URLRequest(url: URL(string: "https://gsa.apple.com/auth/verify/phone/securitycode")!)
            request.httpMethod = "POST"
            for (key, value) in try await identityHeaders(session: session, headers: headers) {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "securityCode": ["code": trimmed], "phoneNumber": ["id": phoneID], "mode": "sms",
            ])
        } else {
            request = URLRequest(url: URL(string: "https://gsa.apple.com/grandslam/GsService2/validate")!)
            for (key, value) in try await identityHeaders(session: session, headers: headers) {
                request.setValue(value, forHTTPHeaderField: key)
            }
            request.setValue(trimmed, forHTTPHeaderField: "security-code")
        }
        let (_, http) = try await appleRequest(request)
        guard (200...299).contains(http.statusCode) else { throw AppleIDError.twoFactorRejected }
    }
}

// MARK: - Developer services (Xcode channel)

struct DeveloperServices {
    let adsid: String
    let token: String
    let headers: @Sendable () async throws -> [String: String]

    private func call(_ action: String, parameters: [String: Any]) async throws -> [String: Any] {
        var body = parameters
        body["requestId"] = UUID().uuidString
        body["protocolVersion"] = "QH65B2"
        let url = URL(string: "https://developerservices2.apple.com/services/QH65B2/\(action).action?clientId=XABBG36SBA")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        for (key, value) in try await headers() { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue(adsid, forHTTPHeaderField: "X-Apple-I-Identity-Id")
        request.setValue(token, forHTTPHeaderField: "X-Apple-GS-Token")
        request.setValue("com.apple.gs.xcode.auth", forHTTPHeaderField: "X-Apple-App-Info")
        request.setValue("11.2 (11B41)", forHTTPHeaderField: "X-Xcode-Version")
        request.setValue("text/xml", forHTTPHeaderField: "Content-Type")
        request.setValue("text/xml", forHTTPHeaderField: "Accept")
        request.httpBody = try ApplePlist.data(body)
        let (data, http) = try await appleRequest(request)
        guard http.statusCode == 200 else { throw AppleIDError.http(http.statusCode) }
        let plist = try ApplePlist.parse(data)
        if let code = (plist["resultCode"] as? NSNumber)?.intValue, code != 0 {
            let message = String(((plist["userString"] as? String)
                ?? (plist["resultString"] as? String) ?? "").prefix(200))
            if code == 7460 { throw AppleIDError.certificateLimit }
            if code == 9120 || code == 9412 { throw AppleIDError.appIDLimit }
            throw AppleIDError.developer(code, message)
        }
        return plist
    }

    func teams() async throws -> [AppleTeam] {
        _ = try? await call("viewDeveloper", parameters: [:])
        let response = try await call("listTeams", parameters: [:])
        let entries = (response["teams"] as? [[String: Any]]) ?? []
        let parsed = entries.compactMap { entry -> AppleTeam? in
            guard let id = entry["teamId"] as? String else { return nil }
            let free = (entry["type"] as? String) == "Personal"
                || (entry["isFreeProvisioningTeam"] as? Bool) == true
            return AppleTeam(id: id, name: (entry["name"] as? String) ?? id, isFree: free)
        }
        guard !parsed.isEmpty else { throw AppleIDError.noPersonalTeam }
        return parsed
    }

    /// Read-only listing of the App IDs Apple currently holds
    /// for this team (the `listAppIds` developer-services
    /// action). This is the only source the App ID quota view
    /// may use: counts shown to the user come from this query,
    /// never from a locally assumed number. Apple returns no
    /// expiry for an App ID itself, so `expirationDate` is
    /// populated only when Apple actually sends one.
    func listAppIDs(teamID: String) async throws -> [AppleAppIDRecord] {
        let response = try await call("listAppIds", parameters: ["teamId": teamID])
        let appIDs = (response["appIds"] as? [[String: Any]]) ?? []
        return appIDs.compactMap { entry -> AppleAppIDRecord? in
            guard let identifier = entry["identifier"] as? String,
                  let recordID = entry["appIdId"] as? String else { return nil }
            var expiry: Date?
            if let date = entry["expirationDate"] as? Date { expiry = date }
            return AppleAppIDRecord(identifier: identifier, recordID: recordID,
                                    name: (entry["name"] as? String) ?? identifier,
                                    expirationDate: expiry)
        }.sorted { $0.identifier < $1.identifier }
    }

    func ensureDevice(teamID: String, udid: String, name: String) async throws {
        let response = try await call("listDevices", parameters: ["teamId": teamID])
        let devices = (response["devices"] as? [[String: Any]]) ?? []
        if devices.contains(where: { ($0["deviceNumber"] as? String)?.uppercased() == udid.uppercased() }) {
            return
        }
        _ = try await call("addDevice", parameters: [
            "teamId": teamID, "deviceNumber": udid, "name": name, "platform": "ios",
        ])
    }

    /// Returns the App ID record id for an explicit bundle identifier,
    /// registering it when needed. Free teams are limited to a handful of
    /// App IDs per week; Apple reports that as an error we surface.
    func ensureAppID(teamID: String, bundleID: String, name: String) async throws -> String {
        let response = try await call("listAppIds", parameters: ["teamId": teamID])
        let appIDs = (response["appIds"] as? [[String: Any]]) ?? []
        if let existing = appIDs.first(where: { ($0["identifier"] as? String) == bundleID }),
           let id = existing["appIdId"] as? String {
            return id
        }
        let created = try await call("addAppId", parameters: [
            "teamId": teamID, "identifier": bundleID, "name": name,
        ])
        guard let id = (created["appId"] as? [String: Any])?["appIdId"] as? String else {
            throw AppleIDError.invalidResponse
        }
        return id
    }

    func ensureAppGroup(teamID: String, identifier: String, name: String) async throws -> String {
        let response = try await call("listApplicationGroups", parameters: ["teamId": teamID])
        let groups = (response["applicationGroupList"] as? [[String: Any]]) ?? []
        if let existing = groups.first(where: { ($0["identifier"] as? String) == identifier }),
           let group = existing["applicationGroup"] as? String {
            return group
        }
        let created = try await call("addApplicationGroup", parameters: [
            "teamId": teamID, "identifier": identifier, "name": name,
        ])
        guard let group = (created["applicationGroup"] as? [String: Any])?["applicationGroup"] as? String else {
            throw AppleIDError.invalidResponse
        }
        return group
    }

    func assignAppGroup(teamID: String, group: String, appID: String) async throws {
        _ = try await call("assignApplicationGroupToAppId", parameters: [
            "teamId": teamID, "applicationGroups": group, "appIdId": appID,
        ])
    }

    /// Requests a development certificate for a locally generated CSR.
    /// Free teams may hold one development certificate; when Apple refuses
    /// because one already exists, the caller must not silently revoke it
    /// (that would break apps signed elsewhere), so the error surfaces.
    func certificate(teamID: String, csrPEM: Data) async throws -> Data {
        let response = try await call("submitDevelopmentCSR", parameters: [
            "teamId": teamID,
            "csrContent": String(decoding: csrPEM, as: UTF8.self),
            "machineId": UUID().uuidString,
            "machineName": "LilaShift",
        ])
        guard let cert = response["certRequest"] as? [String: Any],
              let content = cert["certContent"] as? Data, !content.isEmpty else {
            throw AppleIDError.invalidResponse
        }
        return content
    }

    func profile(teamID: String, appID: String) async throws -> Data {
        let response = try await call("downloadProvisioningProfile", parameters: [
            "teamId": teamID, "appIdId": appID,
        ])
        guard let profile = response["provisioningProfile"] as? [String: Any],
              let content = profile["encodedProfile"] as? Data, !content.isEmpty else {
            throw AppleIDError.invalidResponse
        }
        return content
    }
}

/// One App ID as Apple currently reports it for a team.
/// `expirationDate` is nil unless Apple returned one: App IDs
/// themselves carry no expiry in the developer-services
/// response (the 7-day lifetime belongs to profiles), and a
/// missing value must be shown as unknown, never invented.
public struct AppleAppIDRecord: Sendable, Equatable, Identifiable {
    public let identifier: String
    public let recordID: String
    public let name: String
    public let expirationDate: Date?
    public var id: String { recordID }
    public init(identifier: String, recordID: String, name: String, expirationDate: Date?) {
        self.identifier = identifier
        self.recordID = recordID
        self.name = name
        self.expirationDate = expirationDate
    }
}

// MARK: - Orchestration

public enum AppleIDProvisioner {
    /// Hard cap on rotated-identity retries after a -29004
    /// environment-mismatch rejection: exactly one. A second
    /// rejection surfaces as-is; rotating identities in a loop
    /// against GrandSlam only risks locking the account.
    static let maxEnvironmentMismatchRetries = 1
    /// Full free-account flow: anisette headers, SRP sign-in, optional
    /// two-factor, Xcode token, personal team, device registration,
    /// certificate and one explicit profile per bundle identifier (with
    /// the shared app group assigned when requested).
    ///
    /// Note on capabilities: Apple does not grant the Network Extension
    /// packet-tunnel entitlement to free personal teams, so a free team
    /// is only asked for the components it can actually authorize
    /// (main app and share extension); that is exactly the Free
    /// package, which signs and renews without a tunnel. Signing a
    /// Full package with free-team profiles still fails the
    /// entitlement policy with `missingCapability` instead of
    /// producing a build whose tunnel cannot start.
    ///
    /// Team choice follows `AppleTeamSelection`: explicit
    /// `preferredTeamID`, then the team that signed the
    /// installed copy, then a lone team, otherwise the
    /// `chooseTeam` callback asks the user mid-flow (no
    /// second sign-in, no free-team preference).
    public static func provision(
        username: String, password: String, deviceUDID: String,
        bundleIDs: [String], appGroup: String?,
        state: AnisetteState,
        existing: (archive: Data, password: String, teamID: String)? = nil,
        preferredTeamID: String? = nil,
        installedTeamID: String? = nil,
        onState: @escaping @Sendable (AnisetteState) -> Void,
        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String,
        chooseTeam: @escaping @Sendable ([AppleTeam]) async throws -> String = { _ in
            throw AppleIDError.teamChoiceRequired
        },
        progress: @escaping @Sendable (String) -> Void
    ) async throws -> AppleIDProvisionResult {
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppleIDError.localValidation("username")
        }
        if password.isEmpty { throw AppleIDError.localValidation("password") }
        if deviceUDID.range(of: #"^([a-fA-F0-9]{40}|[a-fA-F0-9]{8}-[a-fA-F0-9]{16})$"#,
                            options: .regularExpression) == nil {
            throw AppleIDError.localValidation("udid")
        }
        if bundleIDs.isEmpty || !bundleIDs.allSatisfy(SigningPolicy.validID) {
            throw AppleIDError.localValidation("bundleID")
        }
        let anisette = AnisetteClient(state: state, onState: onState)
        let headers = anisette.provider()
        progress("anisette")
        _ = try await headers()
        progress("grandslam")
        // One corrected-identity retry for identity rejections
        // (-23782 old Mac claim, -22410 identity mismatch), which
        // happen before the password proof is judged, and exactly
        // one rotated-identity retry for -29004 (environment
        // mismatch), capped by `maxEnvironmentMismatchRetries`.
        // Credential errors (-22406/-20101) are never retried
        // automatically: repeating them only risks locking the
        // account. -20970 (unclassified) is never retried either:
        // its cause is unverified, so guessing at it with a new
        // identity is not justified.
        var modernTried = anisette.state.clientInfoOverride != nil
        var resetTried = false
        var environmentRetries = 0
        func signInOnce() async throws -> (GrandSlamSession, String?) {
            while true {
                do {
                    return try await GrandSlam.signIn(username: username, password: password,
                                                      headers: headers)
                } catch AppleIDError.anisetteIdentity(-23782) where !modernTried {
                    modernTried = true
                    progress("anisette-modern")
                    anisette.adoptModernIdentity()
                } catch AppleIDError.anisetteIdentity(-22410) where !resetTried {
                    resetTried = true
                    progress("anisette-modern")
                    anisette.resetIdentity()
                } catch AppleIDError.environmentMismatch
                            where environmentRetries < Self.maxEnvironmentMismatchRetries {
                    environmentRetries += 1
                    progress("anisette-rotated")
                    anisette.rotateIdentity()
                }
            }
        }
        var session: GrandSlamSession
        var authTypeValue: String?
        (session, authTypeValue) = try await signInOnce()
        if let authType = authTypeValue, authType.lowercased().contains("secondaryauth") {
            // Status.au values: "trustedDeviceSecondaryAuth" is
            // the trusted-device push; bare "secondaryAuth" is
            // the SMS route. Neither contains the letters "sms".
            let smsOptions = try await GrandSlam.beginTwoFactor(session: session, headers: headers)
            if let sms = smsOptions.first, authType == "secondaryAuth" {
                try await GrandSlam.sendSMS(session: session, phoneID: sms.id, headers: headers)
                let code = try await twoFactor(.sms(sms.label))
                try await GrandSlam.submitTwoFactor(session: session, code: code, phoneID: sms.id,
                                                    headers: headers)
            } else {
                let code = try await twoFactor(.trustedDevice)
                try await GrandSlam.submitTwoFactor(session: session, code: code, phoneID: nil,
                                                    headers: headers)
            }
            // A fresh sign-in after verification returns a session Apple
            // accepts for token exchange on every account shape.
            (session, authTypeValue) = try await signInOnce()
            if let authType = authTypeValue, authType.lowercased().contains("secondaryauth") {
                throw AppleIDError.twoFactorRejected
            }
        }
        progress("token")
        let token = try await GrandSlam.xcodeToken(session: session, headers: headers)
        progress("developer")
        let developer = DeveloperServices(adsid: session.adsid, token: token, headers: headers)
        let teams = try await developer.teams()
        let team: AppleTeam
        if let selected = AppleTeamSelection.select(
            teams: teams, preferredTeamID: preferredTeamID,
            installedTeamID: installedTeamID) {
            team = selected
        } else {
            progress("team")
            let chosenID = try await chooseTeam(teams)
            guard let chosen = teams.first(where: { $0.id == chosenID }) else {
                throw AppleIDError.teamChoiceRequired
            }
            team = chosen
        }
        try await developer.ensureDevice(teamID: team.id, udid: deviceUDID, name: "LilaShift")
        // Free teams hold a single development certificate. Reuse the
        // identity already on this device when it belongs to the same
        // team and is still valid, instead of requesting a new CSR on
        // every renewal and hitting Apple's certificate limit. Nothing
        // is ever revoked silently: revoking would break apps signed
        // with that certificate elsewhere.
        var archive: Data
        var archivePassword: String
        if let existing, existing.teamID == team.id,
           let identity = try? SigningIdentity(archive: existing.archive, password: existing.password),
           identity.validUntil > Date().addingTimeInterval(3600) {
            archive = existing.archive
            archivePassword = existing.password
        } else {
            guard let generated = LSGenerateCSR("LilaShift"),
                  let csr = generated["csr"], let key = generated["key"] else {
                throw AppleIDError.invalidResponse
            }
            let certificate = try await developer.certificate(teamID: team.id, csrPEM: csr)
            archivePassword = Data((0..<24).map { _ in UInt8.random(in: .min ... .max) })
                .base64EncodedString()
            guard let created = LSCreatePKCS12(certificate, key, archivePassword) else {
                throw AppleIDError.invalidResponse
            }
            archive = created
        }
        // Validate the identity locally before anything is saved.
        let identity = try SigningIdentity(archive: archive, password: archivePassword)
        // Only request what this team can authorize: a free
        // team never gets packet-tunnel, so the tunnel App ID
        // is not registered and no tunnel profile is asked for.
        let requestedIDs = AppleTeamSelection.requestableBundleIDs(
            bundleIDs, teamIsFree: team.isFree)
        guard !requestedIDs.isEmpty else { throw AppleIDError.localValidation("bundleID") }
        var groupID: String?
        if let appGroup {
            do {
                groupID = try await developer.ensureAppGroup(teamID: team.id, identifier: appGroup,
                                                             name: "LilaShift")
            } catch {
                // A free team that cannot create the group must
                // not lose login and ordinary signing over it;
                // the missing grant is reported in the result
                // and on the capability page. Paid teams keep
                // the hard failure: their group setup is part
                // of the Full contract.
                guard team.isFree else { throw error }
                groupID = nil
            }
        }
        var profiles: [Data] = []
        for bundleID in requestedIDs {
            let appID = try await developer.ensureAppID(
                teamID: team.id, bundleID: bundleID,
                name: "LilaShift " + (bundleID.split(separator: ".").last.map(String.init) ?? "App")
                    .filter { $0.isLetter || $0.isNumber || $0 == " " })
            if let groupID {
                do {
                    try await developer.assignAppGroup(teamID: team.id, group: groupID, appID: appID)
                } catch {
                    guard team.isFree else { throw error }
                }
            }
            let profile = try await developer.profile(teamID: team.id, appID: appID)
            let parsed = try SigningProfile(data: profile)
            guard parsed.expiration > Date() else { throw SigningFailure.expired }
            // Validate against the package shape being
            // provisioned, read from its component list —
            // never from the team type. A Free package on a
            // paid team needs no tunnel grant; a Full
            // package on a free team passes this import-stage
            // check (allowMissingTunnel) so other apps can
            // still be signed, while the capability check
            // and signing itself stay strict for Full.
            let packageVariant = SigningPolicy.variant(
                componentIDs: Set(bundleIDs)) ?? .full
            try parsed.checkEntitlements(allowMissingTunnel: true,
                                         variant: packageVariant)
            guard parsed.identifier == bundleID, parsed.team == team.id,
                  parsed.certificates.contains(identity.certificate),
                  parsed.provisionsAllDevices
                    || parsed.devices.contains(where: {
                        $0.caseInsensitiveCompare(deviceUDID) == .orderedSame
                      }) else {
                throw SigningFailure.profileMismatch
            }
            profiles.append(profile)
        }
        // The grant is read back from the issued profiles,
        // not assumed from the assignment calls succeeding.
        let granted = appGroup.map { group in
            profiles.allSatisfy {
                (try? SigningProfile(data: $0))?.grantedAppGroups.contains(group) == true
            }
        } ?? false
        return AppleIDProvisionResult(archive: archive, archivePassword: archivePassword,
                                      profiles: profiles, teamID: team.id, teamName: team.name,
                                      teamIsFree: team.isFree,
                                      state: anisette.state, appGroupGranted: granted)
    }
}

extension AppleIDProvisioner {
    /// Read-only App ID quota query for an already saved
    /// account: signs in with the saved anisette state (the
    /// state is only read and reported back through `onState`,
    /// never modified here beyond what sign-in itself does),
    /// exchanges the Xcode token and lists the saved team's
    /// App IDs from Apple. No App ID is registered, no profile
    /// is requested and nothing is revoked. Any failure —
    /// network, two-factor, Apple rejection — throws, so the
    /// caller can show the real error instead of stale or
    /// assumed numbers.
    public static func appIDQuota(
        username: String, password: String, deviceUDID: String,
        teamID: String, state: AnisetteState,
        onState: @escaping @Sendable (AnisetteState) -> Void,
        twoFactor: @escaping @Sendable (TwoFactorKind) async throws -> String
    ) async throws -> (records: [AppleAppIDRecord], teamIsFree: Bool) {
        if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AppleIDError.localValidation("username")
        }
        if password.isEmpty { throw AppleIDError.localValidation("password") }
        let anisette = AnisetteClient(state: state, onState: onState)
        let headers = anisette.provider()
        _ = try await headers()
        var (session, authTypeValue) = try await GrandSlam.signIn(
            username: username, password: password, headers: headers)
        if let authType = authTypeValue, authType.lowercased().contains("secondaryauth") {
            let smsOptions = try await GrandSlam.beginTwoFactor(session: session, headers: headers)
            if let sms = smsOptions.first, authType == "secondaryAuth" {
                try await GrandSlam.sendSMS(session: session, phoneID: sms.id, headers: headers)
                let code = try await twoFactor(.sms(sms.label))
                try await GrandSlam.submitTwoFactor(session: session, code: code, phoneID: sms.id,
                                                    headers: headers)
            } else {
                let code = try await twoFactor(.trustedDevice)
                try await GrandSlam.submitTwoFactor(session: session, code: code, phoneID: nil,
                                                    headers: headers)
            }
            (session, authTypeValue) = try await GrandSlam.signIn(
                username: username, password: password, headers: headers)
            if let authType = authTypeValue, authType.lowercased().contains("secondaryauth") {
                throw AppleIDError.twoFactorRejected
            }
        }
        let token = try await GrandSlam.xcodeToken(session: session, headers: headers)
        let developer = DeveloperServices(adsid: session.adsid, token: token, headers: headers)
        let teams = try await developer.teams()
        guard let team = teams.first(where: { $0.id == teamID }) else {
            throw AppleIDError.teamChoiceRequired
        }
        _ = deviceUDID
        let records = try await developer.listAppIDs(teamID: team.id)
        return (records, team.isFree)
    }
}
