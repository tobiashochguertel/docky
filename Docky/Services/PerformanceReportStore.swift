//
//  PerformanceReportStore.swift
//  Docky
//
//  The report registry behind the Performance Inspector. Every user action
//  that starts a measurable flow creates one report: context, ordered
//  foreground steps, background work and a total. The HUD only renders this
//  store; instrumentation calls it at the points that already record timings.
//

import Foundation
import Observation

enum PerformanceLane: String, Sendable, Equatable {
    case foreground
    case background
}

enum PerformanceReportState: String, Sendable, Equatable {
    case running
    case complete
    case failed
}

struct PerformanceStep: Identifiable, Sendable {
    static let slowThresholdMilliseconds = 50.0

    let id: UUID
    let index: Int
    let name: String
    let definition: String
    let start: Date
    let durationMilliseconds: Double
    let lane: PerformanceLane
    let cause: String?

    var end: Date {
        start.addingTimeInterval(durationMilliseconds / 1_000)
    }

    var isSlow: Bool {
        lane == .foreground && durationMilliseconds >= Self.slowThresholdMilliseconds
    }
}

struct PerformanceReport: Identifiable, Sendable {
    let id: UUID
    let title: String
    let context: String
    let summary: String
    let startedAt: Date
    var state: PerformanceReportState
    var steps: [PerformanceStep]
    var background: [PerformanceStep]
    var totalMilliseconds: Double
    var completedAt: Date?

    var isRunning: Bool {
        state == .running
    }
}

/// One report per action. Reports are newest-first, capped in memory, and
/// cleared on quit; nothing is persisted.
@MainActor
@Observable
final class PerformanceReportStore {
    static let shared = PerformanceReportStore()
    static let maximumReports = 40
    static let failureThreshold: Duration = .seconds(2)

    private(set) var reports: [PerformanceReport] = []
    var selectedID: UUID?

    private let sessionStartedAt = Date()

    var selectedReport: PerformanceReport? {
        guard let selectedID else { return reports.first }
        return reports.first { $0.id == selectedID } ?? reports.first
    }

    @discardableResult
    func beginReport(
        title: String,
        context: String,
        summary: String,
        at date: Date = Date()
    ) -> UUID {
        let report = PerformanceReport(
            id: UUID(),
            title: title,
            context: context,
            summary: summary,
            startedAt: date,
            state: .running,
            steps: [],
            background: [],
            totalMilliseconds: 0,
            completedAt: nil
        )
        reports.insert(report, at: 0)
        if reports.count > Self.maximumReports {
            reports.removeLast(reports.count - Self.maximumReports)
        }
        selectedID = report.id
        persist()
        return report.id
    }

    func addForegroundStep(
        to reportID: UUID,
        name: String,
        definition: String,
        start: Date,
        durationMilliseconds: Double
    ) {
        addStep(
            to: reportID,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: durationMilliseconds,
            lane: .foreground,
            cause: nil
        )
    }

    func addBackgroundStep(
        to reportID: UUID,
        name: String,
        definition: String,
        start: Date,
        durationMilliseconds: Double,
        cause: String
    ) {
        addStep(
            to: reportID,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: durationMilliseconds,
            lane: .background,
            cause: cause
        )
    }

    func finish(_ reportID: UUID, at date: Date = Date()) {
        guard let index = reports.firstIndex(where: { $0.id == reportID }) else { return }
        reports[index].state = .complete
        reports[index].completedAt = date
        reports[index].totalMilliseconds = max(
            reports[index].totalMilliseconds,
            date.timeIntervalSince(reports[index].startedAt) * 1_000
        )
        persist()
    }

    func fail(_ reportID: UUID, at date: Date = Date()) {
        guard let index = reports.firstIndex(where: { $0.id == reportID }) else { return }
        reports[index].state = .failed
        reports[index].completedAt = date
        reports[index].totalMilliseconds = max(
            reports[index].totalMilliseconds,
            date.timeIntervalSince(reports[index].startedAt) * 1_000
        )
        persist()
    }

    func clear() {
        reports.removeAll()
        selectedID = nil
        PerformanceMeasurementStore.shared.reset()
        persist()
    }

    func select(_ id: UUID?) {
        selectedID = id
    }

    private func addStep(
        to reportID: UUID,
        name: String,
        definition: String,
        start: Date,
        durationMilliseconds: Double,
        lane: PerformanceLane,
        cause: String?
    ) {
        guard let index = reports.firstIndex(where: { $0.id == reportID }) else { return }

        let step = PerformanceStep(
            id: UUID(),
            index: lane == .foreground
                ? reports[index].steps.count
                : reports[index].background.count,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: durationMilliseconds,
            lane: lane,
            cause: cause
        )

        switch lane {
        case .foreground:
            reports[index].steps.append(step)
        case .background:
            reports[index].background.append(step)
        }

        if lane == .foreground {
            reports[index].totalMilliseconds = max(
                reports[index].totalMilliseconds,
                step.end.timeIntervalSince(reports[index].startedAt) * 1_000
            )
        }
        persist()
    }

    func persistNow() {
        persist()
    }

    private func persist() {
        PerformanceReportPersistence.save(
            reports: reports,
            measurements: PerformanceMeasurementStore.shared.measurements,
            sessionStartedAt: sessionStartedAt
        )
    }
}
