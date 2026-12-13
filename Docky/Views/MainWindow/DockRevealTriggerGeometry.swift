//
//  DockRevealTriggerGeometry.swift
//  Docky
//
//  The 2-point strip along one screen edge that reveals an autohidden dock.
//  Extracted from MainWindow so the "zone belongs to this screen" invariant
//  can be verified without a second display.
//

import CoreGraphics

enum DockRevealTriggerGeometry {
    static let thickness: CGFloat = 2

    /// The trigger strip for one dock window.
    ///
    /// `screenBounds` must be the bounds of the window's own target screen:
    /// the strip is pinned to one of its four edges and spans the resting
    /// dock frame along that edge. Because both inputs come from the same
    /// resolved screen, the result cannot land on another display.
    static func zone(
        in screenBounds: CGRect,
        frame: CGRect,
        position: ResolvedDockWindowPosition
    ) -> CGRect {
        let thickness = thickness

        switch position {
        case .top:
            return CGRect(
                x: frame.minX,
                y: screenBounds.maxY - thickness,
                width: frame.width,
                height: thickness
            )
        case .bottom:
            return CGRect(
                x: frame.minX,
                y: screenBounds.minY,
                width: frame.width,
                height: thickness
            )
        case .left:
            return CGRect(
                x: screenBounds.minX,
                y: frame.minY,
                width: thickness,
                height: frame.height
            )
        case .right:
            return CGRect(
                x: screenBounds.maxX - thickness,
                y: frame.minY,
                width: thickness,
                height: frame.height
            )
        }
    }
}
