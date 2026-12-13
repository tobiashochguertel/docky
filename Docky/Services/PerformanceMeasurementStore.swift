//
//  PerformanceMeasurementStore.swift
//  Docky
//
//  Collects every DockyLog timing for the session, including trace-level
//  per-icon loads. The Performance Inspector reports the actions; this store
//  answers "where did the seconds go" in the exported measurements appendix.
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

@MainActor
final class PerformanceMeasurementStore {
    static let shared = PerformanceMeasurementStore()
    static let maximumMeasurements = 5_000

    private(set) var measurements: [PerformanceMeasurementRecord] = []
    private var saveTask: Task<Void, Never>?

    func install() {
        DockyLog.measurementSink = { measurement in
            Task { @MainActor in
                PerformanceMeasurementStore.shared.ingest(measurement)
            }
        }
    }

    func ingest(_ measurement: DockyMeasurement) {
        measurements.append(
            PerformanceMeasurementRecord(
                id: UUID(),
                timestamp: Date(),
                category: measurement.category,
                name: measurement.name,
                milliseconds: measurement.milliseconds,
                isSlow: measurement.isSlow
            )
        )
        if measurements.count > Self.maximumMeasurements {
            measurements.removeFirst(measurements.count - Self.maximumMeasurements)
        }
        scheduleSave()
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
