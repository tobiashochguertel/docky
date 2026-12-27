//
//  PerformanceMeasurementStore.swift
//  Docky
//
//  Collects every DockyLog timing for the session, including trace-level
//  per-icon loads. The Performance Inspector reports the actions; this store
//  answers "where did the seconds go" in the exported measurements appendix.
//
//  The logging sink runs on arbitrary threads, often many times per frame.
//  It appends to a lock-protected inbox (no Task allocation); a main-actor
//  timer drains that inbox in batches and coalesces the JSON save.
//

import Foundation

struct PerformanceMeasurementRecord: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let category: String
    let name: String
    let milliseconds: Double
    let isSlow: Bool
}

/// Lock-protected, bounded hand-off between the logging sink and the main
/// actor. Appending is O(1) and allocates no task or main-actor hop.
nonisolated final class MeasurementInbox: @unchecked Sendable {
    static let shared = MeasurementInbox()

    private let lock = NSLock()
    private var pending: [DockyMeasurement] = []

    /// Hard cap so a runaway producer cannot grow memory unboundedly.
    var maximumPending = 20_000

    func enqueue(_ measurement: DockyMeasurement) {
        lock.lock()
        if pending.count >= maximumPending {
            pending.removeFirst(pending.count - maximumPending + 1)
        }
        pending.append(measurement)
        lock.unlock()
    }

    func drain() -> [DockyMeasurement] {
        lock.lock()
        defer { lock.unlock() }
        let drained = pending
        pending.removeAll(keepingCapacity: true)
        return drained
    }

    func reset() {
        lock.lock()
        pending.removeAll(keepingCapacity: false)
        lock.unlock()
    }
}

@MainActor
final class PerformanceMeasurementStore {
    static let shared = PerformanceMeasurementStore()
    static let maximumMeasurements = 5_000

    private(set) var measurements: [PerformanceMeasurementRecord] = []
    private var saveTask: Task<Void, Never>?
    private var drainTimer: Timer?

    func install() {
        DockyLog.measurementSink = { measurement in
            MeasurementInbox.shared.enqueue(measurement)
        }
        guard drainTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.drainInbox() }
        }
        RunLoop.main.add(timer, forMode: .common)
        drainTimer = timer
    }

    /// Used by tests to append directly without waiting for the 100 ms timer.
    func ingest(_ measurement: DockyMeasurement) {
        append(
            PerformanceMeasurementRecord(
                id: UUID(),
                timestamp: Date(),
                category: measurement.category,
                name: measurement.name,
                milliseconds: measurement.milliseconds,
                isSlow: measurement.isSlow
            )
        )
        scheduleSave()
    }

    /// Drains measurements queued by the nonisolated logging sink. Returns
    /// the number of records ingested.
    @discardableResult
    func drainInbox(scheduleSave shouldScheduleSave: Bool = true) -> Int {
        let drained = MeasurementInbox.shared.drain()
        guard !drained.isEmpty else { return 0 }
        let now = Date()
        var appended: [PerformanceMeasurementRecord] = []
        appended.reserveCapacity(drained.count)
        for measurement in drained {
            appended.append(
                PerformanceMeasurementRecord(
                    id: UUID(),
                    timestamp: now,
                    category: measurement.category,
                    name: measurement.name,
                    milliseconds: measurement.milliseconds,
                    isSlow: measurement.isSlow
                )
            )
        }
        measurements.append(contentsOf: appended)
        if measurements.count > Self.maximumMeasurements {
            measurements.removeFirst(measurements.count - Self.maximumMeasurements)
        }
        if shouldScheduleSave {
            scheduleSave()
        }
        return appended.count
    }

    private func append(_ record: PerformanceMeasurementRecord) {
        measurements.append(record)
        if measurements.count > Self.maximumMeasurements {
            measurements.removeFirst(measurements.count - Self.maximumMeasurements)
        }
    }

    func reset() {
        saveTask?.cancel()
        saveTask = nil
        measurements.removeAll()
    }

    /// Measurements arrive in bursts (one per icon, one per phase). Persist
    /// once the burst settles so the JSON always ends up current.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            PerformanceReportStore.shared.persistNow()
        }
    }
}
