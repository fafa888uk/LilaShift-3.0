// SPDX-License-Identifier: GPL-3.0-only
// DVT pairing listener (fix14, 5.1.1, §7 B).
//
// WHY SWIFT OWNS THE LISTENER
// ---------------------------
// The monolithic FFI accept bound its own socket inside Rust,
// so Swift never learned the listening port and never saw the
// device connect (diagnosis D1/D2 were un-loggable by
// construction). The split API (`pairable_host_prepare` +
// `pairable_host_accept_fd`, upstream `ffi/src/pairing_host.rs`,
// already present at the pinned commit) hands the network to
// the caller: Swift binds, publishes, accepts, and hands the
// connected socket to the FFI. This file is the bind/accept
// half; `DVTPairingAdvertiser` is the publish half.
//
// POSIX, NOT NWListener
// ---------------------
// `NWListener` is out: in the simulator its socket creation
// fails (`SO_NECP_LISTENUUID`) while it still reports `.ready`
// — the exact failure that hung Tests #564 for 48 minutes
// (fix12). A BSD socket binds lo0/`0.0.0.0` directly and really
// listens. The accept loop polls (200 ms) instead of blocking
// in `accept()`: closing the listener from another thread is
// the cancel path, and a poll loop makes that deterministic
// rather than relying on `close()` unblocking a blocked
// `accept()` (which POSIX does not guarantee).
//
// CANCELLATION
// ------------
// `close()` sets the closed flag and closes the listening fd;
// a waiting `acceptNext()` then throws `.closed` promptly.
// The accepted socket itself is owned by the caller: Rust
// duplicates the fd in `pairable_host_accept_fd`, so the
// caller closes its own copy after the accept returns.
import Foundation

/// Errors from the pairing listener. `closed` is the normal
/// cancel path (user cancel / countdown expiry closed the
/// listener); `posixError` carries the errno text for a real
/// bind/listen/accept failure (no secret content).
enum DVTPairingListenerError: Error, Sendable {
    case closed
    case posixError(String)
}

/// One accepted device connection: the socket fd to hand to
/// `pairable_host_accept_fd`, plus the peer `IP:port` for the
/// D2 diagnostic event (address only, never content).
struct DVTPairingConnection: Sendable {
    let fd: Int32
    let peerDescription: String
}

/// The pairing listener contract the engine depends on.
/// Tests inject a fake; the live implementation is
/// `DVTPairingListener` below.
protocol DVTPairingListenerProtocol: Sendable {
    /// Binds `0.0.0.0` on an ephemeral port and listens.
    /// Returns the kernel-assigned port (D1). Throws
    /// `DVTError.underlying` on a bind/listen failure.
    func bindAndListen() throws -> UInt16
    /// Waits for one device connection. Throws
    /// `DVTPairingListenerError.closed` when `close()` was
    /// called while waiting (the cancel path).
    func acceptNext() async throws -> DVTPairingConnection
    /// Closes the listener; a waiting `acceptNext()` throws
    /// `.closed`. Idempotent.
    func close()
}

/// A POSIX TCP listener on `0.0.0.0` with an ephemeral port.
/// One instance serves one pairing attempt.
final class DVTPairingListener: DVTPairingListenerProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var listenerFD: Int32 = -1
    private var closed = false

    init() {}

    func bindAndListen() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DVTError.underlying(
                code: 1, subCode: 0,
                message: "pairing listener socket failed: \(errnoDescription())")
        }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr = in_addr(s_addr: inet_addr("0.0.0.0"))
        addr.sin_port = 0 // ephemeral port, chosen by the kernel
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            let detail = errnoDescription()
            Darwin.close(fd)
            throw DVTError.underlying(
                code: 1, subCode: 0,
                message: "pairing listener bind failed: \(detail)")
        }
        guard listen(fd, 1) == 0 else {
            let detail = errnoDescription()
            Darwin.close(fd)
            throw DVTError.underlying(
                code: 1, subCode: 0,
                message: "pairing listener listen failed: \(detail)")
        }
        // Non-blocking: the accept loop polls, so `accept()`
        // never blocks the waiting task.
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &boundLen)
            }
        }
        guard named == 0 else {
            let detail = errnoDescription()
            Darwin.close(fd)
            throw DVTError.underlying(
                code: 1, subCode: 0,
                message: "pairing listener getsockname failed: \(detail)")
        }
        lock.withLock { listenerFD = fd }
        return UInt16(bigEndian: boundAddr.sin_port)
    }

    func acceptNext() async throws -> DVTPairingConnection {
        while true {
            if Task.isCancelled { throw DVTPairingListenerError.closed }
            let (fd, isClosed) = lock.withLock { (listenerFD, closed) }
            if isClosed || fd < 0 { throw DVTPairingListenerError.closed }
            var fds = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&fds, 1, 200)
            if ready > 0, fds.revents & Int16(POLLIN) != 0 {
                var addr = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let accepted = withUnsafeMutablePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        accept(fd, $0, &len)
                    }
                }
                if accepted >= 0 {
                    return DVTPairingConnection(
                        fd: accepted,
                        peerDescription: peerDescription(of: addr))
                }
                // A transient accept error (e.g. the peer went
                // away between poll and accept): keep waiting
                // unless the listener was closed meanwhile.
                if lock.withLock({ closed }) {
                    throw DVTPairingListenerError.closed
                }
                continue
            }
            if ready < 0, errno != EINTR {
                throw DVTPairingListenerError.posixError(
                    "pairing listener poll failed: \(errnoDescription())")
            }
            // Timeout (200 ms) or EINTR: re-check the closed
            // flag and poll again.
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func close() {
        let fd = lock.withLock {
            closed = true
            let fd = listenerFD
            listenerFD = -1
            return fd
        }
        if fd >= 0 { Darwin.close(fd) }
    }

    private func peerDescription(of addr: sockaddr_in) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var copy = addr
        let text = withUnsafePointer(to: &copy.sin_addr) {
            inet_ntop(AF_INET, $0, &buffer, socklen_t(buffer.count))
        }
        let host = text.map { String(cString: $0) } ?? "?"
        let port = UInt16(bigEndian: addr.sin_port)
        return "\(host):\(port)"
    }

    private func errnoDescription() -> String {
        String(cString: strerror(errno))
    }
}
