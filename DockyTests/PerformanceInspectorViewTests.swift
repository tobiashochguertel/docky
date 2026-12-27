//
//  PerformanceInspectorViewTests.swift
//  DockyTests
//
//  Offscreen SwiftUI tests for the Performance Inspector. These render the
//  real view into an NSBitmapImageRep without attaching it to a window, so
//  `docky:test` covers UI state without taking over the pointer, keyboard or
//  focus. See the swift-ui-testing skill for the pattern.
//

import AppKit
import SwiftUI
import Testing
@testable import Docky

@Suite("Performance Inspector view")
@MainActor
struct PerformanceInspectorViewTests {

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Complete report renders offscreen")
    func completeReportRenders() {
        let store = makeStore()
        assertRenders(PerformanceInspectorView(store: store))
    }

    @Test("Running report renders offscreen")
    func runningReportRenders() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Open Settings",
            context: "Docky dock bar → Settings…",
            summary: "Measures the click.",
            at: start
        )
        store.addForegroundStep(
            to: id,
            name: "Menu action",
            definition: "Starts the clock.",
            start: start,
            durationMilliseconds: 0
        )

        assertRenders(PerformanceInspectorView(store: store))
    }

    @Test("Failed report renders the failed state")
    func failedReportRenders() {
        let store = makeStore()
        if let id = store.reports.first?.id {
            store.fail(id, at: start.addingTimeInterval(2))
        }

        assertRenders(PerformanceInspectorView(store: store))
    }

    @Test("Empty store renders the empty state")
    func emptyStoreRenders() {
        assertRenders(PerformanceInspectorView(store: PerformanceReportStore()))
    }

    @Test("Complete, failed and empty renders differ")
    func statesRenderDifferently() {
        let complete = render(PerformanceInspectorView(store: makeStore()))

        let failedStore = makeStore()
        if let id = failedStore.reports.first?.id {
            failedStore.fail(id, at: start.addingTimeInterval(2))
        }
        let failed = render(PerformanceInspectorView(store: failedStore))
        let empty = render(PerformanceInspectorView(store: PerformanceReportStore()))

        #expect(complete?.isEmpty == false)
        #expect(failed?.isEmpty == false)
        #expect(empty?.isEmpty == false)
        #expect(complete != failed)
        #expect(complete != empty)
        #expect(failed != empty)
    }

    @Test("Timeline geometry uses exact offsets and widths")
    func timelineGeometry() {
        let width = 1_000.0
        let total = 138.0
        let steps = [
            makeStep(index: 0, name: "Menu action", start: start, duration: 0),
            makeStep(index: 1, name: "Window shown", start: start, duration: 35),
            makeStep(
                index: 2,
                name: "Window ready",
                start: start.addingTimeInterval(0.035),
                duration: 83
            ),
            makeStep(
                index: 3,
                name: "Pane installed",
                start: start.addingTimeInterval(0.118),
                duration: 20
            ),
        ]

        let menu = PerformanceTimelineGeometry.frame(
            for: steps[0],
            reportStartedAt: start,
            totalMilliseconds: total,
            availableWidth: width
        )
        let shown = PerformanceTimelineGeometry.frame(
            for: steps[1],
            reportStartedAt: start,
            totalMilliseconds: total,
            availableWidth: width
        )
        let ready = PerformanceTimelineGeometry.frame(
            for: steps[2],
            reportStartedAt: start,
            totalMilliseconds: total,
            availableWidth: width
        )
        let pane = PerformanceTimelineGeometry.frame(
            for: steps[3],
            reportStartedAt: start,
            totalMilliseconds: total,
            availableWidth: width
        )

        #expect(abs(menu.x) < 0.001)
        #expect(abs(menu.width - 2) < 0.001)
        #expect(abs(shown.x) < 0.001)
        #expect(abs(shown.width - 35 / 138 * width) < 0.001)
        #expect(abs(ready.x - 35 / 138 * width) < 0.001)
        #expect(abs(ready.width - 83 / 138 * width) < 0.001)
        #expect(abs(pane.x - 118 / 138 * width) < 0.001)
        #expect(abs(pane.width - 20 / 138 * width) < 0.001)
    }

    @Test("Background lane and SLOW marks render")
    func backgroundAndSlowRender() {
        let store = makeStore()
        if let id = store.reports.first?.id {
            store.addBackgroundStep(
                to: id,
                name: "Prewarm",
                definition: "Builds the Settings window controller.",
                start: start.addingTimeInterval(-0.3),
                durationMilliseconds: 317,
                cause: "App launch"
            )
        }

        assertRenders(PerformanceInspectorView(store: store))
    }

    @Test("Nested dock report with budget and series renders offscreen")
    func nestedDockReportRenders() {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Dock layout pass",
            context: "Cause: workspace running apps changed",
            summary: "Nested dock layout report.",
            at: start,
            area: .dock,
            structuredContext: PerformanceContext(displayID: 1, windowMode: "primaryDisplay"),
            budget: PerformanceBudget(label: "frame 60 Hz", milliseconds: 16.7, source: "test")
        )
        store.addForegroundStep(
            to: id,
            name: "Tile list rebuild",
            definition: "Parent step.",
            start: start,
            durationMilliseconds: 3,
            lane: .layout
        )
        let parentID = store.reports[0].steps[0].id
        store.addForegroundStep(
            to: id,
            name: "Icon resolve",
            definition: "Child step.",
            start: start.addingTimeInterval(0.003),
            durationMilliseconds: 2,
            lane: .icons,
            parentID: parentID,
            depth: 1
        )
        store.addForegroundSeries(
            to: id,
            name: "Frame interval",
            definition: "Frame series.",
            start: start.addingTimeInterval(0.005),
            samples: [4, 6, 8, 10],
            lane: .animation,
            depth: 1
        )
        store.addBackgroundStep(
            to: id,
            name: "Icon resolve com.example.app",
            definition: "Background icon work.",
            start: start,
            durationMilliseconds: 1,
            cause: "tile paint"
        )
        store.finish(id, at: start.addingTimeInterval(0.02))
        let rendered = render(PerformanceInspectorView(store: store))
        #expect(rendered?.isEmpty == false)
    }

    @Test("Area filter keeps Settings reports rendering unchanged in the detail pane")
    func areaFilterRendersSettings() {
        let store = makeStore()
        store.beginReport(
            title: "Dock reveal",
            context: "reveal",
            summary: "dock",
            at: start.addingTimeInterval(1),
            area: .dock,
            budget: PerformanceBudget(label: "reveal", milliseconds: 236.7, source: "test")
        )
        // Select the Settings report so the detail view renders the legacy shape.
        if let settings = store.reports.first(where: { $0.area == .settings }) {
            store.select(settings.id)
        }
        assertRenders(PerformanceInspectorView(store: store))
    }

    // MARK: - Helpers

    private func makeStep(
        index: Int,
        name: String,
        start: Date,
        duration: Double
    ) -> PerformanceStep {
        PerformanceStep(
            id: UUID(),
            index: index,
            name: name,
            definition: name,
            start: start,
            durationMilliseconds: duration,
            lane: .foreground,
            cause: nil
        )
    }

    private func makeStore() -> PerformanceReportStore {
        let store = PerformanceReportStore()
        let id = store.beginReport(
            title: "Open Settings",
            context: "Docky dock bar → context menu → Settings…",
            summary: "This report measures: invoking “Settings…” until the window accepts "
                + "keyboard input and the first pane is installed.",
            at: start
        )
        store.addForegroundStep(
            to: id,
            name: "Menu action",
            definition: "The “Settings…” menu item was invoked; starts the report clock.",
            start: start,
            durationMilliseconds: 0
        )
        store.addForegroundStep(
            to: id,
            name: "Window shown",
            definition: "Synchronous show.",
            start: start,
            durationMilliseconds: 35
        )
        store.addForegroundStep(
            to: id,
            name: "Window ready",
            definition: "The window accepts keyboard input.",
            start: start.addingTimeInterval(0.035),
            durationMilliseconds: 83
        )
        store.addForegroundStep(
            to: id,
            name: "Pane installed",
            definition: "The first pane is installed.",
            start: start.addingTimeInterval(0.118),
            durationMilliseconds: 20
        )
        store.finish(id, at: start.addingTimeInterval(0.138))
        return store
    }

    private func assertRenders(
        _ view: some View,
        size: NSSize = NSSize(width: 760, height: 640)
    ) {
        #expect(render(view, size: size)?.isEmpty == false)
    }

    /// Renders the view into an offscreen bitmap. Falls back to ImageRenderer
    /// if AppKit cannot cache a view that was never attached to a window.
    private func render(
        _ view: some View,
        size: NSSize = NSSize(width: 760, height: 640)
    ) -> Data? {
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.layoutSubtreeIfNeeded()

        if let representation = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: representation)
            #expect(representation.pixelsWide > 0)
            #expect(representation.pixelsHigh > 0)
            return representation.representation(using: .png, properties: [:])
        }

        let renderer = ImageRenderer(
            content: view.frame(width: size.width, height: size.height)
        )
        renderer.scale = 2
        return renderer.nsImage?.tiffRepresentation
    }
}
