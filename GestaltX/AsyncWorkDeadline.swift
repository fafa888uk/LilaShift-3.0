// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Resume-once bridge for asynchronous network and parsing work:
/// the work task, the deadline and caller cancellation can race
/// in any order (including finishing before the continuation is
/// installed); exactly one outcome is delivered, later ones are
/// dropped.
private final class DeadlineGate<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var workTask: Task<Void, Never>?
    private var pending: Result<T, Error>?
    private var timer: Task<Void, Never>?
    private var settled = false

    func install(_ continuation: CheckedContinuation<T, Error>, workTask: Task<Void, Never>) {
        lock.lock()
        if let pending {
            self.pending = nil
            lock.unlock()
            workTask.cancel()
            continuation.resume(with: pending)
            return
        }
        self.workTask = workTask
        self.continuation = continuation
        lock.unlock()
    }

    func installTimer(_ timer: Task<Void, Never>) {
        lock.lock()
        if settled { lock.unlock(); timer.cancel(); return }
        self.timer = timer
        lock.unlock()
    }

    func complete(with result: Result<T, Error>) {
        settle(result, cancelWorker: false)
    }

    func expire(with error: Error) {
        settle(.failure(error), cancelWorker: true)
    }

    // The worker may finish before install(). Cancellation must not consume
    // that pending result or leave the continuation suspended indefinitely.
    private func settle(_ result: Result<T, Error>, cancelWorker: Bool) {
        lock.lock()
        guard !settled else { lock.unlock(); return }
        settled = true
        let continuation = self.continuation
        self.continuation = nil
        let task = workTask
        workTask = nil
        let timer = self.timer
        self.timer = nil
        if continuation == nil { pending = result }
        lock.unlock()
        timer?.cancel()
        if cancelWorker { task?.cancel() }
        continuation?.resume(with: result)
    }
}

/// Stop waiting even for an uncooperative lookup. The timed worker must only
/// return data, not publish changes to UI or persistent state on its own.
enum AsyncWorkDeadline {
    static func run<T: Sendable>(
        seconds: TimeInterval, timeout: Error = URLError(.timedOut),
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        guard seconds > 0, seconds.isFinite else { throw timeout }
        let gate = DeadlineGate<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                let worker = Task.detached(priority: Task.currentPriority) {
                    do {
                        try Task.checkCancellation()
                        let value = try await work()
                        try Task.checkCancellation()
                        gate.complete(with: .success(value))
                    } catch { gate.complete(with: .failure(error)) }
                }
                gate.install(continuation, workTask: worker)
                let timer = Task.detached {
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    gate.expire(with: timeout)
                }
                gate.installTimer(timer)
            }
        } onCancel: {
            gate.expire(with: CancellationError())
        }
    }
}
