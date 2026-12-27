//
//  DockyTestHelperApp.swift
//  DockyTestHelper
//
//  Minimal app used by the DockyTests integration suite: launches, opens
//  one titled window, and waits to be terminated. Gives WindowRegistry and
//  WorkspaceService a real process + AX window to observe end-to-end.
//
//  DOCKY_HELPER_MODE selects optional behaviour:
//    - "background": becomes an accessory app and closes its window shortly
//      after launch, while its process stays alive.
//    - "ignoreQuit": refuses a polite terminate request (for Force Kill tests).
//    - "badge": sets a dock badge label ("3") shortly after launch.
//

import AppKit

enum DockyTestHelper {
    static let windowTitle = "Docky Test Helper"
    static let defaultBadge = "3"

    static var mode: String {
        ProcessInfo.processInfo.environment["DOCKY_HELPER_MODE"] ?? ""
    }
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
        let mode = DockyTestHelper.mode
        if mode == "background" {
            NSApp.setActivationPolicy(.accessory)
        }

        let window = NSWindow(
            contentRect: NSRect(x: 240, y: 240, width: 320, height: 120),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        // Closing the window must leave the helper process alive for the
        // background-process integration mode.
        window.isReleasedWhenClosed = false
        window.title = DockyTestHelper.windowTitle
        window.makeKeyAndOrderFront(nil)
        self.window = window

        if mode == "background" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.window?.close()
            }
        }

        if mode == "badge" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                NSApp.dockTile.badgeLabel = DockyTestHelper.defaultBadge
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        DockyTestHelper.mode == "ignoreQuit" ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
