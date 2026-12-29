//
//  PerformanceHUD.swift
//  Docky
//
//  The floating Performance Inspector panel. The report registry and the
//  view live elsewhere; this file owns the non-activating window, its
//  remembered frame and the screenshot hook.
//

import AppKit
import SwiftUI

@MainActor
final class PerformanceHUDController {
    static let shared = PerformanceHUDController()

    private static let defaultSize = NSSize(width: 760, height: 640)
    private static let minimumSize = NSSize(width: 640, height: 480)

    private var panel: NSPanel?
    private var hostingController: NSHostingController<PerformanceInspectorView>?

    private init() {}

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func setVisible(_ visible: Bool) {
        if visible {
            show()
        } else {
            hide()
        }
    }

    func show() {
        #if DEBUG
        installSampleReportIfRequested()
        #endif
        if panel == nil {
            panel = makePanel()
        }
        position()
        let start = ContinuousClock.now
        panel?.orderFrontRegardless()
        DockyLog.timing("compositor.hud", "performance HUD order front", start.duration(to: .now))
        DockyLog.write(
            .debug,
            "compositor.hud",
            "performance HUD shown backdrop=\(DockyPreferences.shared.effectiveDisablesGlassLook ? "solid" : "material")"
        )

        #if DEBUG
        // Documentation/probe hook: render the panel itself to a PNG without
        // needing Screen Recording permission for the terminal.
        if let path = ProcessInfo.processInfo.environment["DOCKY_HUD_SNAPSHOT"] {
            let delay = ProcessInfo.processInfo.environment["DOCKY_HUD_SNAPSHOT_DELAY"]
                .flatMap(Double.init) ?? 14
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.writeSnapshot(to: path)
            }
        }
        #endif
    }

    #if DEBUG
    /// Documentation hook: `DOCKY_INSPECTOR_SAMPLE=1` fills the panel with the
    /// design's Open Settings report so the real SwiftUI layout can be
    /// rendered to a PNG without walking the UI.
    private func installSampleReportIfRequested() {
        let sampleMode = ProcessInfo.processInfo.environment["DOCKY_INSPECTOR_SAMPLE"]
        guard sampleMode == "1" || sampleMode == "failed",
              !PerformanceReportStore.shared.reports.contains(where: { $0.title == "Open Settings" })
        else { return }

        let store = PerformanceReportStore.shared
        let calendar = Calendar.current
        let started = (
            calendar.date(bySettingHour: 9, minute: 18, second: 6, of: Date()) ?? Date()
        ).addingTimeInterval(0.120)
        let reportID = store.beginReport(
            title: "Open Settings",
            context: "Docky dock bar → context menu → Settings…",
            summary: "This report measures: invoking “Settings…” until the window accepts "
                + "keyboard input and the first pane is installed.",
            at: started
        )
        store.addForegroundStep(
            to: reportID,
            name: "Menu action",
            definition: "The “Settings…” menu item was invoked; starts the report clock.",
            start: started,
            durationMilliseconds: 0
        )
        store.addForegroundStep(
            to: reportID,
            name: "Window shown",
            definition: "Synchronous show: switch to a regular app, order the window front.",
            start: started,
            durationMilliseconds: 35
        )
        store.addForegroundStep(
            to: reportID,
            name: "Window ready",
            definition: "The window accepts keyboard input. This is the number behind "
                + "“Settings takes a while”.",
            start: started.addingTimeInterval(0.035),
            durationMilliseconds: 83
        )
        store.addForegroundStep(
            to: reportID,
            name: "Pane installed",
            definition: "Selection until the pane view is installed.",
            start: started.addingTimeInterval(0.118),
            durationMilliseconds: 20
        )
        store.addBackgroundStep(
            to: reportID,
            name: "Prewarm",
            definition: "Builds the Settings window controller in the background.",
            start: started.addingTimeInterval(-2.717),
            durationMilliseconds: 317,
            cause: "App launch · 09:18:03.4"
        )
        if sampleMode == "failed" {
            store.fail(reportID, at: started.addingTimeInterval(2))
        } else {
            store.finish(reportID, at: started.addingTimeInterval(0.138))
        }
    }

    private func writeSnapshot(to path: String) {
        let selection = ProcessInfo.processInfo.environment["DOCKY_INSPECTOR_SELECT"]
        if selection == "open-settings",
           let report = PerformanceReportStore.shared.reports.last(where: { $0.title == "Open Settings" }) {
            PerformanceReportStore.shared.select(report.id)
        } else if selection == "app-launch",
                  let report = PerformanceReportStore.shared.reports.last(where: { $0.title == "App launch" }) {
            PerformanceReportStore.shared.select(report.id)
        } else if selection == "app-icons",
                  let report = PerformanceReportStore.shared.reports.first(where: { $0.title == "App Icons pane" }) {
            PerformanceReportStore.shared.select(report.id)
        }
        guard let view = panel?.contentView,
              let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(using: .png, properties: [:]) else {
            return
        }
        try? data.write(to: URL(fileURLWithPath: path))
    }
    #endif

    func hide() {
        panel?.orderOut(nil)
    }

    func clear() {
        PerformanceReportStore.shared.clear()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Performance Inspector"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentMinSize = Self.minimumSize
        panel.setFrameAutosaveName("DockyPerformanceInspector")

        // Use contentView, not contentViewController: a hosting controller
        // makes the panel adopt the SwiftUI view's fitting size, which is 0
        // before layout, collapsing it to a 0x24 title-bar strip.
        let hosting = NSHostingController(
            rootView: PerformanceInspectorView(store: .shared)
        )
        hosting.view.frame = NSRect(origin: .zero, size: Self.defaultSize)
        hosting.view.autoresizingMask = [.width, .height]
        hostingController = hosting
        panel.contentView = hosting.view
        panel.setContentSize(Self.defaultSize)
        return panel
    }

    private func position() {
        guard let panel else { return }

        // Follow the pointer: the panel should appear on the display the user
        // is working on, not on whichever screen happens to be "main".
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }

        let visible = screen.visibleFrame
        var size = panel.frame.size
        if size.width < 100 || size.height < 100 {
            size = Self.defaultSize
        }
        let margin: CGFloat = 16

        // Top-right, clamped so the whole panel is always inside the visible
        // area. Without the clamp a small or rearranged display can leave the
        // panel partly off-screen.
        let origin = NSPoint(
            x: max(visible.minX + margin, visible.maxX - size.width - margin),
            y: max(visible.minY + margin, visible.maxY - size.height - margin)
        )
        panel.setFrameOrigin(origin)

        // Diagnostics for screenshots and bug reports.
        let screenIndex = (NSScreen.screens.firstIndex { $0 === screen } ?? 0) + 1
        let defaults = UserDefaults.standard
        defaults.set("\(panel.frame)", forKey: "docky.perfHUD.lastFrame")
        defaults.set("\(visible)", forKey: "docky.perfHUD.visibleFrame")
        defaults.set("\(screen.frame)", forKey: "docky.perfHUD.screenFrame")
        defaults.set(screenIndex, forKey: "docky.perfHUD.screenIndex")
    }
}
