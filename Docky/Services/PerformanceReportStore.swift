//
//  PerformanceReportStore.swift
//  Docky
//
//  The report registry behind the Performance Inspector. Every user action
//  that starts a measurable flow creates one report: area, structured
//  context, ordered foreground steps (optionally nested, aggregated as a
//  series), background work, budget and total. The HUD only renders this
//  store; instrumentation calls it at the points that already record timings.
//

import Foundation
import Observation

enum PerformanceArea: String, Codable, CaseIterable, Identifiable, Sendable {
    case settings
    case dock
    case folder
    case display
    case launch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .settings: "Settings"
        case .dock: "Dock"
        case .folder: "Folders"
        case .display: "Display"
        case .launch: "Launch"
        }
    }
}

enum PerformanceLane: String, Codable, Sendable, Equatable {
    case foreground
    case background
    case pointer
    case layout
    case icons
    case animation
    case workspace
    case ax

    var shortLabel: String {
        switch self {
        case .foreground: "FG"
        case .background: "BG"
        case .pointer: "PTR"
        case .layout: "LAY"
        case .icons: "ICO"
        case .animation: "ANI"
        case .workspace: "WS"
        case .ax: "AX"
        }
    }
}

enum PerformanceReportState: String, Codable, Sendable, Equatable {
    case running
    case complete
    case failed
}

struct PerformanceContext: Codable, Equatable, Sendable {
    enum SubjectKind: String, Codable, Sendable {
        case pane
        case tile
        case folder
        case display
        case application
    }

    var subject: SubjectKind? = nil
    var subjectID: String? = nil
    var subjectLabel: String? = nil
    var displayID: UInt32? = nil
    var windowMode: String? = nil

    init(
        subject: SubjectKind? = nil,
        subjectID: String? = nil,
        subjectLabel: String? = nil,
        displayID: UInt32? = nil,
        windowMode: String? = nil
    ) {
        self.subject = subject
        self.subjectID = subjectID
        self.subjectLabel = subjectLabel
        self.displayID = displayID
        self.windowMode = windowMode
    }
}

struct PerformanceBudget: Codable, Equatable, Sendable {
    var label: String
    var milliseconds: Double
    var source: String

    init(label: String, milliseconds: Double, source: String) {
        self.label = label
        self.milliseconds = milliseconds
        self.source = source
    }
}

/// Aggregated statistics for high-frequency per-frame work. Linear-interpolated
/// percentiles keep p50/p95 stable for small and large sample counts.
struct PerformanceSeries: Codable, Equatable, Sendable {
    var count: Int
    var min: Double
    var p50: Double
    var p95: Double
    var max: Double
    var sum: Double

    init(count: Int, min: Double, p50: Double, p95: Double, max: Double, sum: Double) {
        self.count = count
        self.min = min
        self.p50 = p50
        self.p95 = p95
        self.max = max
        self.sum = sum
    }

    init?(samples: [Double]) {
        guard let computed = Self.compute(samples: samples) else { return nil }
        self = computed
    }

    static func compute(samples: [Double]) -> PerformanceSeries? {
        let finite = samples.filter(\.isFinite)
        guard !finite.isEmpty else { return nil }
        let ordered = finite.sorted()
        return PerformanceSeries(
            count: ordered.count,
            min: ordered[0],
            p50: percentile(ordered, 0.50),
            p95: percentile(ordered, 0.95),
            max: ordered[ordered.count - 1],
            sum: ordered.reduce(0, +)
        )
    }

    /// Linear interpolation between closest ranks (the same definition
    /// numpy's default percentile uses).
    static func percentile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        guard sorted.count > 1 else { return sorted[0] }
        let clamped = Swift.min(Swift.max(q, 0), 1)
        let position = Double(sorted.count - 1) * clamped
        let lower = Int(floor(position))
        let upper = Int(ceil(position))
        guard lower != upper else { return sorted[lower] }
        let weight = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * weight
    }
}

