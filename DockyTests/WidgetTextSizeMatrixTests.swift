//
//  WidgetTextSizeMatrixTests.swift
//  DockyTests
//
//  Renders the real Settings text-size preview at 80/100/125/150 % into one
//  contact sheet, and audits any installed third-party widget for the preview
//  inclusion decision. Opt-in because it loads external widget bundles and
//  writes a PNG:
//
//    defaults write gt.quintero.Docky docky.runPreviewAudit -bool YES
//    mise run docky:preview-matrix
//

import AppKit
import SwiftUI
import Testing
@testable import Docky

@Suite(
    "Widget text size matrix",
    .enabled(if: UserDefaults.standard.bool(forKey: "docky.runPreviewAudit"))
)
@MainActor
struct WidgetTextSizeMatrixTests {
    private static let percentages = [80, 100, 125, 150]

    @Test("All four scales render and differ")
    func contactSheet() throws {
        let preferences = DockyPreferences.shared
        let original = preferences.widgetTextScale
        defer { preferences.widgetTextScale = original }

        var rendered: [(label: String, rep: NSBitmapImageRep)] = []
        for percent in Self.percentages {
            let rep = try #require(renderPreview(percent: percent), "no bitmap at \(percent)%")
            #expect(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
            rendered.append(("\(percent)%", rep))
        }

        let pngs = try rendered.map { try #require($0.rep.representation(using: .png, properties: [:])) }
        for first in 0..<pngs.count {
            for second in (first + 1)..<pngs.count {
                #expect(pngs[first] != pngs[second], "scales \(rendered[first].label) and \(rendered[second].label) render identically")
            }
        }

        let sheet = try #require(contactSheet(rendered))
        let url = Self.outputURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try sheet.write(to: url)
        print("widget text size matrix: \(url.path)")
    }

    @Test("Installed third-party widgets are fast, painted and not focusable")
    func externalWidgetAudit() throws {
        ExternalWidgetLoader.shared.discoverAndLoad()
        let registrations = ExternalWidgetRegistry.shared.registrations
        guard !registrations.isEmpty else {
            print("no external widgets installed; preview inclusion not exercised")
            return
        }

        for registration in registrations {
            let started = ContinuousClock.now
            let view = registration.view(
                cornerRadius: 12,
                renderedSpan: .three,
                isWithinStack: true,
                isExpanded: false,
                isExpandedPreviewOpen: false
            )
            view.frame = NSRect(x: 0, y: 0, width: 240, height: 80)
            view.layoutSubtreeIfNeeded()
            let elapsed = started.duration(to: .now)

            var focusable = 0
            var pending: [NSView] = [view]
            while let next = pending.popLast() {
                if next is NSTextField || next is NSSearchField || next is NSTextView {
                    focusable += 1
                }
                pending.append(contentsOf: next.subviews)
            }

            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            #expect(png.count > 1_000, "\(registration.metadata.identifier) rendered blank")
            #expect(elapsed < .seconds(1), "\(registration.metadata.identifier) render is slow")
            #expect(focusable == 0, "\(registration.metadata.identifier) contains a focusable text field")
            print(
                "external widget \(registration.metadata.identifier): "
                    + "render=\(Int(elapsed.milliseconds.rounded())) ms focusable=\(focusable)"
            )
        }
    }

    // MARK: - Rendering

    private static var outputURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Logs/Docky", directoryHint: .isDirectory)
            .appending(path: "widget-text-size-matrix.png", directoryHint: .notDirectory)
    }

    private func renderPreview(percent: Int) -> NSBitmapImageRep? {
        DockyPreferences.shared.widgetTextScale = CGFloat(percent) / 100
        let hosting = NSHostingView(rootView: WidgetTextSizePreview())
        hosting.frame = NSRect(x: 0, y: 0, width: 520, height: 260)
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            return nil
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }

    private func contactSheet(
        _ items: [(label: String, rep: NSBitmapImageRep)]
    ) -> Data? {
        let cellWidth = items.map(\.rep.pixelsWide).max() ?? 1_040
        let cellHeight = items.map(\.rep.pixelsHigh).max() ?? 520
        let columns = 2
        let rows = (items.count + columns - 1) / columns
        guard let sheet = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: cellWidth * columns,
            pixelsHigh: cellHeight * rows,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: sheet)
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: 0, y: 0, width: sheet.pixelsWide, height: sheet.pixelsHigh).fill()

        for (index, item) in items.enumerated() {
            let column = index % columns
            let row = index / columns
            let x = column * cellWidth
            let y = (rows - 1 - row) * cellHeight
            item.rep.draw(in: NSRect(x: x, y: y, width: cellWidth, height: cellHeight))
            let label = NSAttributedString(
                string: item.label,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
                    .foregroundColor: NSColor.labelColor,
                ]
            )
            label.draw(at: NSPoint(x: x + 16, y: y + cellHeight - 36))
        }

        NSGraphicsContext.restoreGraphicsState()
        return sheet.representation(using: .png, properties: [:])
    }
}
