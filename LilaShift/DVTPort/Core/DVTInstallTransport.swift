// SPDX-License-Identifier: GPL-3.0-only
// Production `DVTInstallTransport` over the idevice FFI
// (task 20261210-1537, FFI surface opened by 20261210-1536).
//
// The transport owns NO connection state of its own: every
// operation borrows the adapter + RSD handshake of the live
// `DVTFFITransport` tunnel (the handles provider is wired in
// `DVTFFITransport.makeInstallTransport()`), opens an AFC or
// InstallationProxy client on them, and frees that client
// when the operation ends. If no tunnel is live the provider
// returns nil and the operation fails with
// `DVTError.invalidArgument` — the pipeline never builds a
// second tunnel behind the session's back.
//
// TIMEOUTS
// --------
// Lookups and single AFC writes are wrapped in a 30 s budget
// (tagged `.rsdHandshake`: they are RSD service round-trips).
// The install/upgrade call itself is NOT wrapped: it reports
// device progress through its callback, which is its liveness
// signal, and the FFI call cannot be interrupted anyway (the
// same caveat `DVTFFIRunner` documents for every FFI call).
// Cancellation is therefore cooperative between stages and
// between upload chunks, never mid-call.
import Foundation
import IDevice

// MARK: - Handle wrappers (freed in deinit, DVTFFI pattern)

final class DVTFFIAFCClient: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { afc_client_free(raw) } }
}

final class DVTFFIInstallationProxyClient: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    deinit { if let raw { installation_proxy_client_free(raw) } }
}

/// An open AFC file. `afc_file_close` CONSUMES the handle
/// (the Rust side reclaims it with Box::from_raw), so close
/// runs at most once and also serves as the deinit path.
final class DVTFFIAFCFile: @unchecked Sendable {
    var raw: OpaquePointer?
    init(raw: OpaquePointer?) { self.raw = raw }
    func close() {
        guard let raw else { return }
        self.raw = nil
        let err = afc_file_close(raw)
        if let err { idevice_error_free(err) }
    }
    deinit { close() }
}

/// Progress sink for the install callback: the C callback is
/// a plain function pointer, so state crosses through an
/// unretained box pointer (the box outlives the call because
/// the FFI call is synchronous on the FFI queue).
private final class DVTInstallProgressBox: @unchecked Sendable {
    let handler: @Sendable (Int) -> Void
    init(handler: @escaping @Sendable (Int) -> Void) { self.handler = handler }
}

private func dvtInstallProgressCallback(
    _ progress: UInt64, _ context: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    let box = Unmanaged<DVTInstallProgressBox>.fromOpaque(context).takeUnretainedValue()
    box.handler(Int(progress))
}

// MARK: - Transport

final class DVTFFIInstallTransport: DVTInstallTransport, @unchecked Sendable {
    /// Borrows the live tunnel's handle wrappers. Returning the
    /// wrappers (not raw pointers) keeps them alive for the
    /// duration of an operation.
    typealias HandlesProvider = @Sendable () -> (adapter: DVTFFIAdapter, handshake: DVTFFIRSDHandshake)?

    private let handlesProvider: HandlesProvider

    init(handlesProvider: @escaping HandlesProvider) {
        self.handlesProvider = handlesProvider
        DVTFFIBridge.configure()
    }

    private func handles() throws -> (adapter: DVTFFIAdapter, handshake: DVTFFIRSDHandshake) {
        guard let pair = handlesProvider() else {
            throw DVTError.invalidArgument
        }
        return pair
    }

    // MARK: Lookup

    func lookupInstalledApp(bundleID: String) async throws -> DVTInstalledAppInfo? {
        let (adapter, handshake) = try handles()
        return try await withDVTTimeoutBudget(seconds: 30, stage: .rsdHandshake) {
            try await DVTFFIRunner.run { () throws -> DVTInstalledAppInfo? in
                let client = try Self.connectInstallProxy(adapter: adapter, handshake: handshake)
                var result: UnsafeMutableRawPointer?
                var resultCount: UInt = 0
                let queryErr = bundleID.withCString { cBundleID -> UnsafeMutablePointer<IdeviceFfiError>? in
                    var ids: [UnsafePointer<CChar>?] = [cBundleID]
                    return ids.withUnsafeBufferPointer { buffer in
                        installation_proxy_get_apps(
                            client.raw, nil, buffer.baseAddress, 1,
                            &result, &resultCount)
                    }
                }
                try dvtThrowIfFFIError(queryErr, stage: .rsdHandshake)
                guard let result, resultCount > 0 else { return nil }
                let nodes = result.assumingMemoryBound(to: plist_t?.self)
                defer { idevice_plist_array_free(nodes, resultCount) }
                for index in 0..<Int(resultCount) {
                    guard let node = nodes[index] else { continue }
                    let foundID = Self.plistString(node, key: "CFBundleIdentifier")
                    guard foundID == bundleID else { continue }
                    return DVTInstalledAppInfo(
                        bundleID: bundleID,
                        version: Self.plistString(node, key: "CFBundleShortVersionString"),
                        build: Self.plistString(node, key: "CFBundleVersion"))
                }
                return nil
            }
        }
    }

    // MARK: AFC staging + upload