struct PerformanceStep: Identifiable, Codable, Sendable {
    static let slowThresholdMilliseconds = 50.0

    let id: UUID
    let index: Int
    let name: String
    let definition: String
    let start: Date
    let durationMilliseconds: Double
    let lane: PerformanceLane
    let cause: String?
    let parentID: UUID?
    let depth: Int
    let series: PerformanceSeries?

    init(
        id: UUID = UUID(),
        index: Int,
        name: String,
        definition: String,
        start: Date,
        durationMilliseconds: Double,
        lane: PerformanceLane,
        cause: String? = nil,
        parentID: UUID? = nil,
        depth: Int = 0,
        series: PerformanceSeries? = nil
    ) {
        self.id = id
        self.index = index
        self.name = name
        self.definition = definition
        self.start = start
        self.durationMilliseconds = durationMilliseconds
        self.lane = lane
        self.cause = cause
        self.parentID = parentID
        self.depth = depth
        self.series = series
    }

    var end: Date {
        start.addingTimeInterval(durationMilliseconds / 1_000)
    }

    var isSlow: Bool {
        lane != .background && durationMilliseconds >= Self.slowThresholdMilliseconds
    }

    private enum CodingKeys: String, CodingKey {
        case id, index, name, definition, start, durationMilliseconds, lane, cause
        case parentID, depth, series
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        index = try container.decodeIfPresent(Int.self, forKey: .index) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        definition = try container.decodeIfPresent(String.self, forKey: .definition) ?? ""
        start = try container.decodeIfPresent(Date.self, forKey: .start) ?? Date()
        durationMilliseconds = try container.decodeIfPresent(Double.self, forKey: .durationMilliseconds) ?? 0
        lane = try container.decodeIfPresent(PerformanceLane.self, forKey: .lane) ?? .foreground
        cause = try container.decodeIfPresent(String.self, forKey: .cause)
        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        depth = try container.decodeIfPresent(Int.self, forKey: .depth) ?? 0
        series = try container.decodeIfPresent(PerformanceSeries.self, forKey: .series)
    }
}

struct PerformanceReport: Identifiable, Codable, Sendable {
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
    var area: PerformanceArea
    var structuredContext: PerformanceContext
    var budget: PerformanceBudget?

    var isRunning: Bool {
        state == .running
    }

    /// A step exceeds this report's budget when one is set, otherwise it
    /// falls back to the legacy 50 ms foreground rule.
    func exceedsBudget(_ step: PerformanceStep) -> Bool {
        if let budget {
            return step.lane != .background && step.durationMilliseconds >= budget.milliseconds
        }
        return step.isSlow
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, context, summary, startedAt, state, steps, background
        case totalMilliseconds, completedAt, area, structuredContext, budget
    }

    init(
        id: UUID,
        title: String,
        context: String,
        summary: String,
        startedAt: Date,
        state: PerformanceReportState,
        steps: [PerformanceStep],
        background: [PerformanceStep],
        totalMilliseconds: Double,
        completedAt: Date?,
        area: PerformanceArea = .settings,
        structuredContext: PerformanceContext = PerformanceContext(),
        budget: PerformanceBudget? = nil
    ) {
        self.id = id
        self.title = title
        self.context = context
        self.summary = summary
        self.startedAt = startedAt
        self.state = state
        self.steps = steps
        self.background = background
        self.totalMilliseconds = totalMilliseconds
        self.completedAt = completedAt
        self.area = area
        self.structuredContext = structuredContext
        self.budget = budget
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        context = try container.decodeIfPresent(String.self, forKey: .context) ?? ""
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        state = try container.decodeIfPresent(PerformanceReportState.self, forKey: .state) ?? .running
        steps = try container.decodeIfPresent([PerformanceStep].self, forKey: .steps) ?? []
        background = try container.decodeIfPresent([PerformanceStep].self, forKey: .background) ?? []
        totalMilliseconds = try container.decodeIfPresent(Double.self, forKey: .totalMilliseconds) ?? 0
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        area = try container.decodeIfPresent(PerformanceArea.self, forKey: .area) ?? .settings
        structuredContext = try container.decodeIfPresent(PerformanceContext.self, forKey: .structuredContext)
            ?? PerformanceContext()
        budget = try container.decodeIfPresent(PerformanceBudget.self, forKey: .budget)
    }
}

