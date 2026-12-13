//
//  DockInteractionRouterTests.swift
//  DockyTests
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("Dock interaction router")
struct DockInteractionRouterTests {
    private let owner = DockPanelCandidate(
        frame: CGRect(x: 0, y: 0, width: 1920, height: 74),
        isVisible: true,
        ownsOverlays: true
    )
    private let extra = DockPanelCandidate(
        frame: CGRect(x: 1920, y: 0, width: 2560, height: 74),
        isVisible: true,
        ownsOverlays: false
    )

    @Test("The panel under the pointer wins in all-displays mode")
    func pointerWins() {
        #expect(
            DockInteractionRouter.pick(
                point: CGPoint(x: 2200, y: 30),
                candidates: [owner, extra],
                allDisplays: true
            ) == 1
        )
    }

    @Test("A point outside every panel falls back to the overlay owner")
    func fallsBackToOwner() {
        #expect(
            DockInteractionRouter.pick(
                point: CGPoint(x: 2200, y: 900),
                candidates: [owner, extra],
                allDisplays: true
            ) == 0
        )
    }

    @Test("A hidden panel under the pointer is not selected")
    func hiddenPanelIgnored() {
        let hidden = DockPanelCandidate(
            frame: extra.frame,
            isVisible: false,
            ownsOverlays: false
        )
        #expect(
            DockInteractionRouter.pick(
                point: CGPoint(x: 2200, y: 30),
                candidates: [owner, hidden],
                allDisplays: true
            ) == 0
        )
    }

    @Test("Single-panel modes always use the owner")
    func singlePanelModes() {
        #expect(
            DockInteractionRouter.pick(
                point: CGPoint(x: 2200, y: 30),
                candidates: [owner, extra],
                allDisplays: false
            ) == 0
        )
    }

    @Test("No panels means no anchor")
    func empty() {
        #expect(
            DockInteractionRouter.pick(
                point: .zero,
                candidates: [],
                allDisplays: true
            ) == nil
        )
    }
}
