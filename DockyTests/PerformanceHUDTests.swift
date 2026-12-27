//
//  PerformanceHUDTests.swift
//  DockyTests
//

import Foundation
import Testing
@testable import Docky

@Suite("Performance report store")
@MainActor
struct PerformanceReportStoreTests {

    private let start = Date(timeIntervalSince1970: 1_000)

    @Test("A new report is selected and reports are newest-first")
    func beginSelectsNewest() {
        let store = PerformanceReportStore()
        let first = store.beginReport(
            title: "Open Settings",
            context: "Docky dock bar → Settings…",
            summary: "Measures the click.",
            at: start
        )
        let second = store.beginReport(
            title: "App Icons pane",
            context: "Docky Settings → App Icons",
            summary: "Measures the pane.",
            at: start.addingTimeInterval(1)
        )

        #expect(store.reports.map(\.id) == [second, first])
        #expect(store.selectedID == second)
    }

    @Test("Steps are indexed and the total tracks the last end")
    func stepOrderAndTotal() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Open Settings",
            context: "context",
            summary: "summary",
            at: start
        )

        store.addForegroundStep(
            to: id,
            name: "Menu action",
            definition: "start",
            start: start,
            durationMilliseconds: 0
        )
        store.addForegroundStep(
            to: id,
            name: "Window shown",
            definition: "shown",
            start: start,
            durationMilliseconds: 35
        )
        store.addForegroundStep(
            to: id,
            name: "Window ready",
            definition: "ready",
            start: start.addingTimeInterval(0.035),
            durationMilliseconds: 83
        )

        let report = store.reports[0]
        #expect(report.steps.map(\.index) == [0, 1, 2])
        #expect(report.steps.map(\.name) == ["Menu action", "Window shown", "Window ready"])
        #expect(abs(report.totalMilliseconds - 118) < 0.001)
    }

    @Test("SLOW is foreground-only and starts at 50 ms")
    func slowRule() {
        let fast = PerformanceStep(
            id: UUID(),
            index: 0,
            name: "fast",
            definition: "",
            start: start,
            durationMilliseconds: 49.9,
            lane: .foreground,
            cause: nil
        )
        let slow = PerformanceStep(
            id: UUID(),
            index: 1,
            name: "slow",
            definition: "",
            start: start,
            durationMilliseconds: 50,
            lane: .foreground,
            cause: nil
        )
        let background = PerformanceStep(
            id: UUID(),
            index: 0,
            name: "refresh",
            definition: "",
            start: start,
            durationMilliseconds: 4_000,
            lane: .background,
            cause: "App launch"
        )

        #expect(!fast.isSlow)
        #expect(slow.isSlow)
        #expect(!background.isSlow)
    }

    @Test("Background work stays on its own lane with a cause")
    func backgroundLane() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Open Settings",
            context: "context",
            summary: "summary",
            at: start
        )

        store.addBackgroundStep(
            to: id,
            name: "Prewarm",
            definition: "built ahead",
            start: start,
            durationMilliseconds: 317,
            cause: "App launch"
        )

        let report = store.reports[0]
        #expect(report.steps.isEmpty)
        #expect(report.background.count == 1)
        #expect(report.background[0].lane == .background)
        #expect(report.background[0].cause == "App launch")
    }

    @Test("Background work does not inflate the click total")
    func backgroundDoesNotChangeTotal() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "App Icons pane",
            context: "context",
            summary: "summary",
            at: start
        )
        store.addForegroundStep(
            to: id,
            name: "Pane installed",
            definition: "",
            start: start,
            durationMilliseconds: 20
        )
        store.addBackgroundStep(
            to: id,
            name: "Catalog refresh",
            definition: "",
            start: start.addingTimeInterval(-2),
            durationMilliseconds: 4_000,
            cause: "catalog stale"
        )

        #expect(abs(store.reports[0].totalMilliseconds - 20) < 0.001)
        #expect(store.reports[0].background.count == 1)
    }

    @Test("Finishing marks complete and closes the total")
    func finishReport() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Open Settings",
            context: "context",
            summary: "summary",
            at: start
        )

        store.finish(id, at: start.addingTimeInterval(0.25))

        let report = store.reports[0]
        #expect(report.state == .complete)
        #expect(report.completedAt == start.addingTimeInterval(0.25))
        #expect(abs(report.totalMilliseconds - 250) < 0.001)
    }

    @Test("Failing records the failed state")
    func failReport() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Open Settings",
            context: "context",
            summary: "summary",
            at: start
        )

        store.fail(id, at: start.addingTimeInterval(2))

        #expect(store.reports[0].state == .failed)
        #expect(abs(store.reports[0].totalMilliseconds - 2_000) < 0.001)
    }

    @Test("Retention keeps the newest reports, dropping non-Settings areas first")
    func retention() {
        let store = PerformanceReportStore()
        let total = PerformanceReportStore.maximumReports + 5

        for index in 0..<total {
            store.beginReport(
                title: "Report \(index)",
                context: "context",
                summary: "summary",
                at: start.addingTimeInterval(Double(index))
            )
        }

        #expect(store.reports.count == PerformanceReportStore.maximumReports)
        #expect(store.reports.first?.title == "Report \(total - 1)")
        #expect(store.reports.last?.title == "Report 5")
    }

    @Test("Clearing removes reports and the selection")
    func clear() {
        let store = PerformanceReportStore()
        _ = store.beginReport(
            title: "Open Settings",
            context: "context",
            summary: "summary",
            at: start
        )

        store.clear()

        #expect(store.reports.isEmpty)
        #expect(store.selectedID == nil)
        #expect(store.selectedReport == nil)
    }
}
