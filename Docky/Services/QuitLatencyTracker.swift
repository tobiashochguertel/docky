//
//  QuitLatencyTracker.swift
//  Docky
//
//  Measures the time from Docky's quit request until an app drops out of
//  the running list, i.e. until the running dot can clear. The clock is
//  injectable so tests can advance time without sleeping.
//

import Foundation

struct QuitLatencyTracker {
    var now: () -> ContinuousClock.Instant = { .now }
    private var requestedAt: [String: ContinuousClock.Instant] = [:]

    mutating func recordRequest(_ bundleIdentifier: String) {
        requestedAt[bundleIdentifier] = now()
    }

    /// Logs the latency for each departed bundle ID that has a pending
    /// request, consuming its entry. Unknown IDs are ignored.
    mutating func reportDeparted(_ departed: Set<String>) {
        for bundleID in departed {
            guard let requested = requestedAt.removeValue(forKey: bundleID) else { continue }
            let ms = requested.duration(to: now()).milliseconds
            DockyLog.write(.info, "quit", "\(bundleID) left running list \(String(format: "%.1f", ms)) ms after quit request")
        }
    }
}