    func ensureStagingDirectory() async throws {
        let (adapter, handshake) = try handles()
        try await withDVTTimeoutBudget(seconds: 30, stage: .rsdHandshake) {
            try await DVTFFIRunner.run {
                let client = try Self.connectAFC(adapter: adapter, handshake: handshake)
                let err = DVTInstallPipeline.stagingDirectory.withCString { path in
                    afc_make_directory(client.raw, path)
                }
                // The directory usually already exists; the
                // FFI reports an error for that case too. The
                // upload that follows is the real check, so a
                // mkdir failure is not fatal here.
                if let err { idevice_error_free(err) }
            }
        }
    }

    func uploadPackage(
        from fileURL: URL, to stagingPath: String,
        shouldContinue: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let (adapter, handshake) = try handles()
        let total = try FileManager.default
            .attributesOfItem(atPath: fileURL.path)[.size] as? Int ?? 0
        guard total > 0 else { throw DVTError.invalidArgument }
        try await DVTFFIRunner.run {
            // The file handle is created and used entirely
            // inside the FFI-queue closure (never captured).
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            let client = try Self.connectAFC(adapter: adapter, handshake: handshake)
            var fileRaw: OpaquePointer?
            let openErr = stagingPath.withCString { path in
                afc_file_open(client.raw, path, AfcWrOnly, &fileRaw)
            }
            try dvtThrowIfFFIError(openErr, stage: .rsdHandshake)
            guard let fileRaw else { throw DVTError.invalidArgument }
            let file = DVTFFIAFCFile(raw: fileRaw)
            var written = 0
            var failure: Error?
            while written < total {
                if !shouldContinue() {
                    failure = DVTInstallError.cancelled
                    break
                }
                let chunk = try handle.read(upToCount: DVTInstallPipeline.uploadChunkSize) ?? Data()
                if chunk.isEmpty { break }
                let writeErr = chunk.withUnsafeBytes { raw -> UnsafeMutablePointer<IdeviceFfiError>? in
                    guard let base = raw.baseAddress else { return nil }
                    return afc_file_write(
                        file.raw,
                        base.assumingMemoryBound(to: UInt8.self), UInt(raw.count))
                }
                do {
                    try dvtThrowIfFFIError(writeErr, stage: .rsdHandshake)
                } catch {
                    failure = error
                    break
                }
                written += chunk.count
                progress(Double(written) / Double(total))
            }
            file.close()
            if let failure {
                // Never leave a partial package staged.
                let removeErr = stagingPath.withCString { path in
                    afc_remove_path(client.raw, path)
                }
                if let removeErr { idevice_error_free(removeErr) }
                throw failure
            }
        }
    }

    func removeStagedItem(at path: String) async throws {
        let (adapter, handshake) = try handles()
        try await DVTFFIRunner.run {
            let client = try Self.connectAFC(adapter: adapter, handshake: handshake)
            let err = path.withCString { cPath in
                afc_remove_path(client.raw, cPath)
            }
            try dvtThrowIfFFIError(err, stage: .rsdHandshake)
        }
    }

    // MARK: Install / upgrade

    func installPackage(
        at stagingPath: String, upgrade: Bool,
        progress: @escaping @Sendable (Int) -> Void
    ) async throws {
        let (adapter, handshake) = try handles()
        // No call-layer timeout: the progress callback is the
        // liveness signal (see the file header).
        try await DVTFFIRunner.run {
            let client = try Self.connectInstallProxy(adapter: adapter, handshake: handshake)
            let box = DVTInstallProgressBox(handler: progress)
            let context = Unmanaged.passUnretained(box).toOpaque()
            let err = stagingPath.withCString { path in
                if upgrade {
                    return installation_proxy_upgrade_with_callback(
                        client.raw, path, nil,
                        dvtInstallProgressCallback, context)
                }
                return installation_proxy_install_with_callback(
                    client.raw, path, nil,
                    dvtInstallProgressCallback, context)
            }
            try dvtThrowIfFFIError(err, stage: .rsdHandshake)
        }
    }

    // MARK: FFI plumbing

    private static func connectAFC(
        adapter: DVTFFIAdapter, handshake: DVTFFIRSDHandshake
    ) throws -> DVTFFIAFCClient {
        var raw: OpaquePointer?
        let err = afc_client_connect_rsd(adapter.raw, handshake.raw, &raw)
        try dvtThrowIfFFIError(err, stage: .rsdHandshake)
        guard let raw else { throw DVTError.invalidArgument }
        return DVTFFIAFCClient(raw: raw)
    }

    private static func connectInstallProxy(
        adapter: DVTFFIAdapter, handshake: DVTFFIRSDHandshake
    ) throws -> DVTFFIInstallationProxyClient {
        var raw: OpaquePointer?
        let err = installation_proxy_connect_rsd(adapter.raw, handshake.raw, &raw)
        try dvtThrowIfFFIError(err, stage: .rsdHandshake)
        guard let raw else { throw DVTError.invalidArgument }
        return DVTFFIInstallationProxyClient(raw: raw)
    }

    /// Reads a string value out of a plist dictionary node.
    /// The returned pointer is borrowed from the node (the
    /// plist_ffi contract), so the string is copied out and
    /// the node is never freed here.
    private static func plistString(_ node: plist_t, key: String) -> String? {
        let item = key.withCString { cKey in
            plist_dict_get_item(node, cKey)
        }
        guard let item else { return nil }
        var length: UInt64 = 0
        guard let cString = plist_get_string_ptr(item, &length) else { return nil }
        return String(cString: cString)
    }
}
