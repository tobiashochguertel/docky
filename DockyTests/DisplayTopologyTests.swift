//
//  DisplayTopologyTests.swift
//  DockyTests
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("Display topology")
struct DisplayTopologyTests {
    private func display(_ id: UInt32, _ name: String, x: CGFloat = 0) -> DisplayIdentity {
        DisplayIdentity(
            id: id,
            name: name,
            frame: CGRect(x: x, y: 0, width: 1920, height: 1080)
        )
    }

    @Test("The first display owns the menu bar, the rest are secondary")
    func ownership() {
        let topology = DisplayTopology(displays: [
            display(1, "Built-in"),
            display(2, "Studio Display", x: 1920),
        ])
        #expect(topology.menuBarDisplayID == 1)
        #expect(topology.secondaryDisplayIDs == [2])
        #expect(topology.contains(2))
        #expect(topology.display(2)?.name == "Studio Display")
    }

    @Test("A single display needs no extra panels and stays the owner")
    func singleDisplay() {
        let topology = DisplayTopology(displays: [display(1, "Built-in")])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: []
        )
        #expect(plan == DisplayWindowPlan(ownerDisplayID: 1, panelsToCreate: [], panelsToClose: []))
    }

    @Test("Two displays create exactly one extra panel")
    func twoDisplays() {
        let topology = DisplayTopology(displays: [
            display(1, "Built-in"),
            display(2, "Studio Display", x: 1920),
        ])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: []
        )
        #expect(plan.ownerDisplayID == 1)
        #expect(plan.panelsToCreate == [2])
        #expect(plan.panelsToClose.isEmpty)
    }

    @Test("Moving the menu bar re-pins the owner and swaps the extra panel")
    func menuBarMoves() {
        // Before: built-in owns the menu bar, display 2 has an extra panel.
        // After: display 2 owns it, built-in needs the extra panel instead.
        let topology = DisplayTopology(displays: [
            display(2, "Studio Display"),
            display(1, "Built-in", x: 1920),
        ])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: [2]
        )
        #expect(plan.ownerDisplayID == 2)
        #expect(plan.panelsToCreate == [1])
        #expect(plan.panelsToClose == [2])
    }

    @Test("A vanished display closes its panel and never duplicates")
    func displayRemoved() {
        let topology = DisplayTopology(displays: [display(1, "Built-in")])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: [2, 3]
        )
        #expect(plan.ownerDisplayID == 1)
        #expect(plan.panelsToCreate.isEmpty)
        #expect(plan.panelsToClose == [2, 3])
    }

    @Test("The owner display removed: the remaining display becomes the owner")
    func ownerDisplayRemoved() {
        let topology = DisplayTopology(displays: [display(2, "Studio Display")])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: []
        )
        #expect(plan.ownerDisplayID == 2)
        #expect(plan.panelsToCreate.isEmpty)
        #expect(plan.panelsToClose.isEmpty)
    }

    @Test("Three displays need two extra panels in screen order")
    func threeDisplays() {
        let topology = DisplayTopology(displays: [
            display(1, "Built-in"),
            display(2, "Left", x: -1920),
            display(3, "Right", x: 1920),
        ])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: [2]
        )
        #expect(plan.ownerDisplayID == 1)
        #expect(plan.panelsToCreate == [3])
        #expect(plan.panelsToClose.isEmpty)
    }

    @Test("Every other mode clears the owner pin and closes extra panels")
    func otherModesUnpin() {
        let topology = DisplayTopology(displays: [
            display(1, "Built-in"),
            display(2, "Studio Display", x: 1920),
        ])
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: false,
            existingExtraIDs: [2]
        )
        #expect(plan.ownerDisplayID == nil)
        #expect(plan.panelsToCreate.isEmpty)
        #expect(plan.panelsToClose == [2])
    }
}
