//
//  ContactSheet.swift
//  DockyTests
//
//  Composes labelled bitmap cells into one PNG for the opt-in visual
//  matrices (widget text size, folder popover).
//

import AppKit

enum ContactSheet {
    static func compose(
        _ items: [(label: String, rep: NSBitmapImageRep)],
        columns: Int
    ) -> Data? {
        let cellWidth = items.map(\.rep.pixelsWide).max() ?? 1
        let cellHeight = items.map(\.rep.pixelsHigh).max() ?? 1
        let rows = max(1, (items.count + columns - 1) / columns)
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
            NSAttributedString(
                string: item.label,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
                    .foregroundColor: NSColor.labelColor,
                ]
            ).draw(at: NSPoint(x: x + 16, y: y + cellHeight - 36))
        }

        NSGraphicsContext.restoreGraphicsState()
        return sheet.representation(using: .png, properties: [:])
    }
}
