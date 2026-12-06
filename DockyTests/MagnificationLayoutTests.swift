//
//  MagnificationLayoutTests.swift
//  DockyTests
//
//  Guards the split between a tile's magnifiable icon side and its
//  constant accessory extent. Dock labels use this contract: the label
//  slot affects the complete tile footprint, but it must not become part
//  of the cosine falloff's icon growth.
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("Dock magnification layout")
struct MagnificationLayoutTests {
    @Test("Accessory extent stays constant while only the icon side grows")
    func accessoryExtentDoesNotMagnify() {
        let restIconSize: CGFloat = 48
        let accessoryExtent: CGFloat = 20
        let restTileExtent = restIconSize + accessoryExtent
        let model = DockMagnificationModel(
            baseSize: restIconSize,
            maxSize: 72,
            influenceRadius: restIconSize * 2.5,
            strength: 1,
            cursorAxisLocation: 42
        )

        let layout = DockMagnificationLayout(
            items: [
                .init(id: "labeled", restExtent: restTileExtent, magnifies: true)
            ],
            spacing: 4,
            edgePadding: 8,
            restIconSize: restIconSize,
            model: model,
            cursor: 42,
            magnifiedExtent: { _, iconSize in iconSize + accessoryExtent }
        )

        #expect(layout.iconSizes["labeled"] == 72)
        #expect(layout.totalGrowth == 24)
        #expect(layout.anchoredMag == 54)
    }
}
