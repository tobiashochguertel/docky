//
//  AppFolderPopoverMetricsTests.swift
//  DockyTests
//
//  Guards the opened app-folder sizing contract: the configured icon size is
//  the single input for cell size, spacing, padding, and window size, and the
//  label row must add space without breaking the grid or clipping a row.
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("App folder popover metrics")
struct AppFolderPopoverMetricsTests {
    private static let referenceLabelFontSize: CGFloat = 11
    private static let iconSizes: [CGFloat] = [56, 96, 128]

    private func metrics(
        iconSize: CGFloat,
        labels: Bool,
        labelFontSize: CGFloat = AppFolderPopoverMetricsTests.referenceLabelFontSize
    ) -> AppFolderPopoverView.Metrics {
        AppFolderPopoverView.Metrics(
            iconSize: iconSize,
            labelFontSize: labelFontSize,
            showsLabels: labels
        )
    }

    @Test("The default 96 pt icon reproduces the legacy cell geometry", arguments: [false, true])
    func defaultGeometry(showsLabels: Bool) {
        let metrics = self.metrics(iconSize: 96, labels: showsLabels)
        #expect(metrics.spacing == 12)
        #expect(metrics.padding == 20)
        #expect(metrics.size(forAppCount: 3).width == 352)
    }

    @Test("Window width tracks the configured icon size", arguments: [CGFloat(56), CGFloat(96), CGFloat(128)])
    func widthTracksIconSize(iconSize: CGFloat) {
        let metrics = self.metrics(iconSize: iconSize, labels: false)
        let columns = CGFloat(AppFolderPopoverView.columns)
        let size = metrics.size(forAppCount: AppFolderPopoverView.columns)
        #expect(size.width == columns * iconSize + (columns - 1) * metrics.spacing + metrics.padding * 2)
    }

    @Test("Labels add exactly one label row per grid row", arguments: [CGFloat(56), CGFloat(96), CGFloat(128)])
    func labelsAddUniformRow(iconSize: CGFloat) {
        let plain = self.metrics(iconSize: iconSize, labels: false)
        let labeled = self.metrics(iconSize: iconSize, labels: true)
        let rowHeight = TileLabelMetrics.rowHeight(fontSize: Self.referenceLabelFontSize)
        #expect(labeled.cellHeight == plain.cellHeight + rowHeight)

        for appCount in [1, 2, 3, 4, 7] {
            let plainSize = plain.size(forAppCount: appCount)
            let labeledSize = labeled.size(forAppCount: appCount)
            // Clamped popovers scroll instead of growing, so compare only
            // the sizes that still fit under the screen-bounded max height.
            guard labeledSize.height < AppFolderPopoverView.maxHeight else { continue }
            let rows = CGFloat(max(Int(ceil(Double(appCount) / Double(AppFolderPopoverView.columns))), 1))
            #expect(labeledSize.height - plainSize.height == rows * rowHeight)
        }
    }

    @Test("The label row is independent of the icon size")
    func labelRowStaysConstant() {
        let labelRows = Self.iconSizes.map { self.metrics(iconSize: $0, labels: true).labelRow }
        #expect(Set(labelRows).count == 1)
        #expect(labelRows.first == TileLabelMetrics.rowHeight(fontSize: Self.referenceLabelFontSize))
    }

    @Test("Height grows by exactly one cell plus spacing per added row", arguments: [CGFloat(56), CGFloat(96), CGFloat(128)])
    func heightGrowsPerRow(iconSize: CGFloat) {
        let metrics = self.metrics(iconSize: iconSize, labels: true)
        for rows in 1..<3 {
            let lower = metrics.size(forAppCount: rows * AppFolderPopoverView.columns).height
            let upper = metrics.size(forAppCount: (rows + 1) * AppFolderPopoverView.columns).height
            #expect(upper - lower == metrics.cellHeight + metrics.spacing)
        }
    }

    @Test("Every row fits inside the reported window height", arguments: [CGFloat(56), CGFloat(96), CGFloat(128)])
    func rowsFitInsideWindow(iconSize: CGFloat) {
        let maxHeight = AppFolderPopoverView.maxHeight
        for showsLabels in [false, true] {
            let metrics = self.metrics(iconSize: iconSize, labels: showsLabels)
            for appCount in 1...30 {
                let rows = max(Int(ceil(Double(appCount) / Double(AppFolderPopoverView.columns))), 1)
                let size = metrics.size(forAppCount: appCount)
                #expect(size.height <= maxHeight)
                if size.height < maxHeight {
                    // Unclamped: the window reserves both padding bands on
                    // top of the grid, so the last row is never cut off.
                    #expect(size.height >= metrics.contentHeight(forRowCount: rows) + metrics.padding * 2)
                } else {
                    // Clamped: the window stops at the maximum and the
                    // ScrollView takes over the remaining rows.
                    #expect(size.height == maxHeight)
                }
            }
        }
    }

    @Test("A labeled 14-app folder fits all rows without scrolling")
    func labeledFourteenAppsFits() {
        let metrics = self.metrics(iconSize: 96, labels: true)
        let fullHeight = metrics.contentHeight(forRowCount: 5)
            + metrics.padding * 2
            + AppFolderPopoverView.headerHeight
            + 16
        let size = metrics.size(forAppCount: 14)
        #expect(size.height == fullHeight)
        #expect(size.height < AppFolderPopoverView.maxHeight)
    }

    @Test("Oversized grids scroll instead of reporting a clipped height")
    func oversizedGridScrolls() {
        let maxHeight = AppFolderPopoverView.maxHeight
        let metrics = self.metrics(iconSize: 128, labels: true)
        let rows = 20
        #expect(metrics.contentHeight(forRowCount: rows) > maxHeight)
        #expect(metrics.size(forAppCount: rows * AppFolderPopoverView.columns).height == maxHeight)
    }
}
