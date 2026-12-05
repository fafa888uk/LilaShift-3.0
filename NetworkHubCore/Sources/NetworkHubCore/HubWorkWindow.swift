// SPDX-License-Identifier: GPL-3.0-only

/// Runs an existing finite workload with a sliding concurrency limit.
/// Results are in completion order. Cancellation stops admitting new inputs
/// and returns the outcomes already collected; callers decide whether to
/// persist completed work. In-flight operations must cooperate with cancellation.
public enum HubWorkWindow {
    public static func collect<Input: Sendable, Output: Sendable>(
        _ inputs: ArraySlice<Input>, limit: Int,
        operation: @escaping @Sendable (Input) async -> Output
    ) async -> [Output] {
        await withTaskGroup(of: Output.self, returning: [Output].self) { group in
            var pending = inputs.makeIterator()
            for _ in 0..<min(max(1, limit), inputs.count) {
                guard let input = pending.next(),
                      group.addTaskUnlessCancelled(operation: { await operation(input) }) else { break }
            }
            var completed: [Output] = []
            completed.reserveCapacity(inputs.count)
            while !Task.isCancelled, let result = await group.next() {
                guard !Task.isCancelled else { break }
                completed.append(result)
                if let input = pending.next() {
                    _ = group.addTaskUnlessCancelled { await operation(input) }
                }
            }
            if Task.isCancelled { group.cancelAll() }
            return completed
        }
    }
}
