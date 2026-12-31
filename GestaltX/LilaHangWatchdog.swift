// SPDX-License-Identifier: GPL-3.0-only
// Main-thread stall watchdog (fluency audit F-item).
//
// PerformanceMonitor measures labelled work; this watchdog
// measures the thing users actually feel — the main runloop
// failing to answer. A background timer posts a ping to the
// main queue every 100 ms; when a ping's round trip takes at
// least 250 ms, the main thread was stalled for roughly that
// long and the delay is recorded. Records stay in memory on
// this device only: nothing is uploaded, nothing leaves the
// sandbox. Start is idempotent; the watchdog never touches
// the main thread's work, it only observes its latency.
import Foundation

final class LilaHangWatchdog: @unchecked Sendable {
    static let shared = LilaHangWatchdog()

    private let threshold: TimeInterval
    private let interval: TimeInterval
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var pingInFlight = false

    private(set) var stallCount = 0
    private(set) var worstStall: TimeInterval = 0
    private(set) var recentStalls: [TimeInterval] = []

    init(threshold: TimeInterval = 0.25, interval: TimeInterval = 0.1) {
        self.threshold = threshold
        self.interval = interval
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(
            queue: DispatchQueue(label: "com.fafa.lilashift.hang-watchdog", qos: .utility))
        source.schedule(deadline: .now() + interval, repeating: interval)
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume()
        timer = source
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
        pingInFlight = false
    }

    /// A snapshot of the counters, safe to read from any thread.
    func snapshot() -> (count: Int, worst: TimeInterval, recent: [TimeInterval]) {
        lock.lock()
        defer { lock.unlock() }
        return (stallCount, worstStall, recentStalls)
    }

    private func tick() {
        lock.lock()
        if pingInFlight {
            lock.unlock()
            return
        }
        pingInFlight = true
        lock.unlock()
        let sent = DispatchTime.now().uptimeNanoseconds
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let delay = TimeInterval(DispatchTime.now().uptimeNanoseconds - sent) / 1_000_000_000
            self.lock.lock()
            self.pingInFlight = false
            if delay >= self.threshold {
                self.stallCount += 1
                self.worstStall = max(self.worstStall, delay)
                self.recentStalls.append(delay)
                if self.recentStalls.count > 64 {
                    self.recentStalls.removeFirst(self.recentStalls.count - 64)
                }
            }
            self.lock.unlock()
        }
    }
}
