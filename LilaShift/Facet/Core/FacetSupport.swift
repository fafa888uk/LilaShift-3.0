// SPDX-License-Identifier: GPL-3.0-only
//
//  FacetSupport.swift
//  Minimal support types the transplanted Facet access/core layer depends on:
//  FacetLog (from Facet v0.2.3 Sources/App/FacetLog.swift, log core only —
//  the LogView/ShareSheet UI was not transplanted) and LineCollector (from
//  Facet v0.2.3 Sources/App/AppModel.swift, verbatim).
//
//  Facet is Copyright (C) 2026 huami, licensed under GPL-3.0.
//  See THIRD_PARTY_NOTICES.md.
//

import Combine
import Foundation
import SwiftUI

@MainActor
final class FacetLog: ObservableObject {
    static let shared = FacetLog()

    @Published private(set) var lines: [String] = []
    private let capacity = 1200
    private var observer: NSObjectProtocol?

    private init() {
        // The hotd0g access layer forwards every step over this notification
        // (connected / bootstrap / carrier / grant / lease …), so the session
        // log reads like GestaltX's [worse_query] lines.
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("CardFace.access.log"),
            object: nil,
            queue: nil
        ) { note in
            guard let message = note.userInfo?["message"] as? String else { return }
            FacetLog.shared.append("[hotd0g] \(message)")
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// Append one line from any thread.
    nonisolated func append(_ text: String) {
        let line = "[\(Self.formatter.string(from: .now))] \(text)"
        Task { @MainActor in
            self.lines.append(line)
            if self.lines.count > self.capacity {
                self.lines.removeFirst(self.lines.count - self.capacity)
            }
        }
    }

    func clear() { lines.removeAll() }

    var text: String { lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n") }
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private let tag: String

    init(tag: String = "facet") { self.tag = tag }

    func add(_ line: String) {
        lock.lock(); lines.append(line); lock.unlock()
        NSLog("[Facet] %@", line)
        FacetLog.shared.append("[\(tag)] \(line)")
    }

    var snapshot: [String] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }
}
