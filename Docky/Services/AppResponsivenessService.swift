//
//  AppResponsivenessService.swift
//  Docky
//
//  Detects running apps whose main thread no longer answers Accessibility
//  requests, so their tile and context menu can offer Force Kill directly
//  like the system Dock. Probes run off the main thread with a bounded AX
//  messaging timeout; the published state flips only after repeated
//  failures so a busy-but-alive app is not mislabelled.
//

import AppKit
import ApplicationServices
import Combine

enum ResponsivenessProbeResult: Equatable, Sendable {
    case responsive
    case unresponsive
}

/// Pure debounce state: two consecutive failures flag an app, one success
/// clears it. Kept free of AX so it runs deterministically in unit tests.
struct ResponsivenessPolicy: Equatable {
    var failureThreshold: Int = 2
    private var failureCounts: [String: Int] = [:]
    private var flagged: Set<String> = []

    var notResponding: Set<String> { flagged }

    /// Records one probe result. Returns the resulting flag state for the
    /// bundle and a boolean indicating whether the published set changed.
    @discardableResult
    mutating func record(
        _ result: ResponsivenessProbeResult,
        for bundleIdentifier: String
    ) -> (isFlagged: Bool, changed: Bool) {
        let wasFlagged = flagged.contains(bundleIdentifier)
        switch result {
        case .responsive:
            failureCounts.removeValue(forKey: bundleIdentifier)
            flagged.remove(bundleIdentifier)
        case .unresponsive:
            let count = (failureCounts[bundleIdentifier] ?? 0) + 1
            failureCounts[bundleIdentifier] = count
            if count >= failureThreshold {
                flagged.insert(bundleIdentifier)
            }
        }
        let isFlagged = flagged.contains(bundleIdentifier)
        return (isFlagged, wasFlagged != isFlagged)
    }

    mutating func remove(_ bundleIdentifier: String) {
        failureCounts.removeValue(forKey: bundleIdentifier)
        flagged.remove(bundleIdentifier)
    }

    mutating func retainOnly(_ bundleIdentifiers: Set<String>) {
        failureCounts = failureCounts.filter { bundleIdentifiers.contains($0.key) }
        flagged = flagged.intersection(bundleIdentifiers)
    }
}

@MainActor
final class AppResponsivenessService: ObservableObject {
    static let shared = AppResponsivenessService()

    /// Apps currently classified as not responding, keyed by bundle id.
    @Published private(set) var notRespondingBundleIDs: Set<String> = []

    private var policy = ResponsivenessPolicy()
    private var timer: Timer?
    private var probeTask: Task<Void, Never>?
    private var generation: UInt64 = 0

    /// Probe cadence and AX timeout in seconds. Two failed probes at this
    /// cadence flag an app within roughly 4–5 s, matching the task budget.
    private let pollInterval: TimeInterval = 2
    private let probeTimeout: Float = 1.0

    private init() {}

    func isNotResponding(bundleIdentifier: String) -> Bool {
        notRespondingBundleIDs.contains(bundleIdentifier)
    }

    func start() {
        guard timer == nil else { return }
        if PermissionsService.shared.accessibility != .granted {
            DockyLog.write(.info, "responsiveness", "Accessibility not granted; hang detection idle")
        }
        probeNow()
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.probeNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        generation &+= 1
        probeTask?.cancel()
        probeTask = nil
    }

    /// Runs one bounded probe pass off the main thread. `internal` so tests
    /// and integration probes can call it directly.
    func probeNow() {
        guard probeTask == nil else { return }
        // AXIsProcessTrusted is the authoritative runtime check; the
        // PermissionsService mirror may still be unrefreshed in a test host.
        guard AXIsProcessTrusted() else {
            if !notRespondingBundleIDs.isEmpty {
                policy = ResponsivenessPolicy()
                notRespondingBundleIDs = []
            }
            return
        }

        // Reuse the workspace snapshot instead of asking NSWorkspace for the
        // full process table again; that call alone costs ~40-80 ms with
        // many background agents running.
        let running: [(String, pid_t)] = WorkspaceService.shared.runningApps.compactMap { app in
            guard app.processKind == .regular,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
            return (app.bundleIdentifier, app.processIdentifier)
        }
        let timeout = probeTimeout

        generation &+= 1
        let currentGeneration = generation
        let probeStart = ContinuousClock.now
        probeTask = Task { [weak self] in
            let results = await Task.detached(priority: .utility) {
                running.map { entry in
                    (entry.0, Self.probe(processIdentifier: entry.1, timeout: timeout))
                }
            }.value

            guard let self, !Task.isCancelled, currentGeneration == self.generation else { return }
            self.probeTask = nil
            DockyLog.timing(
                "responsiveness",
                "probe pass apps=\(running.count)",
                probeStart.duration(to: .now),
                level: .trace
            )

            let activeBundleIDs = Set(results.map(\.0))
            self.policy.retainOnly(activeBundleIDs)
            var changed = false
            for (bundleIdentifier, result) in results {
                let outcome = self.policy.record(result, for: bundleIdentifier)
                changed = changed || outcome.changed
            }
            let next = self.policy.notResponding
            if changed || next != self.notRespondingBundleIDs {
                self.notRespondingBundleIDs = next
                let summary = next.isEmpty ? "-" : next.sorted().joined(separator: ", ")
                DockyLog.write(.info, "responsiveness", "not-responding set changed [\(summary)]")
            }
        }
    }

    /// Bounded AX probe. Any reply to the role read means the app's main
    /// thread is serving its AX server; `.cannotComplete` / `.timeout` mean
    /// it is hung. Runs synchronously on a background thread.
    nonisolated static func probe(processIdentifier pid: pid_t, timeout: Float) -> ResponsivenessProbeResult {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, timeout)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value)
        switch result {
        case .success:
            return .responsive
        case .cannotComplete:
            return .unresponsive
        default:
            // A terminated/invalid app is handled by workspace removal;
            // treating other errors as responsive avoids false positives on
            // apps with unusual AX implementations.
            return .responsive
        }
    }
}
