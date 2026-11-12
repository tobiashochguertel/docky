//
//  DockyTestHelperApp.swift
//  DockyTestHelper
//
//  Minimal app used by the DockyTests integration suite: launches, opens
//  one titled window, and waits to be terminated. Gives WindowRegistry and
//  WorkspaceService a real process + AX window to observe end-to-end.
//

import AppKit

enum DockyTestHelper {
    static let windowTitle = "Docky Test Helper"
}

@main
struct DockyTestHelperMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 240, y: 240, width: 320, height: 120),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = DockyTestHelper.windowTitle
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }
}
