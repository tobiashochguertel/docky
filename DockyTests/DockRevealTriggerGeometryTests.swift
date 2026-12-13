//
//  DockRevealTriggerGeometryTests.swift
//  DockyTests
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("Dock reveal trigger geometry")
struct DockRevealTriggerGeometryTests {
    private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let frame = CGRect(x: 600, y: 0, width: 720, height: 84)

    @Test("A top dock triggers along the top edge")
    func top() {
        let zone = DockRevealTriggerGeometry.zone(
            in: screen,
            frame: frame,
            position: .top
        )
        #expect(zone == CGRect(x: 600, y: 1078, width: 720, height: 2))
    }

    @Test("A bottom dock triggers along the bottom edge")
    func bottom() {
        let zone = DockRevealTriggerGeometry.zone(
            in: screen,
            frame: frame,
            position: .bottom
        )
        #expect(zone == CGRect(x: 600, y: 0, width: 720, height: 2))
    }

    @Test("A left dock triggers along the left edge")
    func left() {
        let zone = DockRevealTriggerGeometry.zone(
            in: screen,
            frame: frame,
            position: .left
        )
        #expect(zone == CGRect(x: 0, y: 0, width: 2, height: 84))
    }

    @Test("A right dock triggers along the right edge")
    func right() {
        let zone = DockRevealTriggerGeometry.zone(
            in: screen,
            frame: frame,
            position: .right
        )
        #expect(zone == CGRect(x: 1918, y: 0, width: 2, height: 84))
    }

    @Test("Every position stays inside its own screen")
    func containment() {
        for position in [
            ResolvedDockWindowPosition.top,
            .bottom,
            .left,
            .right,
        ] {
            let zone = DockRevealTriggerGeometry.zone(
                in: screen,
                frame: frame,
                position: position
            )
            #expect(screen.contains(zone), "\(position) zone escaped the screen")
        }
    }

    @Test("A zone on one display never touches a neighbouring display")
    func disjointFromNeighbouringScreen() {
        let secondScreen = CGRect(x: 1920, y: 0, width: 2560, height: 1440)
        for position in [
            ResolvedDockWindowPosition.top,
            .bottom,
            .left,
            .right,
        ] {
            let zone = DockRevealTriggerGeometry.zone(
                in: screen,
                frame: frame,
                position: position
            )
            #expect(
                !zone.intersects(secondScreen),
                "\(position) zone reached the neighbouring display"
            )
        }
    }

    @Test("A vertical dock follows the visible edge when the system Dock insets it")
    func verticalUsesVisibleBounds() {
        // The visible frame loses the system Dock on the right and the menu bar.
        let visible = CGRect(x: 0, y: 0, width: 1840, height: 1055)
        let zone = DockRevealTriggerGeometry.zone(
            in: visible,
            frame: CGRect(x: 1756, y: 200, width: 84, height: 640),
            position: .right
        )
        #expect(zone == CGRect(x: 1838, y: 200, width: 2, height: 640))
    }
}
