//
//  DockPointerRouterTests.swift
//  DockyTests
//

import AppKit
import Testing
@testable import Docky

@Suite("Dock pointer router")
@MainActor
struct DockPointerRouterTests {
    private func mouseEvent(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: 10, y: 10),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        )!
    }

    @Test("An event reaches only the registrations whose mask matches")
    func dispatchesByMask() {
        let router = DockPointerRouter(installsMonitors: false)
        let first = MainWindowFactory.make(ownsOverlays: false)
        let second = MainWindowFactory.make(ownsOverlays: false)
        defer {
            first.close()
            second.close()
        }

        var firstCalls = 0
        var secondCalls = 0
        router.setMask([.leftMouseDragged], channel: .reveal, for: first) { _ in
            firstCalls += 1
        }
        router.setMask([.mouseMoved], channel: .screenChange, for: second) { _ in
            secondCalls += 1
        }

        router.dispatch(mouseEvent(.leftMouseDragged))
        #expect(firstCalls == 1)
        #expect(secondCalls == 0)

        router.dispatch(mouseEvent(.mouseMoved))
        #expect(firstCalls == 1)
        #expect(secondCalls == 1)
    }

    @Test("The installed mask is the union of every registration")
    func unionMask() {
        let router = DockPointerRouter(installsMonitors: false)
        let panel = MainWindowFactory.make(ownsOverlays: false)
        defer { panel.close() }

        router.setMask([.leftMouseDragged], channel: .reveal, for: panel) { _ in }
        router.setMask([.mouseMoved], channel: .screenChange, for: panel) { _ in }
        #expect(router.currentMask.contains(.leftMouseDragged))
        #expect(router.currentMask.contains(.mouseMoved))
    }

    @Test("An empty mask unregisters the channel")
    func clearsMask() {
        let router = DockPointerRouter(installsMonitors: false)
        let panel = MainWindowFactory.make(ownsOverlays: false)
        defer { panel.close() }

        var calls = 0
        router.setMask([.mouseMoved], channel: .reveal, for: panel) { _ in calls += 1 }
        router.setMask([], channel: .reveal, for: panel) { _ in }
        router.dispatch(mouseEvent(.mouseMoved))
        #expect(calls == 0)
        #expect(router.currentMask.isEmpty)
    }

    @Test("Removing a panel stops delivery")
    func removesPanel() {
        let router = DockPointerRouter(installsMonitors: false)
        let panel = MainWindowFactory.make(ownsOverlays: false)
        defer { panel.close() }

        var calls = 0
        router.setMask([.mouseMoved], channel: .reveal, for: panel) { _ in calls += 1 }
        router.remove(panel)
        router.dispatch(mouseEvent(.mouseMoved))
        #expect(calls == 0)
    }
}
