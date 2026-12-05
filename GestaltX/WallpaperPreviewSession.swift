// SPDX-License-Identifier: GPL-3.0-only
import Combine
import Foundation

/// Serialize bitmap work off the main actor. An inactive page never queues
/// another draw, and cancelled waiters do not enter the bitmap renderer.
private actor WallpaperPreviewWorker {
    static let shared = WallpaperPreviewWorker()

    func render<Frame: Sendable>(_ draw: @Sendable () -> Frame?) -> Frame? {
        guard !Task.isCancelled else { return nil }
        return draw()
    }
}

struct WallpaperPreviewSource: Equatable {
    let primary: UUID
    var secondary: UUID? = nil
    var variant: Bool = false
}

/// One active draw plus one replaceable pending request per visible page.
/// A completed frame may be displayed during a continuous gesture, but a
/// frame for an older image or a previous page visit cannot be published.
@MainActor
final class WallpaperPreviewSession<Frame: Sendable>: ObservableObject {
    @Published private(set) var image: Frame?

    private struct Request {
        let source: WallpaperPreviewSource
        let draw: @Sendable () -> Frame?
    }

    private var source: WallpaperPreviewSource?
    private var pending: Request?
    private var driver: Task<Void, Never>?
    private var generation = UUID()

    func submit(source: WallpaperPreviewSource, draw: @escaping @Sendable () -> Frame?) {
        if self.source != source {
            self.source = source
            if image != nil { image = nil }
        }
        pending = Request(source: source, draw: draw)
        guard driver == nil else { return }
        let ticket = generation
        driver = Task { [weak self] in
            await self?.drain(ticket: ticket)
        }
    }

    func cancel(clearFrame: Bool = false) {
        generation = UUID()
        pending = nil
        driver?.cancel()
        driver = nil
        if clearFrame {
            source = nil
            if image != nil { image = nil }
        }
    }

    private func drain(ticket: UUID) async {
        defer { if generation == ticket { driver = nil } }
        while !Task.isCancelled, generation == ticket, let request = pending {
            pending = nil
            let frame = await WallpaperPreviewWorker.shared.render(request.draw)
            guard !Task.isCancelled, generation == ticket else { return }
            if source == request.source { image = frame }
            // Give related input events a chance to replace pending work.
            // This is a work budget, not a promised display frame rate.
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}
