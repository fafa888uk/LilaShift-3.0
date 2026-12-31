// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct DeviceAccessLease: Sendable {
    let acquire: @Sendable () throws -> Int64
    let release: @Sendable (Int64) -> Void

    enum Failure: Error, Equatable { case denied }

    func withAccess<T>(_ operation: () throws -> T) throws -> T {
        let handle = try acquire()
        guard handle >= 0 else { throw Failure.denied }
        defer { release(handle) }
        return try operation()
    }
}
