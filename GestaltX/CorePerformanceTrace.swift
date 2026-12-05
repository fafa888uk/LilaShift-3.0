// SPDX-License-Identifier: GPL-3.0-only
import os

/// Fixed labels only: never interpolate URLs, IPs, paths, document keys or user data.
enum CorePerformanceTrace {
    static let signposter = OSSignposter(subsystem: "com.lilashift.performance", category: "Core")
}
