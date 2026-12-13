//
//  DisplayConfigurationTests.swift
//  DockyTests
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("Display arrangement planner")
struct DisplayConfigurationTests {
    @Test("Two displays put the menu-bar display at the origin")
    func twoDisplays() {
        let origins = DisplayLayoutPlanner.origins(
            displays: [(1, 3840), (2, 2560)],
            menuBarID: 2
        )
        #expect(origins[2] == .zero)
        #expect(origins[1] == CGPoint(x: 2560, y: 0))
    }

    @Test("Three displays lay out left to right around the target")
    func threeDisplays() {
        let origins = DisplayLayoutPlanner.origins(
            displays: [(1, 1000), (2, 2000), (3, 3000)],
            menuBarID: 2
        )
        #expect(origins[2] == .zero)
        #expect(origins[1] == CGPoint(x: 2000, y: 0))
        #expect(origins[3] == CGPoint(x: 3000, y: 0))
    }

    @Test("A target that is not connected yields no plan")
    func unknownTarget() {
        let origins = DisplayLayoutPlanner.origins(
            displays: [(1, 1000)],
            menuBarID: 9
        )
        #expect(origins.isEmpty)
    }

    @Test("Vertical stacking places displays below the menu-bar one")
    func verticalStack() {
        let origins = DisplayLayoutPlanner.verticalOrigins(
            displays: [(1, 2160), (2, 1440)],
            menuBarID: 1
        )
        #expect(origins[1] == .zero)
        #expect(origins[2] == CGPoint(x: 0, y: 2160))
    }

    @Test("Vertical stacking with the target second keeps the target on top")
    func verticalStackTargetSecond() {
        let origins = DisplayLayoutPlanner.verticalOrigins(
            displays: [(1, 2160), (2, 1440)],
            menuBarID: 2
        )
        #expect(origins[2] == .zero)
        #expect(origins[1] == CGPoint(x: 0, y: 1440))
    }

    @Test("A single display stays at the origin")
    func singleDisplay() {
        let origins = DisplayLayoutPlanner.origins(
            displays: [(1, 3840)],
            menuBarID: 1
        )
        #expect(origins == [1: .zero])
    }
}

@Suite("Display test controller")
@MainActor
struct DisplayTestControllerTests {
    @Test("The snapshot reports the active displays")
    func snapshotMatchesSystem() {
        let snapshot = DisplayTestController.capture()
        let active = DisplayTestController.currentDisplays()
        #expect(snapshot.entries.count == active.count)
        #expect(!active.isEmpty)
        #expect(active.contains { $0.isMain })
    }
}
