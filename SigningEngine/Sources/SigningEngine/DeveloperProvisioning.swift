// SPDX-License-Identifier: GPL-3.0-only
import CryptoKit
import Foundation

/// Apple Developer team provisioning. A Sign in with Apple token does not
/// grant Certificates, Identifiers & Profiles access. Never request a password.
public struct DeveloperTeam: Codable, Sendable {
    public let issuer: String
    public let keyID: String
    public let deviceUDID: String
    private let privateKeyPEM: String

    /// The four team fields, validated one by one so the UI can
    /// point at the exact field that is wrong instead of one
    /// generic configuration error.
    public enum Field: Sendable, Equatable {
        case issuer, keyID, deviceUDID, privateKey
    }

    public static func isValidDeviceUDID(_ value: String) -> Bool {
        value.range(of: #"^([a-fA-F0-9]{40}|[a-fA-F0-9]{8}-[a-fA-F0-9]{16})$"#,
                    options: .regularExpression) != nil
    }

    public static func isValidTeamKeyPEM(_ value: String) -> Bool {
        (try? P256.Signing.PrivateKey(pemRepresentation: value)) != nil
    }

    /// First invalid field, or nil when all four are usable.
    /// Callers trim whitespace before validating.
    public static func validationError(issuer: String, keyID: String,
                                       deviceUDID: String, privateKeyPEM: String) -> Field? {
        if UUID(uuidString: issuer) == nil { return .issuer }
        if keyID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) == nil { return .keyID }
        if !isValidDeviceUDID(deviceUDID) { return .deviceUDID }
        if !isValidTeamKeyPEM(privateKeyPEM) { return .privateKey }
        return nil
    }

    public init(issuer: String, keyID: String, deviceUDID: String, privateKeyPEM: String) throws {
        guard Self.validationError(issuer: issuer, keyID: keyID,
                                   deviceUDID: deviceUDID, privateKeyPEM: privateKeyPEM) == nil else {
            throw ProvisioningError.configuration
        }
        self.issuer = issuer
        self.keyID = keyID
        self.deviceUDID = deviceUDID
        self.privateKeyPEM = privateKeyPEM
    }

    func token(at now: Date) throws -> String {
        func encode(_ bytes: Data) -> String {
            bytes.base64EncodedString().replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
        }
        let issued = Int(now.timeIntervalSince1970)
        let header = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "typ": "JWT"])
        let payload = try JSONSerialization.data(withJSONObject: ["iss": issuer, "aud": "appstoreconnect-v1",
                                                                  "iat": issued, "exp": issued + 300])
        let input = encode(header) + "." + encode(payload)
        let key = try P256.Signing.PrivateKey(pemRepresentation: privateKeyPEM)
        return input + "." + encode(try key.signature(for: Data(input.utf8)).rawRepresentation)
    }
}

public enum ProvisioningError: Error, Equatable {
    case configuration, device, certificate, bundle, invalidResponse, apple(Int, String)
}

private final class AppleOnly: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct DeveloperProvisioning: Sendable {
    private let team: DeveloperTeam
    public init(team: DeveloperTeam) { self.team = team }

    private struct Row: Decodable {
        let id: String
        let attributes: Fields
        struct Fields: Decodable {
            let identifier: String?
            let certificateContent: String?
            let status: String?
            let udid: String?
            let profileContent: String?
        }
    }
    private struct ListResult: Decodable { let data: [Row] }
    private struct CreationResult: Decodable { let data: Row }
    private struct ResponseError: Decodable {
        struct Issue: Decodable { let code: String }
        let errors: [Issue]
    }

    private func request(_ endpoint: String, query: [String: String] = [:], body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.appstoreconnect.apple.com"
        url.path = "/v1/" + endpoint
        if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let endpointURL = url.url else { throw ProvisioningError.configuration }
        var request = URLRequest(url: endpointURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("Bearer " + (try team.token(at: Date())), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: AppleOnly(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 8 << 20 else { throw ProvisioningError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            let code = (try? JSONDecoder().decode(ResponseError.self, from: data))?.errors.first?.code ?? "UNKNOWN"
            throw ProvisioningError.apple(http.statusCode, String(code.prefix(80)))
        }
        return data
    }

    /// Profile creation is opt-in and scoped to one already registered device.
    /// Do not register hardware, create certificates, revoke profiles or change capabilities.
    public func renewAurora(identity: SigningIdentity, replacing current: SignedReceipt) async throws -> [Data] {
        func list(_ path: String, _ query: [String: String]) async throws -> [Row] {
            let data = try await request(path, query: query)
            return try JSONDecoder().decode(ListResult.self, from: data).data
        }
        // Request profiles for exactly the components the
        // installed package has: a Free install never asks
        // Apple for a tunnel profile it cannot use.
        let componentIDs = Set(current.identifiers.keys)
        guard let variant = SigningPolicy.variant(componentIDs: componentIDs),
              identity.validUntil > current.expiry else { throw SigningFailure.noExtension }
        let devices = try await list("devices", ["filter[udid]": team.deviceUDID, "fields[devices]": "udid,status"])
        guard let device = devices.first(where: {
            $0.attributes.udid?.uppercased() == team.deviceUDID.uppercased() && $0.attributes.status == "ENABLED"
        }) else { throw ProvisioningError.device }
        let certificates = try await list("certificates", ["fields[certificates]": "certificateContent", "limit": "200"])
        guard let certificate = certificates.first(where: { row in
            guard let base64 = row.attributes.certificateContent else { return false }
            return Data(base64Encoded: base64, options: .ignoreUnknownCharacters) == identity.certificate
        }) else { throw ProvisioningError.certificate }
        var bundles: [String: String] = [:]
        for id in componentIDs.sorted() {
            let matches = try await list("bundleIds", ["filter[identifier]": id, "fields[bundleIds]": "identifier"])
            guard let entry = matches.first(where: { $0.attributes.identifier == id }) else { throw ProvisioningError.bundle }
            bundles[id] = entry.id
        }
        var profiles: [Data] = []
        for (id, resourceID) in bundles.sorted(by: { $0.key < $1.key }) {
            let relationships: [String: Any] = [
                "bundleId": ["data": ["type": "bundleIds", "id": resourceID]],
                "certificates": ["data": [["type": "certificates", "id": certificate.id]]],
                "devices": ["data": [["type": "devices", "id": device.id]]]
            ]
            let attributes = ["name": "LilaShift-" + UUID().uuidString, "profileType": "IOS_APP_DEVELOPMENT"]
            let row: [String: Any] = ["type": "profiles", "attributes": attributes, "relationships": relationships]
            let body = try JSONSerialization.data(withJSONObject: ["data": row])
            let data = try await request("profiles", body: body)
            let response = try JSONDecoder().decode(CreationResult.self, from: data)
            guard let base64 = response.data.attributes.profileContent,
                  let bytes = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else {
                throw ProvisioningError.invalidResponse
            }
            let profile = try SigningProfile(data: bytes)
            guard profile.identifier == id, profile.team == current.team, profile.certificates.contains(identity.certificate),
                  min(profile.expiration, identity.validUntil) > current.expiry else { throw SigningFailure.profileMismatch }
            _ = try profile.rights(bundleID: id, variant: variant)
            profiles.append(bytes)
        }
        return profiles
    }
}
