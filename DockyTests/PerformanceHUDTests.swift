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
