//
//  QuitLatencyTracker.swift
//  Docky
//
//  Measures the time from Docky's quit request until an app drops out of
//  the running list, i.e. until the running dot can clear. The clock is
//  injectable so tests can advance time without sleeping.
//

import Foundation

/// One measured quit request → departure transition.
struct QuitLatencySample: Equatable, Sendable {
    let bundleIdentifier: String
    let milliseconds: Double
    let outcome: QuitRequestOutcome
    let overBudget: Bool
}

struct QuitLatencyTracker {
    /// A quit should clear the tile's running state within half a second of
    /// the process exiting. Longer means Docky is waiting on something other
    /// than the terminate notification.
    static let budgetMilliseconds: Double = 500

    var now: () -> ContinuousClock.Instant = { .now }
    private struct Pending {
        let requestedAt: ContinuousClock.Instant
        let outcome: QuitRequestOutcome
    }
    private var requestedAt: [String: Pending] = [:]

    mutating func recordRequest(_ bundleIdentifier: String, outcome: QuitRequestOutcome = .polite) {
        requestedAt[bundleIdentifier] = Pending(requestedAt: now(), outcome: outcome)
    }

    /// Logs the latency for each departed bundle ID that has a pending
    /// request, consuming its entry. Unknown IDs are ignored.
    @discardableResult
    mutating func reportDeparted(_ departed: Set<String>) -> [QuitLatencySample] {
        var samples: [QuitLatencySample] = []
        for bundleID in departed {
            guard let pending = requestedAt.removeValue(forKey: bundleID) else { continue }
            let ms = pending.requestedAt.duration(to: now()).milliseconds
            let overBudget = ms > Self.budgetMilliseconds
            let sample = QuitLatencySample(
                bundleIdentifier: bundleID,
                milliseconds: ms,
                outcome: pending.outcome,
                overBudget: overBudget
            )
            samples.append(sample)
            let suffix = overBudget
                ? " SLOW budget=\(Int(Self.budgetMilliseconds))ms"
                : ""
            DockyLog.write(
                .info,
                "quit",
                "\(bundleID) left running list \(String(format: "%.1f", ms)) ms after quit request"
                    + " outcome=\(pending.outcome.rawValue)\(suffix)"
            )
        }
        return samples
    }
}
