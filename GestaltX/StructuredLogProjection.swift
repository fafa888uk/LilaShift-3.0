// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os

struct StructuredLogRequest: Equatable, Sendable {
    let snapshot: OperationLogSnapshot
    let filter: StructuredLogFilter
}

/// Transform one captured snapshot on a worker, not in SwiftUI body.
/// Raw session lines never leave this in-memory projection; only structured,
/// redacted entries reach the view and the export path.
struct StructuredLogProjection: Sendable {
    private let snapshot: OperationLogSnapshot
    private let filter: StructuredLogFilter
    private let events: [StructuredLogEntry]
    private let lines: [StructuredLogEntry] // chronological, aligned with snapshot.freeTextLines
    let counts: [StructuredLogLevel: Int]
    let visible: [StructuredLogEntry]

    var total: Int { events.count + lines.count }

    static func build(_ request: StructuredLogRequest, previous: Self?) throws -> Self {
        let trace = CorePerformanceTrace.signposter
        let interval = trace.beginInterval("ProjectStructuredLog", id: trace.makeSignpostID())
        defer { trace.endInterval("ProjectStructuredLog", interval) }

        try Task.checkCancellation()
        let events: [StructuredLogEntry]
        let lines: [StructuredLogEntry]
        if let previous, previous.snapshot == request.snapshot {
            events = previous.events
            lines = previous.lines
        } else {
            let oldEvents: [UUID: StructuredLogEntry] = Dictionary(
                (previous?.events ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            events = try request.snapshot.events.map { event in
                try Task.checkCancellation()
                return oldEvents[event.id] ?? StructuredLogEntry(event: event)
            }

            var reusable: [String: [StructuredLogEntry]] = [:]
            if let previous {
                for (text, line) in zip(previous.snapshot.freeTextLines, previous.lines).reversed() {
                    reusable[text, default: []].append(line)
                }
            }
            lines = try request.snapshot.freeTextLines.map { text in
                try Task.checkCancellation()
                return reusable[text]?.popLast() ?? StructuredLogEntry(sessionLine: text)
            }
        }

        var entries = events
        entries.reserveCapacity(events.count + lines.count)
        entries.append(contentsOf: lines.reversed())
        let visible = try entries.filter {
            try Task.checkCancellation()
            return request.filter.matches($0)
        }
        let counts = previous.flatMap { $0.snapshot == request.snapshot ? $0.counts : nil }
            ?? StructuredLog.countsByLevel(entries)
        return Self(snapshot: request.snapshot, filter: request.filter, events: events, lines: lines,
                    counts: counts, visible: visible)
    }

    func matches(_ request: StructuredLogRequest) -> Bool { snapshot == request.snapshot && filter == request.filter }
}
