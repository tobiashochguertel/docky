//
//  WidgetTextScaleTests.swift
//  DockyTests
//
//  Covers the widget text-size preference's default, persistence, clamping
//  (setter and load) and the layout-snapshot metric that exports it. Uses a
//  scratch UserDefaults suite per test so the real Docky preferences are
//  never touched.
//

import Foundation
import Testing
@testable import Docky

@Suite("Widget text scale", .serialized)
@MainActor
struct WidgetTextScaleTests {
    private func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "DockyTests.WidgetTextScale.\(UUID().uuidString)")!
    }

    @Test("Defaults to 100% when nothing is stored")
    func defaultsToUnity() {
        let preferences = DockyPreferences(defaults: scratchDefaults())
        #expect(preferences.widgetTextScale == 1)
    }

    @Test("Setter persists the value and a reload reads it back")
    func persistsAcrossInstances() {
        let defaults = scratchDefaults()
        let preferences = DockyPreferences(defaults: defaults)

        preferences.widgetTextScale = 1.25

        #expect(defaults.double(forKey: "docky.widgetTextScale") == 1.25)
        #expect(DockyPreferences(defaults: defaults).widgetTextScale == 1.25)
    }

    @Test("Setter clamps to the 0.8...1.5 bookends")
    func setterClamps() {
        let preferences = DockyPreferences(defaults: scratchDefaults())

        preferences.widgetTextScale = 3
        #expect(preferences.widgetTextScale == 1.5)

        preferences.widgetTextScale = 0.2
        #expect(preferences.widgetTextScale == 0.8)
    }

    @Test("Stored values are clamped on load")
    func loadClamps() {
        let high = scratchDefaults()
        high.set(9.0, forKey: "docky.widgetTextScale")
        #expect(DockyPreferences(defaults: high).widgetTextScale == 1.5)

        let low = scratchDefaults()
        low.set(0.1, forKey: "docky.widgetTextScale")
        #expect(DockyPreferences(defaults: low).widgetTextScale == 0.8)
    }

    @Test("Layout snapshot metrics export the scale as a JSON-safe Double")
    func snapshotMetricsExposeScale() throws {
        let preferences = DockyPreferences(defaults: scratchDefaults())
        preferences.widgetTextScale = 1.3

        let metrics = TileContainerView.layoutMetricsSnapshot(tileSize: 64, preferences: preferences)
        let exported = try #require(metrics["widgetTextScale"] as? Double)

        #expect(abs(exported - 1.3) < 0.0001)
        #expect(JSONSerialization.isValidJSONObject(metrics))
    }
}
