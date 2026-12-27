//
//  PerformanceReportPersistence.swift
//  Docky
//
//  Writes the Performance Inspector's in-memory reports to JSON so a build,
//  probe or test run can be exported to YAML/Markdown afterwards. The file is
//  replaced on every report mutation; the last save survives a quit.
//

import Foundation

@MainActor
enum PerformanceReportPersistence {
    static var fileURL: URL {
        if let override = ProcessInfo.processInfo.environment["DOCKY_REPORTS_PATH"],
           !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Docky/performance-reports.json")
    }

    /// Test/probe hook fired for every attempted save so coalescing write
    /// counts can be asserted without touching the real report file.
    static var saveObserver: (([PerformanceReport]) -> Void)?

    static func save(
        reports: [PerformanceReport],
        measurements: [PerformanceMeasurementRecord],
        sessionStartedAt: Date
    ) {
        saveObserver?(reports)
        // Unit tests create stores; do not overwrite the user's report file.
        let environment = ProcessInfo.processInfo.environment
        let isTestHost = environment["XCTestBundlePath"] != nil
            || environment["XCInjectBundleInto"] != nil
            || (environment["DYLD_INSERT_LIBRARIES"]?.contains("XCTest") ?? false)
        guard !isTestHost else { return }

        let payload = Payload(
            generatedAt: Date(),
            sessionStartedAt: sessionStartedAt,
            appVersion: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "unknown",
            build: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String ?? "unknown",
            gitSHA: Bundle.main.object(
                forInfoDictionaryKey: "DockyGitSHA"
            ) as? String,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            reports: reports.map(Report.init),
            measurements: measurements.map(Measurement.init)
        )

        do {
            let url = fileURL
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                try container.encode(dateFormatter.string(from: date))
            }
            try encoder.encode(payload).write(to: url, options: .atomic)
        } catch {
            DockyLog.write(.error, "settings", "performance report save failed: \(error)")
        }
    }

    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private struct Payload: Encodable {
        let generatedAt: Date
        let sessionStartedAt: Date
        let appVersion: String
        let build: String
        let gitSHA: String?
        let osVersion: String
        let reports: [Report]
        let measurements: [Measurement]
    }

    private struct Report: Encodable {
        let id: String
        let title: String
        let context: String
        let summary: String
        let startedAt: Date
        let state: String
        let totalMilliseconds: Double
        let completedAt: Date?
        let steps: [Step]
        let background: [Step]
        let area: String
        let structuredContext: Context
        let budget: Budget?

        init(_ report: PerformanceReport) {
            id = report.id.uuidString
            title = report.title
            context = report.context
            summary = report.summary
            startedAt = report.startedAt
            state = report.state.rawValue
            totalMilliseconds = report.totalMilliseconds
            completedAt = report.completedAt
            steps = report.steps.map(Step.init)
            background = report.background.map(Step.init)
            area = report.area.rawValue
            structuredContext = Context(report.structuredContext)
            budget = report.budget.map(Budget.init)
        }
    }

    private struct Context: Encodable {
        let subject: String?
        let subjectID: String?
        let subjectLabel: String?
        let displayID: UInt32?
        let windowMode: String?

        init(_ context: PerformanceContext) {
            subject = context.subject?.rawValue
            subjectID = context.subjectID
            subjectLabel = context.subjectLabel
            displayID = context.displayID
            windowMode = context.windowMode
        }
    }

    private struct Budget: Encodable {
        let label: String
        let milliseconds: Double
        let source: String

        init(_ budget: PerformanceBudget) {
            label = budget.label
            milliseconds = budget.milliseconds
            source = budget.source
        }
    }

    private struct Measurement: Encodable {
        let timestamp: Date
        let category: String
        let name: String
        let milliseconds: Double
        let isSlow: Bool

        init(_ measurement: PerformanceMeasurementRecord) {
            timestamp = measurement.timestamp
            category = measurement.category
            name = measurement.name
            milliseconds = measurement.milliseconds
            isSlow = measurement.isSlow
        }
    }

    private struct Step: Encodable {
        let index: Int
        let name: String
        let definition: String
        let start: Date
        let end: Date
        let durationMilliseconds: Double
        let lane: String
        let cause: String?
        let isSlow: Bool
        let parentID: String?
        let depth: Int
        let series: Series?

        init(_ step: PerformanceStep) {
            index = step.index
            name = step.name
            definition = step.definition
            start = step.start
            end = step.end
            durationMilliseconds = step.durationMilliseconds
            lane = step.lane.rawValue
            cause = step.cause
            isSlow = step.isSlow
            parentID = step.parentID?.uuidString
            depth = step.depth
            series = step.series.map(Series.init)
        }
    }

    private struct Series: Encodable {
        let count: Int
        let min: Double
        let p50: Double
        let p95: Double
        let max: Double
        let sum: Double

        init(_ series: PerformanceSeries) {
            count = series.count
            min = series.min
            p50 = series.p50
            p95 = series.p95
            max = series.max
            sum = series.sum
        }
    }
}
