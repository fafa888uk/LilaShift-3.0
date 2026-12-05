// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import XCTest
@testable import NetworkHubCore

final class HubRequestPoolTests: XCTestCase {
    private actor Gate {
        var continuation: CheckedContinuation<Int, Never>?
        private var released: Int?
        func wait() async -> Int {
            if let released { return released }
            return await withCheckedContinuation { continuation = $0 }
        }
        func release(_ value: Int) {
            released = value
            continuation?.resume(returning: value)
            continuation = nil
        }
        var ready: Bool { continuation != nil }
    }

    private final class TestClock: @unchecked Sendable {
        private let lock = NSLock()
        private var time = ContinuousClock.now
        func read() -> ContinuousClock.Instant { lock.withLock { time } }
        func advance(_ amount: Duration) { lock.withLock { time = time.advanced(by: amount) } }
    }

    private let key = "fixture"

    private func awaitCondition(_ condition: () async -> Bool) async -> Bool {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < end {
            if await condition() { return true }
            await Task.yield()
        }
        return false
    }

    func testOneWaiterCancelsWithoutCancellingSharedProducer() async throws {
        let pool = HubRequestPool<String, Int>()
        let gate = Gate(), key = self.key
        let first = Task { try await pool.value(for: key, generation: 1, ttl: .zero) { await gate.wait() } }
        guard await awaitCondition({ await gate.ready }) else {
            first.cancel()
            await gate.release(0)
            return XCTFail("Producer did not start")
        }
        let second = Task { try await pool.value(for: key, generation: 1, ttl: .zero) { -1 } }
        let joined = await awaitCondition { await pool.pendingCount(for: key) == 2 }
        XCTAssertTrue(joined)
        first.cancel()
        let cancelledBeforeRelease = await awaitCondition { await pool.pendingCount(for: key) == 1 }
        XCTAssertTrue(cancelledBeforeRelease)
        await gate.release(17)
        do { _ = try await first.value; XCTFail("Cancelled waiter received data") }
        catch { XCTAssertTrue(error is CancellationError) }
        let shared = try await second.value
        XCTAssertEqual(shared, 17)

        let fresh = try await pool.value(for: key, generation: 1, ttl: .zero) { 18 }
        XCTAssertEqual(fresh, 18, "Zero TTL must not replay a completed transfer")
    }

    func testLastCancellationStopsTheProducerAndAllowsAnImmediateReplacement() async throws {
        let pool = HubRequestPool<String, Int>()
        let cancelled = expectation(description: "producer received cancellation")
        let key = self.key
        let task = Task {
            try await pool.value(for: key, generation: 1, ttl: .seconds(30)) {
                try await withTaskCancellationHandler {
                    try await Task.sleep(for: .seconds(30))
                    return 1
                } onCancel: { cancelled.fulfill() }
            }
        }
        let admitted = await awaitCondition { await pool.pendingCount(for: key) == 1 }
        XCTAssertTrue(admitted)
        task.cancel()
        await fulfillment(of: [cancelled], timeout: 3)
        do { _ = try await task.value; XCTFail("Cancelled waiter received data") }
        catch { XCTAssertTrue(error is CancellationError) }
        let replacement = try await pool.value(for: key, generation: 1, ttl: .seconds(30)) { 2 }
        XCTAssertEqual(replacement, 2)
    }

    func testInvalidationRejectsOldWaitersAndLateCompletionCannotReplaceNewCache() async throws {
        let pool = HubRequestPool<String, Int>()
        let gate = Gate(), key = self.key
        let old = Task { try await pool.value(for: key, generation: 2, ttl: .seconds(30)) { await gate.wait() } }
        guard await awaitCondition({ await gate.ready }) else {
            old.cancel()
            await gate.release(0)
            return XCTFail("Old producer did not start")
        }
        await pool.invalidate(before: 3)
        do { _ = try await old.value; XCTFail("Old generation received data") }
        catch { XCTAssertEqual(error as? HubRequestPoolError, .contextChanged) }
        let current = try await pool.value(for: key, generation: 3, ttl: .seconds(30)) { 3 }
        XCTAssertEqual(current, 3)
        await gate.release(2)
        await pool.invalidate(before: 2) // delayed callback must be ignored
        do {
            _ = try await pool.value(for: key, generation: 2, ttl: .seconds(30)) { 2 }
            XCTFail("Stale caller rolled the generation back")
        } catch { XCTAssertEqual(error as? HubRequestPoolError, .contextChanged) }
        let cached = try await pool.value(for: key, generation: 3, ttl: .seconds(30)) { 99 }
        XCTAssertEqual(cached, 3)
    }

    func testTTLAndEvictionUseMonotonicTimeAndErrorsAreNotCached() async throws {
        let clock = TestClock()
        let pool = HubRequestPool<String, Int>(capacity: 1, now: { clock.read() })
        do {
            _ = try await pool.value(for: key, generation: 1, ttl: .seconds(4)) { throw HubError.httpFailure }
            XCTFail("Unexpected success")
        } catch { XCTAssertEqual(error as? HubError, .httpFailure) }
        let retry = try await pool.value(for: key, generation: 1, ttl: .seconds(4)) { 1 }
        XCTAssertEqual(retry, 1)
        clock.advance(.seconds(3))
        let cached = try await pool.value(for: key, generation: 1, ttl: .seconds(4)) { 2 }
        XCTAssertEqual(cached, 1)
        clock.advance(.seconds(1))
        let expired = try await pool.value(for: key, generation: 1, ttl: .seconds(4)) { 3 }
        XCTAssertEqual(expired, 3)
        _ = try await pool.value(for: "other", generation: 1, ttl: .seconds(4)) { 4 }
        let evicted = try await pool.value(for: key, generation: 1, ttl: .seconds(4)) { 5 }
        XCTAssertEqual(evicted, 5)
    }
}
