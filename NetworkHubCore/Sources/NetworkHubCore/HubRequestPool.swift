// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public enum HubRequestPoolError: Error, Equatable, Sendable {
    case contextChanged
    case limitReached
}

/// In-flight sharing and a bounded, success-only memory cache. A monotonically
/// increasing generation belongs to the caller's observed network context;
/// a delayed notification or waiter may never roll it back.
public actor HubRequestPool<Key: Hashable & Sendable, Value: Sendable> {
    private struct Flight {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Value, Error>]
    }

    private struct Entry {
        let value: Value
        let expires: ContinuousClock.Instant
    }

    private let capacity: Int
    private let maxInFlight: Int
    private let now: @Sendable () -> ContinuousClock.Instant
    private var generation: UInt64 = 0
    private var flights: [Key: Flight] = [:]
    private var cache: [Key: Entry] = [:]

    public init(
        capacity: Int = 32, maxInFlight: Int = 8,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.capacity = max(0, capacity)
        self.maxInFlight = max(1, maxInFlight)
        self.now = now
    }

    public func invalidate(before next: UInt64) {
        guard next > generation else { return }
        generation = next
        cache.removeAll(keepingCapacity: true)
        let obsolete = flights
        flights.removeAll(keepingCapacity: true)
        for flight in obsolete.values {
            flight.task.cancel()
            for waiter in flight.waiters.values { waiter.resume(throwing: HubRequestPoolError.contextChanged) }
        }
    }

    /// The caller assigns a stable TTL and transport policy per key; equal
    /// keys must represent equivalent requests. A zero TTL only shares work
    /// that is already in flight.
    public func value(
        for key: Key, generation requested: UInt64, ttl: Duration,
        load: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        invalidate(before: requested)
        guard requested == generation else { throw HubRequestPoolError.contextChanged }
        if let entry = cache[key], ttl > .zero, entry.expires > now() { return entry.value }
        cache.removeValue(forKey: key)

        let waiterID = UUID()
        let result: Value = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                guard !Task.isCancelled else { waiter.resume(throwing: CancellationError()); return }
                if flights[key] != nil {
                    flights[key]?.waiters[waiterID] = waiter
                    return
                }
                guard flights.count < maxInFlight else {
                    waiter.resume(throwing: HubRequestPoolError.limitReached)
                    return
                }
                let id = UUID()
                let task = Task.detached { [weak self] in
                    let result: Result<Value, Error>
                    do { result = .success(try await load()) }
                    catch { result = .failure(error) }
                    await self?.finish(key, flightID: id, ttl: ttl, result: result)
                }
                flights[key] = Flight(id: id, task: task, waiters: [waiterID: waiter])
            }
        } onCancel: {
            Task { await self.cancel(key, waiterID: waiterID) }
        }
        try Task.checkCancellation()
        guard requested == generation else { throw HubRequestPoolError.contextChanged }
        return result
    }

    private func cancel(_ key: Key, waiterID: UUID) {
        guard let waiter = flights[key]?.waiters.removeValue(forKey: waiterID) else { return }
        if flights[key]?.waiters.isEmpty == true { flights.removeValue(forKey: key)?.task.cancel() }
        waiter.resume(throwing: CancellationError())
    }

    /// Snapshot used by deterministic tests and diagnostics; no request keys are logged.
    func pendingCount(for key: Key) -> Int { flights[key]?.waiters.count ?? 0 }

    private func finish(_ key: Key, flightID: UUID, ttl: Duration, result: Result<Value, Error>) {
        guard let flight = flights[key], flight.id == flightID else { return }
        flights.removeValue(forKey: key)
        if case let .success(value) = result, capacity > 0, ttl > .zero {
            // At most capacity entries; evict the soonest-expiring entry.
            let instant = now()
            cache = cache.filter { $0.value.expires > instant }
            if cache.count >= capacity, let oldest = cache.min(by: { $0.value.expires < $1.value.expires })?.key {
                cache.removeValue(forKey: oldest)
            }
            cache[key] = Entry(value: value, expires: instant.advanced(by: ttl))
        }
        for waiter in flight.waiters.values { waiter.resume(with: result) }
    }
}
