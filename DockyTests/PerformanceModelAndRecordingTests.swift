//
//  PerformanceModelAndRecordingTests.swift
//  DockyTests
//
//  Covers P0 model additions (area/context/budget/series/nesting), retention,
//  per-area coalesced persistence, recording controls, the bounded series
//  accumulator, the measurement inbox bounds/overhead and the dock/folder
//  report recorder gating.
//

import Foundation
import Testing
@testable import Docky

@Suite("Performance model")
struct PerformanceModelTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Series percentiles use linear interpolation")
    func seriesPercentiles() throws {
        let series = try #require(PerformanceSeries.compute(samples: [10, 20, 30, 40]))
        #expect(series.count == 4)
        #expect(series.min == 10)
        #expect(series.max == 40)
        #expect(series.sum == 100)
        #expect(abs(series.p50 - 25) < 0.0001)
        #expect(abs(series.p95 - 38.5) < 0.0001)
        #expect(PerformanceSeries.compute(samples: []) == nil)
        let single = try #require(PerformanceSeries.compute(samples: [7]))
        #expect(single.p50 == 7 && single.p95 == 7 && single.max == 7)
    }

    @Test("New report fields round-trip through Codable")
    func reportRoundTrip() throws {
        let parent = UUID()
        let step = PerformanceStep(
            id: UUID(),
            index: 0,
            name: "Child",
            definition: "nested",
            start: start,
            durationMilliseconds: 12,
            lane: .layout,
            parentID: parent,
            depth: 2,
            series: PerformanceSeries(count: 2, min: 1, p50: 2, p95: 3, max: 4, sum: 6)
        )
        let report = PerformanceReport(
            id: UUID(),
            title: "Dock layout pass",
            context: "cause",
            summary: "summary",
            startedAt: start,
            state: .complete,
            steps: [step],
            background: [],
            totalMilliseconds: 12,
            completedAt: start.addingTimeInterval(0.012),
            area: .dock,
            structuredContext: PerformanceContext(
                subject: .tile,
                subjectID: "tile-1",
                subjectLabel: "com.example.app",
                displayID: 42,
                windowMode: "primaryDisplay"
            ),
            budget: PerformanceBudget(label: "frame 60 Hz", milliseconds: 16.7, source: "test")
        )

        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(PerformanceReport.self, from: data)
        #expect(decoded.area == .dock)
        #expect(decoded.structuredContext.displayID == 42)
        #expect(decoded.structuredContext.subject == .tile)
        #expect(decoded.budget?.milliseconds == 16.7)
        #expect(decoded.steps.first?.parentID == parent)
        #expect(decoded.steps.first?.depth == 2)
        #expect(decoded.steps.first?.series?.p95 == 3)
    }

    @Test("Legacy JSON without new fields decodes with defaults")
    func legacyDecode() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "title": "Open Settings",
          "context": "legacy",
          "summary": "legacy",
          "startedAt": 0,
          "state": "complete",
          "steps": [
            {
              "id": "\(UUID().uuidString)",
              "index": 0,
              "name": "Menu action",
              "definition": "old",
              "start": 0,
              "durationMilliseconds": 0,
              "lane": "foreground",
              "cause": null
            }
          ],
          "background": [],
          "totalMilliseconds": 0,
          "completedAt": null
        }
        """
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        let report = try decoder.decode(PerformanceReport.self, from: data)
        #expect(report.area == .settings)
        #expect(report.budget == nil)
        #expect(report.structuredContext == PerformanceContext())
        #expect(report.steps.first?.depth == 0)
        #expect(report.steps.first?.parentID == nil)
        #expect(report.steps.first?.series == nil)
    }

    @Test("Budget overrides the 50 ms legacy slow rule per report")
    func budgetVerdict() {
        let step = PerformanceStep(
            id: UUID(),
            index: 0,
            name: "Frame applied",
            definition: "",
            start: start,
            durationMilliseconds: 12,
            lane: .animation
        )
        let budgeted = PerformanceReport(
            id: UUID(),
            title: "Dock reveal",
            context: "",
            summary: "",
            startedAt: start,
            state: .complete,
            steps: [step],
            background: [],
            totalMilliseconds: 12,
            completedAt: nil,
            area: .dock,
            budget: PerformanceBudget(label: "frame", milliseconds: 8.33, source: "test")
        )
        let settings = PerformanceReport(
            id: UUID(),
            title: "Open Settings",
            context: "",
            summary: "",
            startedAt: start,
            state: .complete,
            steps: [step],
            background: [],
            totalMilliseconds: 12,
            completedAt: nil
        )
        #expect(budgeted.exceedsBudget(step))
        #expect(!settings.exceedsBudget(step))
    }
}

@Suite("Performance store area and persistence", .serialized)
@MainActor
struct PerformanceStoreAreaTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Reports carry area, structured context and budget")
    func beginWithArea() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Dock reveal",
            context: "reveal",
            summary: "summary",
            at: start,
            area: .dock,
            structuredContext: PerformanceContext(displayID: 7, windowMode: "allDisplays"),
            budget: PerformanceBudget(label: "reveal", milliseconds: 236.7, source: "test")
        )
        let report = store.reports[0]
        #expect(report.id == id)
        #expect(report.area == .dock)
        #expect(report.structuredContext.displayID == 7)
        #expect(report.budget?.label == "reveal")
        #expect(store.reports(in: .dock).count == 1)
        #expect(store.reports(in: .settings).isEmpty)
    }

    @Test("Nested steps and series steps are appended with their metadata")
    func nestedAndSeriesSteps() throws {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Dock layout pass",
            context: "cause",
            summary: "summary",
            at: start,
            area: .dock
        )
        store.addForegroundStep(
            to: id,
            name: "Parent",
            definition: "parent",
            start: start,
            durationMilliseconds: 2,
            lane: .layout
        )
        let parentID = try #require(store.reports[0].steps.first?.id)
        store.addForegroundStep(
            to: id,
            name: "Child",
            definition: "child",
            start: start.addingTimeInterval(0.002),
            durationMilliseconds: 3,
            lane: .icons,
            parentID: parentID,
            depth: 1
        )
        let series = store.addForegroundSeries(
            to: id,
            name: "Frame interval",
            definition: "frames",
            start: start.addingTimeInterval(0.005),
            samples: [4, 6, 8],
            lane: .animation,
            depth: 1
        )
        #expect(series?.p95 == 7.8)
        let report = store.reports[0]
        #expect(report.steps.count == 3)
        #expect(report.steps[1].parentID == parentID)
        #expect(report.steps[1].depth == 1)
        #expect(report.steps[1].lane == .icons)
        #expect(report.steps[2].series?.count == 3)
        #expect(report.steps[2].series?.p95 == 7.8)
    }

    @Test("Retention drops dock/folder reports before Settings history")
    func retentionProtectsSettings() {
        let store = PerformanceReportStore()
        let settingsCountExpected = PerformanceReportStore.maximumReports - 10
        for index in 0..<settingsCountExpected {
            store.beginReport(
                title: "Settings \(index)",
                context: "settings",
                summary: "summary",
                at: start.addingTimeInterval(Double(index)),
                area: .settings
            )
        }
        for index in 0..<10 {
            store.beginReport(
                title: "Dock \(index)",
                context: "dock",
                summary: "summary",
                at: start.addingTimeInterval(200 + Double(index)),
                area: .dock
            )
        }
        // Adding five more dock reports beyond the cap must evict the oldest
        // dock reports first, leaving every Settings report intact.
        for index in 10..<15 {
            store.beginReport(
                title: "Dock \(index)",
                context: "dock",
                summary: "summary",
                at: start.addingTimeInterval(200 + Double(index)),
                area: .dock
            )
        }
        #expect(store.reports.count == PerformanceReportStore.maximumReports)
        let settingsCount = store.reports.filter { $0.area == .settings }.count
        let dockCount = store.reports.filter { $0.area == .dock }.count
        #expect(settingsCount == settingsCountExpected)
        #expect(dockCount == 10)
        let dockTitles = Set(store.reports(in: .dock).map(\.title))
        #expect(dockTitles.contains("Dock 14"))
        #expect(!dockTitles.contains("Dock 0"))
    }

    @Test("Clear dock areas keeps Settings reports")
    func clearAreas() {
        let store = PerformanceReportStore()
        store.beginReport(title: "Settings", context: "", summary: "", at: start, area: .settings)
        store.beginReport(title: "Dock", context: "", summary: "", at: start, area: .dock)
        store.beginReport(title: "Folder", context: "", summary: "", at: start, area: .folder)
        store.clearReports(in: [.dock, .folder])
        #expect(store.reports.map(\.title) == ["Settings"])
    }

    @Test("Persistence coalesces per area and flushes on finish")
    func coalescedWrites() async throws {
        let store = PerformanceReportStore()
        store.persistDebounce = .milliseconds(60)
        let counter = WriteCounter()
        let previous = PerformanceReportPersistence.saveObserver
        PerformanceReportPersistence.saveObserver = { reports in
            if reports.contains(where: { $0.title == "Dock reveal" }) { counter.increment() }
        }
        defer { PerformanceReportPersistence.saveObserver = previous }

        let id = store.beginReport(
            title: "Dock reveal",
            context: "reveal",
            summary: "summary",
            at: start,
            area: .dock
        )
        // Burst of steps inside the debounce window must collapse into one write.
        for index in 0..<10 {
            store.addForegroundStep(
                to: id,
                name: "Step \(index)",
                definition: "",
                start: start,
                durationMilliseconds: 1,
                lane: .layout
            )
        }
        try await Task.sleep(for: .milliseconds(140))
        #expect(counter.value == 1)
        store.finish(id, at: start.addingTimeInterval(0.1))
        #expect(counter.value == 2)
    }

    @Test("A second area has its own coalescing window")
    func areaSeparateWindows() async throws {
        let store = PerformanceReportStore()
        store.persistDebounce = .milliseconds(80)
        let counter = WriteCounter()
        let previous = PerformanceReportPersistence.saveObserver
        PerformanceReportPersistence.saveObserver = { reports in
            if reports.contains(where: { $0.title == "Dock" || $0.title == "Folder" }) {
                counter.increment()
            }
        }
        defer { PerformanceReportPersistence.saveObserver = previous }

        let dockID = store.beginReport(title: "Dock", context: "", summary: "", at: start, area: .dock)
        let folderID = store.beginReport(title: "Folder", context: "", summary: "", at: start, area: .folder)
        store.addForegroundStep(to: dockID, name: "A", definition: "", start: start, durationMilliseconds: 1)
        store.addForegroundStep(to: folderID, name: "B", definition: "", start: start, durationMilliseconds: 1)
        try await Task.sleep(for: .milliseconds(160))
        // Dock and folder each coalesced their own burst; Settings report
        // writes do not multiply the per-area windows.
        #expect(counter.value == 2)
    }
}

private final class WriteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.withLock { count }
    }

    func increment() {
        lock.withLock { count += 1 }
    }
}

@Suite("Performance series accumulator")
@MainActor
struct PerformanceSeriesAccumulatorTests {
    @Test("A 120 Hz stream for 10 s stays inside the configured window")
    func streamWindow() throws {
        let accumulator = PerformanceSeriesAccumulator(maximumSamples: 2_400)
        for frame in 0..<1_200 {
            accumulator.record(area: .dock, name: "frame interval", milliseconds: Double(frame % 17))
        }
        #expect(accumulator.sampleCount(area: .dock, name: "frame interval") == 1_200)
        let series = try #require(accumulator.series(area: .dock, name: "frame interval"))
        #expect(series.count == 1_200)
        #expect(series.min == 0)
        #expect(series.max == 16)
    }

    @Test("Samples beyond the cap drop the oldest entries")
    func boundedWindow() {
        let accumulator = PerformanceSeriesAccumulator(maximumSamples: 100)
        for index in 0..<150 {
            accumulator.record(area: .folder, name: "open", milliseconds: Double(index))
        }
        #expect(accumulator.sampleCount(area: .folder, name: "open") == 100)
        #expect(accumulator.series(area: .folder, name: "open")?.min == 50)
        accumulator.reset(area: .folder)
        #expect(accumulator.series(area: .folder, name: "open") == nil)
    }
}

@Suite("Performance recording controls", .serialized)
@MainActor
struct PerformanceRecordingServiceTests {
    private func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "DockyTests.PerfRecording.\(UUID().uuidString)")!
    }

    @Test("Area toggles default off and persist across instances")
    func persistence() {
        let defaults = scratchDefaults()
        let recording = PerformanceRecordingService(defaults: defaults, environment: [:])
        #expect(!recording.isPersistentlyEnabled(.dock))
        #expect(!recording.isRecording(.dock))

        recording.recordsDock = true
        recording.recordsFolders = true
        #expect(recording.isRecording(.dock))
        #expect(recording.isRecording(.folder))
        #expect(!recording.isRecording(.display))

        let reloaded = PerformanceRecordingService(defaults: defaults, environment: [:])
        #expect(reloaded.recordsDock)
        #expect(reloaded.recordsFolders)
        #expect(!reloaded.recordsDisplays)
    }

    @Test("Environment override enables areas without persisting them")
    func environmentOverride() {
        let recording = PerformanceRecordingService(defaults: scratchDefaults(), environment: ["DOCKY_PERF_AREA": "dock,folder"])
        #expect(recording.isRecording(.dock))
        #expect(recording.isRecording(.folder))
        #expect(!recording.isRecording(.display))
        #expect(PerformanceRecordingService.parseAreas("dock, display ,folders").isEmpty == false)
        #expect(PerformanceRecordingService.parseAreas("") == [])
    }

    @Test("One-shot arm records the next gesture and then disarms")
    func oneShotArm() {
        let recording = PerformanceRecordingService(defaults: scratchDefaults(), environment: [:])
        #expect(recording.armNextGesture(.dock))
        #expect(recording.isArmed)
        #expect(recording.takeRecordingPermission(for: .dock))
        #expect(!recording.takeRecordingPermission(for: .dock))
        #expect(!recording.isArmed)
        #expect(!recording.armNextGesture(.settings))
    }

    @Test("Settings stays always recording")
    func settingsAlwaysOn() {
        let recording = PerformanceRecordingService(defaults: scratchDefaults(), environment: [:])
        #expect(recording.isRecording(.settings))
        #expect(recording.takeRecordingPermission(for: .settings))
    }
}

@Suite("Measurement inbox and store", .serialized)
@MainActor
struct PerformanceMeasurementInboxTests {
    @Test("Enqueue overhead stays under 0.5 ms per measurement")
    func enqueueOverhead() {
        let inbox = MeasurementInbox()
        inbox.maximumPending = 5_000
        let measurement = DockyMeasurement(category: "icons", name: "synthetic", milliseconds: 1.2, isSlow: false)
        let clock = ContinuousClock()
        let start = clock.now
        for _ in 0..<1_200 {
            inbox.enqueue(measurement)
        }
        let totalMs = start.duration(to: clock.now).milliseconds
        #expect(totalMs / 1_200 < 0.5)
        #expect(inbox.drain().count == 1_200)
    }

    @Test("Draining a 120 Hz stream keeps Settings measurements intact")
    func drainKeepsSettingsHistory() {
        let store = PerformanceMeasurementStore()
        for index in 0..<100 {
            store.ingest(DockyMeasurement(category: "settings", name: "row \(index)", milliseconds: 1, isSlow: false))
        }
        // Stop the debounce task from touching the global store during the test.
        let settingsBefore = store.measurements.count
        MeasurementInbox.shared.reset()
        for _ in 0..<1_200 {
            MeasurementInbox.shared.enqueue(
                DockyMeasurement(category: "magnification", name: "resolve", milliseconds: 0.4, isSlow: false)
            )
        }
        let drained = store.drainInbox(scheduleSave: false)
        #expect(drained == 1_200)
        #expect(store.measurements.count == settingsBefore + 1_200)
        #expect(store.measurements.prefix(100).allSatisfy { $0.category == "settings" })
        #expect(store.measurements.count <= PerformanceMeasurementStore.maximumMeasurements)
        MeasurementInbox.shared.reset()
    }
}

@Suite("Dock performance recorder", .serialized)
@MainActor
struct DockPerformanceRecorderTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func scratchRecording() -> PerformanceRecordingService {
        PerformanceRecordingService(
            defaults: UserDefaults(suiteName: "DockyTests.DockPerf.\(UUID().uuidString)")!,
            environment: [:]
        )
    }

    @Test("Recording off creates no dock or folder reports until enabled")
    func gating() async throws {
        let store = PerformanceReportStore()
        let recording = scratchRecording()
        let recorder = DockPerformanceRecorder(store: store, recording: recording)

        recorder.beginReveal(key: "d", displayID: 1, windowMode: "primaryDisplay", animationDuration: 0.2)
        recorder.beginLayoutPass(cause: "test")
        recorder.beginFolderOpen(tileID: "f", folderName: "Work", appCount: 3)
        #expect(store.reports.isEmpty)

        recording.recordsDock = true
        recorder.beginReveal(key: "d", displayID: 1, windowMode: "primaryDisplay", animationDuration: 0.2)
        recorder.markRevealPresenceConfirmed(key: "d")
        recorder.markRevealApplied(key: "d", animationDuration: 0.02, animated: true)
        let reveal = try #require(store.reports(in: .dock).first { $0.title == "Dock reveal" })
        for _ in 0..<20 where reveal.state != .complete {
            try await Task.sleep(for: .milliseconds(25))
        }
        let finished = try #require(store.reports(in: .dock).first { $0.id == reveal.id })
        #expect(finished.state == .complete)
        #expect(finished.budget?.label.hasPrefix("reveal") == true)
        #expect(finished.structuredContext.displayID == 1)
        #expect(finished.steps.map(\.name).contains("Hit-testable"))
    }

    @Test("One-shot folder arm records exactly the next folder open")
    func oneShotFolder() {
        let store = PerformanceReportStore()
        let recording = scratchRecording()
        let recorder = DockPerformanceRecorder(store: store, recording: recording)

        recording.armNextGesture(.folder)
        recorder.beginFolderOpen(tileID: "f", folderName: "Work", appCount: 4)
        recorder.markFolderPopoverShown(tileID: "f")
        recorder.markFolderCellsPainted(tileID: "f", totalApps: 4, paintedCount: 1)
        recorder.markFolderCellsPainted(tileID: "f", totalApps: 4, paintedCount: 4)
        #expect(store.reports(in: .folder).count == 1)
        let open = store.reports(in: .folder)[0]
        #expect(open.state == .complete)
        #expect(open.steps.map(\.name).contains("First cell painted"))
        #expect(open.steps.map(\.name).contains("All visible cells painted"))
        #expect(open.background.map(\.name) == ["Folder read/sort", "Icon loads"])
        #expect(open.budget?.milliseconds == 100)

        // Disarmed: the second open creates nothing.
        recorder.beginFolderOpen(tileID: "f", folderName: "Work", appCount: 4)
        #expect(store.reports(in: .folder).count == 1)
    }

    @Test("Layout burst emits several reports sharing a cause with tile children")
    func layoutBurst() {
        let store = PerformanceReportStore()
        let recording = scratchRecording()
        recording.recordsDock = true
        let recorder = DockPerformanceRecorder(store: store, recording: recording)

        for _ in 0..<3 {
            recorder.beginLayoutPass(cause: "workspace running apps changed")
            recorder.recordPinnedRegistryRead(durationMilliseconds: 0.2)
            recorder.recordTileListRebuild(durationMilliseconds: 1.5)
        }
        recorder.markLayoutContainerLayout()
        recorder.markLayoutFramesApplied(
            tileIDs: ["app:a", "app:b"],
            appBundleIDs: ["com.example.a", "com.example.b"]
        )
        let layouts = store.reports(in: .dock).filter { $0.title == "Dock layout pass" }
        #expect(layouts.count == 3)
        #expect(Set(layouts.map(\.context)) == ["Cause: workspace running apps changed"])
        let finished = try? #require(layouts.first { $0.state == .complete && $0.steps.contains { $0.name == "Frames applied" } })
        #expect(finished?.steps.map(\.name) == ["Pinned registry read", "Tile list rebuild", "Container layout", "Frames applied"])
        #expect(finished?.background.map(\.name) == ["Icon resolve com.example.a", "Icon resolve com.example.b"])
    }

    @Test("Reorder report covers drag end, store write and grid repaint")
    func reorderReport() throws {
        let store = PerformanceReportStore()
        let recording = scratchRecording()
        recording.recordsFolders = true
        let recorder = DockPerformanceRecorder(store: store, recording: recording)

        recorder.beginFolderReorder(tileID: "f", folderName: "Work")
        recorder.markFolderReorderStoreWrite(tileID: "f")
        recorder.markFolderCellsPainted(tileID: "f", totalApps: 4, paintedCount: 4)
        let report = try #require(store.reports(in: .folder).first)
        #expect(report.title == "Folder reorder Work")
        #expect(report.steps.map(\.name) == ["Drag end", "Store write", "Grid repaint"])
    }
}
