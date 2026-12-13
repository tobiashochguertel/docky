//
//  AppFolderPopoverLayoutTests.swift
//  DockyTests
//
//  Geometry for the opened app-folder popover at the settings bookends
//  (56/96/128 pt) and with labels on or off. Complements the pointer pass:
//  this pins the size the host and the SwiftUI grid agree on, so a row cannot
//  be clipped or a cell sized differently from its window.
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("App folder popover layout")
struct AppFolderPopoverLayoutTests {
    private let iconSizes: [CGFloat] = [56, 96, 128]

    private func metrics(
        icon: CGFloat,
        labels: Bool,
        font: CGFloat = 11
    ) -> AppFolderPopoverView.Metrics {
        AppFolderPopoverView.Metrics(
            iconSize: icon,
            labelFontSize: font,
            showsLabels: labels
        )
    }

    @Test("Width is three cells plus spacing and padding")
    func widthFollowsIconSize() {
        for icon in iconSizes {
            let metrics = metrics(icon: icon, labels: true)
            let expected = 3 * icon + 2 * metrics.spacing + 2 * metrics.padding
            #expect(metrics.size(forAppCount: 9).width == expected)
        }
    }

    @Test("Labels never change the popover width")
    func labelsDoNotChangeWidth() {
        for icon in iconSizes {
            let withLabels = metrics(icon: icon, labels: true).size(forAppCount: 9)
            let withoutLabels = metrics(icon: icon, labels: false).size(forAppCount: 9)
            #expect(withLabels.width == withoutLabels.width)
        }
    }

    @Test("Labels reserve a row in every cell, taller at larger fonts")
    func labelsAddRowHeight() {
        for icon in iconSizes {
            let plain = metrics(icon: icon, labels: false)
            let labelled = metrics(icon: icon, labels: true)
            #expect(plain.labelRow == 0)
            #expect(labelled.labelRow > 0)
            #expect(labelled.cellHeight == icon + labelled.labelRow)

            let larger = metrics(icon: icon, labels: true, font: 14)
            #expect(larger.labelRow >= labelled.labelRow)
        }
    }

    @Test("Every row is accounted for below the height cap")
    func rowsFitBelowTheCap() {
        for icon in iconSizes {
            for labels in [true, false] {
                let metrics = metrics(icon: icon, labels: labels)
                for count in 1...15 {
                    let rows = Int(ceil(Double(count) / 3))
                    let grid = metrics.contentHeight(forRowCount: rows)
                    let chrome = metrics.padding * 2 + 42 + 16
                    let size = metrics.size(forAppCount: count)
                    if grid + chrome <= 620 {
                        #expect(size.height == grid + chrome, "icon \(icon) labels \(labels) count \(count)")
                    } else {
                        #expect(size.height == 620, "icon \(icon) labels \(labels) count \(count) should clamp")
                    }
                }
            }
        }
    }

    @Test("Larger icons make the same folder taller and wider")
    func largerIconsGrow() {
        let small = metrics(icon: 56, labels: true).size(forAppCount: 9)
        let medium = metrics(icon: 96, labels: true).size(forAppCount: 9)
        let large = metrics(icon: 128, labels: true).size(forAppCount: 9)
        #expect(small.width < medium.width && medium.width < large.width)
        #expect(small.height < medium.height && medium.height < large.height)
    }

    @Test("A clamped folder keeps the widest row intact")
    func clampedFolderKeepsAVisibleRow() {
        let metrics = metrics(icon: 128, labels: true)
        let size = metrics.size(forAppCount: 60)
        let rows = Int(ceil(60.0 / 3))
        #expect(size.height == 620)
        #expect(metrics.contentHeight(forRowCount: rows) > size.height)
        // One row still fits inside the cap with the header and padding.
        let chrome = metrics.padding * 2 + 42 + 16
        #expect(metrics.contentHeight(forRowCount: 1) + chrome <= 620)
    }
}
