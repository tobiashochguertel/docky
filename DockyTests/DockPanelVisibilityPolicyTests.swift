//
//  DockPanelVisibilityPolicyTests.swift
//  DockyTests
//
//  Pins the in-place hidden-panel contract that replaces the off-screen
//  park: hidden is zero alpha plus no hit testing at the same resting
//  origin, and only the edge strip counts as pointer presence while hidden.
//  The resting-origin cases guard the stacked-display regression
//  (upstream issues #47/#117), where an off-screen park lands inside the
//  neighbouring screen's visible area.
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("DockPanelVisibilityPolicy")
@MainActor
struct DockPanelVisibilityPolicyTests {

    // MARK: - Presentation

    @Test("Hidden keeps the panel in place at zero alpha, ignoring mouse events")
    func hiddenPresentation() {
        let presentation = DockPanelVisibilityPolicy.presentation(for: .hidden)
        #expect(presentation.alpha == 0)
        #expect(presentation.ignoresMouseEvents)
    }

    @Test("Visible is opaque and hit-testable")
    func visiblePresentation() {
        let presentation = DockPanelVisibilityPolicy.presentation(for: .visible)
        #expect(presentation.alpha == 1)
        #expect(!presentation.ignoresMouseEvents)
    }

    // MARK: - Pointer containment

    private let frame = CGRect(x: 100, y: 900, width: 800, height: 70)
    private var edgeStrip: CGRect {
        CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 2)
    }

    @Test("Hidden panel does not treat its invisible body as pointer presence")
    func hiddenBodyIsInert() {
        let middleOfDock = CGPoint(x: frame.midX, y: frame.minY + 40)
        #expect(!DockPanelVisibilityPolicy.pointerIsInside(
            visibility: .hidden,
            frame: frame,
            revealTriggerZone: edgeStrip,
            location: middleOfDock
        ))
    }

    @Test("Hidden panel reveals from the edge strip")
    func hiddenEdgeStripReveals() {
        #expect(DockPanelVisibilityPolicy.pointerIsInside(
            visibility: .hidden,
            frame: frame,
            revealTriggerZone: edgeStrip,
            location: CGPoint(x: frame.midX, y: frame.minY + 1)
        ))
    }

    @Test("Visible panel counts its whole frame and the strip")
    func visibleFrameCounts() {
        #expect(DockPanelVisibilityPolicy.pointerIsInside(
            visibility: .visible,
            frame: frame,
            revealTriggerZone: edgeStrip,
            location: CGPoint(x: frame.midX, y: frame.minY + 40)
        ))
        #expect(DockPanelVisibilityPolicy.pointerIsInside(
            visibility: .visible,
            frame: frame,
            revealTriggerZone: edgeStrip,
            location: CGPoint(x: frame.midX, y: frame.minY + 1)
        ))
    }

    @Test("Pointer outside both the frame and the strip is not presence")
    func outsideIsNotPresence() {
        let outside = CGPoint(x: frame.maxX + 40, y: frame.minY + 40)
        for visibility in [DockPanelVisibility.hidden, .visible] {
            #expect(!DockPanelVisibilityPolicy.pointerIsInside(
                visibility: visibility,
                frame: frame,
                revealTriggerZone: edgeStrip,
                location: outside
            ))
        }
    }

    // MARK: - Resting origin stays inside the target screen

    /// A secondary screen stacked above the primary: its bottom edge is the
    /// shared edge where the old park position rendered on the neighbour.
    private let stackedScreen = CGRect(x: 0, y: 900, width: 1920, height: 1080)
    private let dockSize = CGSize(width: 800, height: 70)

    private func restingRect(_ position: ResolvedDockWindowPosition) -> CGRect {
        CGRect(
            origin: MainWindow.restingOrigin(in: stackedScreen, size: dockSize, position: position),
            size: dockSize
        )
    }

    @Test("Bottom dock rests at the screen's bottom edge, never below it")
    func bottomStaysInside() {
        let rect = restingRect(.bottom)
        #expect(rect.minY == stackedScreen.minY)
        #expect(rect.minY != stackedScreen.minY - dockSize.height)
        #expect(stackedScreen.contains(rect))
    }

    @Test("Top dock rests at the screen's top edge, never above it")
    func topStaysInside() {
        let rect = restingRect(.top)
        #expect(rect.maxY == stackedScreen.maxY)
        #expect(stackedScreen.contains(rect))
    }

    @Test("Left dock rests at the screen's left edge, never outside it")
    func leftStaysInside() {
        let rect = restingRect(.left)
        #expect(rect.minX == stackedScreen.minX)
        #expect(rect.minX != stackedScreen.minX - dockSize.width)
        #expect(stackedScreen.contains(rect))
    }

    @Test("Right dock rests at the screen's right edge, never outside it")
    func rightStaysInside() {
        let rect = restingRect(.right)
        #expect(rect.maxX == stackedScreen.maxX)
        #expect(rect.maxX != stackedScreen.maxX + dockSize.width)
        #expect(stackedScreen.contains(rect))
    }
}
