//
//  MainWindowFactory.swift
//  Docky
//
//  Builds dock panels in code. The former MainWindow.xib only configured a
//  borderless MainWindow with a MainWindowContainerView; loading it once per
//  display also meant every extra panel briefly used shared layout metrics
//  before it was pinned. The programmatic window ends up with the same mask,
//  level, collection behavior and clear background (verified against the nib
//  before it was removed).
//

import AppKit

enum MainWindowFactory {
    static func make(ownsOverlays: Bool) -> MainWindow {
        let window = MainWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 270),
            styleMask: [],
            backing: .buffered,
            defer: false
        )
        // Values the nib carried; AppKit's programmatic defaults differ.
        window.tabbingMode = .disallowed
        window.allowsToolTipsWhenApplicationIsInactive = false
        window.autorecalculatesKeyViewLoop = false
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.contentView = MainWindowContainerView(
            frame: NSRect(x: 0, y: 0, width: 480, height: 270)
        )
        if ownsOverlays {
            window.markAsOverlayOwner()
        }
        // The nib path applied its first frame from awakeFromNib.
        window.refreshDisplayFrame()
        return window
    }
}
