//
//  PerformanceHUDTests.swift
//  DockyTests
//

import Testing
@testable import Docky

@Suite("Performance HUD")
@MainActor
struct PerformanceHUDTests {

    @Test("Click path rows are pinned, labelled and explained")
    func pinsClickPath() {
        let model = PerformanceHUDModel()
        model.ingest(
            DockyMeasurement(
                category: "settings",
                name: "pane appIcons appeared",
                milliseconds: 12,
                isSlow: false
            )
        )
        model.ingest(
            DockyMeasurement(
                category: "settings",
                name: "window became key",
                milliseconds: 120,
                isSlow: true
            )
        )
        model.ingest(
            DockyMeasurement(
                category: "settings",
                name: "window shown created=false",
                milliseconds: 4,
                isSlow: false
            )
        )
        model.ingest(
            DockyMeasurement(
                category: "discovery",
                name: "background refresh standardRoots 509 apps",
                milliseconds: 3_000,
                isSlow: true
            )
        )

        #expect(model.orderedRows.first?.id == "window shown created=false")
        #expect(model.orderedRows.dropFirst().first?.id == "window became key")

        let key = model.rows.first { $0.id == "window became key" }
        #expect(key?.isSlow == true)
        #expect(key?.isBackground == false)
        #expect(key?.explanation.contains("Click → usable") == true)

        let background = model.rows.first { $0.id.hasPrefix("background refresh") }
        #expect(background?.isBackground == true)

        let pane = model.rows.first { $0.id == "pane appIcons appeared" }
        #expect(pane?.label == "Pane: appIcons")
        #expect(pane?.isSlow == false)
    }

    @Test("Dock-side categories appear only when slow")
    func slowOnlyDockEvents() {
        let model = PerformanceHUDModel()
        model.ingest(
            DockyMeasurement(
                category: "registry",
                name: "enumerateWindows com.example.fast",
                milliseconds: 3,
                isSlow: false
            )
        )
        model.ingest(
            DockyMeasurement(
                category: "icons",
                name: "async icon com.example.slow",
                milliseconds: 120,
                isSlow: true
            )
        )
        #expect(model.rows.contains { $0.id.contains("slow") })
        #expect(!model.rows.contains { $0.id.contains("fast") })
    }

    @Test("The Other Apps catalog keeps the precise term")
    func otherAppsLabel() {
        let model = PerformanceHUDModel()
        model.ingest(
            DockyMeasurement(
                category: "settings",
                name: "app icons snapshot 509 apps, 397 others",
                milliseconds: 0.5,
                isSlow: false
            )
        )
        let row = model.rows.first { $0.id.hasPrefix("app icons snapshot") }
        #expect(row?.label == "Other Apps catalog")
        #expect(row?.explanation.contains("full catalog minus") == true)
    }

    @Test("Window sub-steps have plain labels")
    func windowSteps() {
        let model = PerformanceHUDModel()
        for name in [
            "window policy regular",
            "window controller",
            "window order front",
            "window make key",
            "window activate",
        ] {
            model.ingest(
                DockyMeasurement(
                    category: "settings",
                    name: name,
                    milliseconds: 5,
                    isSlow: false
                )
            )
        }
        #expect(model.rows.first { $0.id == "window activate" }?.label == "Activate app")
        #expect(model.rows.first { $0.id == "window order front" }?.label == "Order window front")
    }

    @Test("Launch catalog snapshots are background work")
    func snapshotIsBackground() {
        let model = PerformanceHUDModel()
        model.ingest(
            DockyMeasurement(
                category: "discovery",
                name: "snapshot standardRoots props=8 509 apps",
                milliseconds: 4_900,
                isSlow: true
            )
        )
        let row = model.rows.first { $0.id.hasPrefix("snapshot ") }
        #expect(row?.label == "Catalog snapshot")
        #expect(row?.isBackground == true)
    }

    @Test("Prewarm is background work")
    func prewarmIsBackground() {
        let model = PerformanceHUDModel()
        model.ingest(
            DockyMeasurement(
                category: "settings",
                name: "window prewarmed",
                milliseconds: 340,
                isSlow: true
            )
        )
        let prewarm = model.rows.first { $0.id == "window prewarmed" }
        #expect(prewarm?.isBackground == true)
        #expect(prewarm?.explanation.contains("does not wait") == true)
    }
}