/// One report per action. Reports are newest-first, capped in memory, and
/// persisted through a per-area coalescing scheduler so per-frame bursts do
/// not rewrite the JSON on every step.
@MainActor
@Observable
final class PerformanceReportStore {
    static let shared = PerformanceReportStore()
    static let maximumReports = 120
    static let failureThreshold: Duration = .seconds(2)

    private(set) var reports: [PerformanceReport] = []
    var selectedID: UUID?

    private let sessionStartedAt = Date()
    /// Debounce per area: writes are coalesced and happen at most once per
    /// interval per area. Tests shorten this to assert write counts.
    var persistDebounce: Duration = .milliseconds(800)
    private var pendingPersist: [PerformanceArea: Task<Void, Never>] = [:]
    private var pendingPersistGeneration: [PerformanceArea: UInt64] = [:]

    var selectedReport: PerformanceReport? {
        guard let selectedID else { return reports.first }
        return reports.first { $0.id == selectedID } ?? reports.first
    }

    func reports(in area: PerformanceArea?) -> [PerformanceReport] {
        guard let area else { return reports }
        return reports.filter { $0.area == area }
    }

    func areasWithReports() -> [PerformanceArea] {
        PerformanceArea.allCases.filter { area in
            area == .settings || reports.contains { $0.area == area }
        }
    }

