//
//  DualDisplayTests.swift
//  DockyTests
//
//  Real two-screen coverage for ADR-0002. Skips cleanly on one screen; set
//  docky.requireDualDisplayTests to make the skip a failure instead.
//

import AppKit
import Testing
@testable import Docky

@Suite("Dual display")
@MainActor
struct DualDisplayTests {
    @Test("Topology matches the attached screens")
    func topologyMatchesScreens() throws {
        guard let screens = DualDisplayTestSupport.screensOrExplain() else { return }
        let topology = DisplayTopology.current()

        #expect(topology.displays.count == screens.count)
        #expect(topology.menuBarDisplayID == MainWindow.displayID(for: screens[0]))
        #expect(
            topology.secondaryDisplayIDs
                == screens.dropFirst().compactMap(MainWindow.displayID(for:))
        )
    }

    @Test("All-displays plan creates one panel per secondary screen")
    func planCreatesOnePanelPerSecondary() throws {
        guard let screens = DualDisplayTestSupport.screensOrExplain() else { return }
        let topology = DisplayTopology.current()
        let plan = DisplayWindowPlanner.plan(
            topology: topology,
            allDisplays: true,
            existingExtraIDs: []
        )

        #expect(plan.ownerDisplayID == MainWindow.displayID(for: screens[0]))
        #expect(
            plan.panelsToCreate
                == screens.dropFirst().compactMap(MainWindow.displayID(for:))
        )
        #expect(plan.panelsToClose.isEmpty)
    }

    @Test("Panels pin to their own screen and never to the neighbour")
    func panelsPinToTheirScreen() throws {
        guard let screens = DualDisplayTestSupport.screensOrExplain() else { return }
        let owner = MainWindowFactory.make(ownsOverlays: true)
        let extra = MainWindowFactory.make(ownsOverlays: false)
        defer {
            owner.close()
            extra.close()
        }

        owner.pin(to: screens[0])
        extra.pin(to: screens[1])

        #expect(owner.assignedDisplayID == MainWindow.displayID(for: screens[0]))
        #expect(extra.assignedDisplayID == MainWindow.displayID(for: screens[1]))
        #expect(owner.title.contains(screens[0].localizedName))
        #expect(extra.title.contains(screens[1].localizedName))

        // Each panel's frame belongs to its own screen (small tolerance for
        // menu-bar and system-Dock insets).
        #expect(screens[0].frame.insetBy(dx: -2, dy: -2).contains(owner.frame))
        #expect(screens[1].frame.insetBy(dx: -2, dy: -2).contains(extra.frame))
    }

    @Test("The owner panel is the one that hosts overlays")
    func ownerHostsOverlays() throws {
        guard let screens = DualDisplayTestSupport.screensOrExplain() else { return }
        let owner = MainWindowFactory.make(ownsOverlays: true)
        let extra = MainWindowFactory.make(ownsOverlays: false)
        defer {
            owner.close()
            extra.close()
        }
        owner.pin(to: screens[0])
        extra.pin(to: screens[1])
        #expect(owner.ownsOverlays)
        #expect(extra.ownsOverlays == false)
    }
}
