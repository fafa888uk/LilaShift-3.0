// SPDX-License-Identifier: GPL-3.0-only
import CoreGraphics
import Foundation

enum WallpaperLibraryPreviewQuality: Hashable, Sendable {
    case thumbnail, detail

    var maximumSide: Int { self == .thumbnail ? 512 : 2_048 }
}

struct WallpaperLibraryPreviewRequest: Hashable, Sendable {
    let id: UUID
    let digest: String
    let quality: WallpaperLibraryPreviewQuality
}

/// A single decode lane, with independently cancellable readers and
/// coalescing for identical requests. Waiters come from visible views,
/// never an eager traversal of the entire library.
@MainActor
final class WallpaperLibraryPreviewQueue {
    typealias Loader = @Sendable (WallpaperLibraryPreviewRequest) async throws -> CGImage?
    private typealias Waiter = CheckedContinuation<CGImage?, Error>

    private struct Flight {
        let key: WallpaperLibraryPreviewRequest
        var waiters: [UUID: Waiter]
        let task: Task<Void, Never>
    }

    private let load: Loader
    private var flight: Flight?
    private var waiting: [WallpaperLibraryPreviewRequest: [UUID: Waiter]] = [:]
    private var order: [WallpaperLibraryPreviewRequest] = []

    init(load: @escaping Loader) { self.load = load }

    func pendingReaders(for key: WallpaperLibraryPreviewRequest) -> Int {
        (flight?.key == key ? flight?.waiters.count ?? 0 : 0) + (waiting[key]?.count ?? 0)
    }

    func image(for key: WallpaperLibraryPreviewRequest) async throws -> CGImage? {
        try Task.checkCancellation()
        let id = UUID()
        let image: CGImage? = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                guard !Task.isCancelled else { waiter.resume(throwing: CancellationError()); return }
                if var current = flight, current.key == key, !current.waiters.isEmpty {
                    current.waiters[id] = waiter
                    flight = current
                } else {
                    if waiting[key] == nil { order.append(key) }
                    waiting[key, default: [:]][id] = waiter
                    startNext()
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(key, id: id) }
        }
        try Task.checkCancellation()
        return image
    }

    private func startNext() {
        guard flight == nil, let key = order.first else { return }
        order.removeFirst()
        guard let waiters = waiting.removeValue(forKey: key) else { return }
        let task = Task { [weak self, load] in
            let result: Result<CGImage?, Error>
            do { result = .success(try await load(key)) }
            catch { result = .failure(error) }
            self?.finish(result)
        }
        flight = Flight(key: key, waiters: waiters, task: task)
    }

    private func finish(_ result: Result<CGImage?, Error>) {
        guard let current = flight else { return }
        flight = nil
        for waiter in current.waiters.values { waiter.resume(with: result) }
        startNext()
    }

    private func cancel(_ key: WallpaperLibraryPreviewRequest, id: UUID) {
        if flight?.key == key, let waiter = flight?.waiters.removeValue(forKey: id) {
            if flight?.waiters.isEmpty == true { flight?.task.cancel() }
            // Keep the lane occupied until even a non-cooperative renderer returns.
            waiter.resume(throwing: CancellationError())
        } else if let waiter = waiting[key]?.removeValue(forKey: id) {
            if waiting[key]?.isEmpty == true {
                waiting.removeValue(forKey: key)
                order.removeAll { $0 == key }
            }
            waiter.resume(throwing: CancellationError())
        }
    }
}