    @discardableResult
    func beginReport(
        title: String,
        context: String,
        summary: String,
        at date: Date = Date(),
        area: PerformanceArea = .settings,
        structuredContext: PerformanceContext = PerformanceContext(),
        budget: PerformanceBudget? = nil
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
            completedAt: nil,
            area: area,
            structuredContext: structuredContext,
            budget: budget
        )
        reports.insert(report, at: 0)
        trimReportsIfNeeded()
        selectedID = report.id
        schedulePersist(for: area)
        return report.id
    }

    /// Drops the oldest non-Settings reports first so a dock recording
    /// session can never evict the Settings history it is meant to compare
    /// against.
    private func trimReportsIfNeeded() {
        while reports.count > Self.maximumReports {
            if let index = reports.lastIndex(where: { $0.area != .settings }) {
                reports.remove(at: index)
            } else {
                reports.removeLast()
            }
        }
    }

    func addForegroundStep(
        to reportID: UUID,
        name: String,
        definition: String,
        start: Date,
        durationMilliseconds: Double,
        lane: PerformanceLane = .foreground,
        parentID: UUID? = nil,
        depth: Int = 0,
        series: PerformanceSeries? = nil
    ) {
        addStep(
            to: reportID,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: durationMilliseconds,
            lane: lane,
            cause: nil,
            parentID: parentID,
            depth: depth,
            series: series
        )
    }

    func addBackgroundStep(
        to reportID: UUID,
        name: String,
        definition: String,
        start: Date,
        durationMilliseconds: Double,
        cause: String,
        parentID: UUID? = nil,
        depth: Int = 0,
        series: PerformanceSeries? = nil
    ) {
        addStep(
            to: reportID,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: durationMilliseconds,
            lane: .background,
            cause: cause,
            parentID: parentID,
            depth: depth,
            series: series
        )
    }

    /// Adds an aggregated series step. Duration is the series p95 so the
    /// stacked timeline still has a representative bar width.
    @discardableResult
    func addForegroundSeries(
        to reportID: UUID,
        name: String,
        definition: String,
        start: Date,
        samples: [Double],
        lane: PerformanceLane = .foreground,
        parentID: UUID? = nil,
        depth: Int = 0
    ) -> PerformanceSeries? {
        guard let series = PerformanceSeries.compute(samples: samples) else { return nil }
        addForegroundStep(
            to: reportID,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: series.p95,
            lane: lane,
            parentID: parentID,
            depth: depth,
            series: series
        )
        return series
    }

    func finish(_ reportID: UUID, at date: Date = Date()) {
        guard let index = reports.firstIndex(where: { $0.id == reportID }) else { return }
        reports[index].state = .complete
        reports[index].completedAt = date
        reports[index].totalMilliseconds = max(
            reports[index].totalMilliseconds,
            date.timeIntervalSince(reports[index].startedAt) * 1_000
        )
        flushPersist(for: reports[index].area)
    }

    func fail(_ reportID: UUID, at date: Date = Date()) {
        guard let index = reports.firstIndex(where: { $0.id == reportID }) else { return }
        reports[index].state = .failed
        reports[index].completedAt = date
        reports[index].totalMilliseconds = max(
            reports[index].totalMilliseconds,
            date.timeIntervalSince(reports[index].startedAt) * 1_000
        )
        flushPersist(for: reports[index].area)
    }

    func clear() {
        cancelAllPendingPersist()
        reports.removeAll()
        selectedID = nil
        PerformanceMeasurementStore.shared.reset()
        persist()
    }

    /// Clears reports for the selected areas without touching Settings
    /// history. Used by the Debug "Clear dock reports" action.
    func clearReports(in areas: Set<PerformanceArea>) {
        guard !areas.contains(.settings) else {
            clear()
            return
        }
        reports.removeAll { areas.contains($0.area) }
        if let selectedID, !reports.contains(where: { $0.id == selectedID }) {
            self.selectedID = reports.first?.id
        }
        for area in areas {
            pendingPersist[area]?.cancel()
            pendingPersist[area] = nil
        }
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
        cause: String?,
        parentID: UUID?,
        depth: Int,
        series: PerformanceSeries?
    ) {
        guard let index = reports.firstIndex(where: { $0.id == reportID }) else { return }

        let step = PerformanceStep(
            id: UUID(),
            index: lane == .background
                ? reports[index].background.count
                : reports[index].steps.count,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: durationMilliseconds,
            lane: lane,
            cause: cause,
            parentID: parentID,
            depth: depth,
            series: series
        )

        switch lane {
        case .background:
            reports[index].background.append(step)
        default:
            reports[index].steps.append(step)
        }

        if lane != .background {
            reports[index].totalMilliseconds = max(
                reports[index].totalMilliseconds,
                step.end.timeIntervalSince(reports[index].startedAt) * 1_000
            )
        }
        schedulePersist(for: reports[index].area)
    }

    // MARK: - Coalesced persistence

    private func schedulePersist(for area: PerformanceArea) {
        guard pendingPersist[area] == nil else { return }
        pendingPersistGeneration[area, default: 0] &+= 1
        let generation = pendingPersistGeneration[area, default: 0]
        let delay = persistDebounce
        pendingPersist[area] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            guard self.pendingPersistGeneration[area] == generation else { return }
            self.pendingPersist.removeValue(forKey: area)
            self.persist()
        }
    }

    private func flushPersist(for area: PerformanceArea) {
        pendingPersist[area]?.cancel()
        pendingPersist[area] = nil
        pendingPersistGeneration[area, default: 0] &+= 1
        persist()
    }

    private func cancelAllPendingPersist() {
        for task in pendingPersist.values {
            task.cancel()
        }
        pendingPersist.removeAll()
        for area in pendingPersistGeneration.keys {
            pendingPersistGeneration[area, default: 0] &+= 1
        }
    }

    func persistNow() {
        cancelAllPendingPersist()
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
