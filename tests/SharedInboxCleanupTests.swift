import Foundation
import Darwin
import XCTest
@testable import GestaltX

final class SharedInboxCleanupTests: XCTestCase {
    func testSharedInboxCleanup() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("GestaltX-inbox-cleanup-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let inbox = try SharedPlistInbox(container: root, namespace: "test")
        let bytes = try PropertyListSerialization.data(fromPropertyList: ["CacheExtra": ["fixture": true]], format: .binary, options: 0)
        let now = Date()
        let old = now.addingTimeInterval(-9 * 24 * 60 * 60)
        let published = try inbox.enqueue(bytes, name: "published.plist")
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: inbox.directory.appendingPathComponent(published.id.uuidString).path)
        let recentlyRejected = try inbox.enqueue(bytes, name: "recently-rejected.plist")
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: inbox.directory.appendingPathComponent(recentlyRejected.id.uuidString).path)
        inbox.reject(recentlyRejected)
        let recentRejection = inbox.directory.appendingPathComponent("." + recentlyRejected.id.uuidString + ".rejected")

        func fixture(_ suffix: String, date: Date, name: String? = nil) throws -> URL {
            let url = inbox.directory.appendingPathComponent(name ?? "." + UUID().uuidString + suffix)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            try bytes.write(to: url.appendingPathComponent("document.plist"))
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            return url
        }
        let abandoned = try fixture(".pending", date: old)
        let rejected = try fixture(".rejected", date: old)
        let recent = try fixture(".pending", date: now)
        let unknown = try fixture(".pending", date: old, name: ".not-our-uuid.pending")
        let active = try fixture(".pending", date: old)
        let lease = active.appendingPathComponent(".writer.lock")
        try Data().write(to: lease)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: active.path)
        let outside = root.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        try bytes.write(to: outside.appendingPathComponent("keep.plist"))
        let link = inbox.directory.appendingPathComponent("." + UUID().uuidString + ".pending")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        let badLease = try fixture(".pending", date: old)
        let fifo = badLease.appendingPathComponent(".writer.lock")
        XCTAssert(fifo.withUnsafeFileSystemRepresentation { mkfifo($0!, 0o600) } == 0, "Create a malformed lease fixture")
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: badLease.path)

        let writer = InboxTestLease(at: lease.path)
        try writer.acquire()
        let release = DispatchWorkItem { writer.release() }
        // Break a blocking regression rather than leaving the test hung.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: release)
        defer { release.cancel(); writer.release() }

        // An independently opened descriptor must really be denied the lease.
        // Verify this before attributing the cleanup outcome to the lock.
        let contender = open(lease.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard contender >= 0 else { return XCTFail("Open independent writer descriptor") }
        defer { close(contender) }
        let contended = flock(contender, LOCK_EX | LOCK_NB)
        let lockError = errno
        if contended == 0 { _ = flock(contender, LOCK_UN) }
        XCTAssertEqual(contended, -1)
        XCTAssertEqual(lockError, EWOULDBLOCK)

        let start = ContinuousClock.now
        XCTAssertEqual(inbox.cleanupStaleEntries(now: now), 2)
        XCTAssertLessThan(start.duration(to: .now), .seconds(2), "Housekeeping must not wait on the writer lease")
        XCTAssertFalse(fm.fileExists(atPath: abandoned.path))
        XCTAssertFalse(fm.fileExists(atPath: rejected.path))
        for url in [recent, unknown, active, recentRejection, badLease, link] {
            XCTAssertTrue(fm.fileExists(atPath: url.path), "Preserve \(url.lastPathComponent)")
        }
        XCTAssertEqual(try Data(contentsOf: outside.appendingPathComponent("keep.plist")), bytes)
        XCTAssertEqual(try inbox.read(published), bytes)

        writer.release()
        XCTAssertEqual(inbox.cleanupStaleEntries(now: now), 1)
        XCTAssertFalse(fm.fileExists(atPath: active.path))
        XCTAssertEqual(try inbox.entries().map(\.id), [published.id])

        let inaccessible = try SharedPlistInbox(container: root.appendingPathComponent("not-a-directory"), namespace: "test")
        try Data([0]).write(to: root.appendingPathComponent("not-a-directory"))
        XCTAssertEqual(inaccessible.cleanupStaleEntries(now: now), 0)
        let another = try inbox.enqueue(bytes, name: "after-cleanup.plist")
        XCTAssertEqual(try inbox.read(another), bytes)
    }
}

private final class InboxTestLease: @unchecked Sendable {
    private let path: String
    private let state = NSLock()
    private var descriptor: Int32 = -1

    init(at path: String) { self.path = path }

    func acquire() throws {
        try state.withLock {
            let fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                close(fd)
                throw error
            }
            descriptor = fd
        }
    }

    func release() {
        state.withLock {
            guard descriptor >= 0 else { return }
            close(descriptor)
            descriptor = -1
        }
    }
}
