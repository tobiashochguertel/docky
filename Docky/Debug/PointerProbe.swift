#if DEBUG
//
//  PointerProbe.swift
//  Docky
//
//  Opt-in automation for the live pointer path: reveal on each panel's edge
//  strip, hide when the pointer leaves, and hover/magnification on the panel
//  itself. It posts real mouse moves with CGEvent and asserts the window
//  alpha and DockMagnificationService state, so no human pointer is needed.
//
//  Launched with DOCKY_POINTER_PROBE=1 by `mise run docky:pointer-probe`.
//

import AppKit
import CoreGraphics

@MainActor
final class PointerProbe {
    static let shared = PointerProbe()

    private static let reportURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: "Library/Logs/Docky", directoryHint: .isDirectory)
        .appending(path: "pointer-probe.md", directoryHint: .notDirectory)

    private var lines: [String] = []
    private var failures = 0

    private init() {}

    func start() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            await run()
        }
    }

    private func run() async {
        let preferences = DockyPreferences.shared
        let displaySnapshot = DisplayTestController.capture()
        defer { try? DisplayTestController.restore(displaySnapshot) }
        let originalAutohide = preferences.autohidesWindow
        let originalTarget = preferences.windowDisplayTarget
        let originalMagnification = DockSettingsService.shared.magnification
        // The strength assertions need magnification on; own it for the run.
        DockSettingsService.shared.setMagnification(true)
        let magnificationOn = true

        lines.append("# Docky pointer probe")
        lines.append("")
        lines.append("- screens: \(NSScreen.screens.count)")
        lines.append("- system magnification: \(magnificationOn)")
        lines.append("")

        preferences.autohidesWindow = true
        if NSScreen.screens.count > 1 {
            preferences.windowDisplayTarget = .allDisplays
        }
        try? await Task.sleep(for: .seconds(1.5))

        // Park the pointer away from every dock before asserting the hidden
        // state, so a cursor left on an edge does not count as a reveal.
        if let main = NSScreen.main {
            await movePointer(to: NSPoint(x: main.frame.midX, y: main.frame.midY + 300))
        }
        try? await Task.sleep(for: .milliseconds(800))

        let panels = NSApp.windows.compactMap { $0 as? MainWindow }
        record(
            "panel count matches screens",
            panels.count == (preferences.windowDisplayTarget == .allDisplays ? NSScreen.screens.count : 1),
            "panels=\(panels.count) screens=\(NSScreen.screens.count) target=\(preferences.windowDisplayTarget.rawValue)"
        )

        for (index, panel) in panels.enumerated() {
            await test(panel, index: index, magnificationOn: magnificationOn)
        }
        await assertPerformanceReports(panels: panels)
        await testDisplayTransitions(displaySnapshot)
        await testStackedDisplays(displaySnapshot)

        DockSettingsService.shared.setMagnification(originalMagnification)
        preferences.autohidesWindow = originalAutohide
        preferences.windowDisplayTarget = originalTarget
        writeReport()
        try? await Task.sleep(for: .milliseconds(300))
        NSApp.terminate(nil)
    }

    private func test(_ panel: MainWindow, index: Int, magnificationOn: Bool) async {
        guard let screen = panel.screen ?? NSScreen.screens.first(where: {
            MainWindow.displayID(for: $0) == panel.assignedDisplayID
        }) else {
            record("panel \(index) has a screen", false, "no screen")
            return
        }
        let position = DockyPreferences.shared.windowPosition.resolved(
            systemOrientation: DockSettingsService.shared.orientation
        )
        let bounds = position.isVertical ? screen.visibleFrame : screen.frame
        let zone = DockRevealTriggerGeometry.zone(
            in: bounds,
            frame: panel.frame,
            position: position
        )
        let displayID = panel.assignedDisplayID.map(String.init) ?? "?"

        record(
            "panel \(index) starts hidden (display \(displayID))",
            panel.alphaValue < 0.1,
            "alpha=\(String(format: "%.2f", panel.alphaValue)) zone=\(zone)"
        )

        await movePointer(to: NSPoint(x: zone.midX, y: zone.midY))
        try? await Task.sleep(for: .milliseconds(900))
        if panel.alphaValue < 0.9 {
            // The glide's first pass can land before the panel is ready; one
            // repeat makes the reveal deterministic on a slow display.
            await movePointer(to: NSPoint(x: zone.midX, y: zone.midY))
            try? await Task.sleep(for: .milliseconds(900))
        }
        record(
            "panel \(index) reveals from its edge strip",
            panel.alphaValue > 0.9,
            "alpha=\(String(format: "%.2f", panel.alphaValue))"
        )

        await movePointer(to: NSPoint(x: screen.frame.midX, y: screen.frame.midY + 300))
        try? await Task.sleep(for: .milliseconds(900))
        record(
            "panel \(index) hides when the pointer leaves",
            panel.alphaValue < 0.1,
            "alpha=\(String(format: "%.2f", panel.alphaValue))"
        )

        // Reveal again, then hover the panel body for magnification. The
        // reveal must be confirmed first: while hidden, only the edge strip
        // counts, so moving into the body would never show the panel.
        await movePointer(to: NSPoint(x: zone.midX, y: zone.midY))
        try? await Task.sleep(for: .milliseconds(800))
        if panel.alphaValue < 0.9 {
            await movePointer(to: NSPoint(x: zone.midX, y: zone.midY))
            try? await Task.sleep(for: .milliseconds(800))
        }
        let visibleForHover = panel.alphaValue > 0.9
        record(
            "panel \(index) is visible before the hover",
            visibleForHover,
            "alpha=\(String(format: "%.2f", panel.alphaValue))"
        )
        if visibleForHover {
            let hoverPoint = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            let hitNumber = NSWindow.windowNumber(
                at: hoverPoint,
                belowWindowWithWindowNumber: 0
            )
            record(
                "panel \(index) receives the hover point",
                hitNumber == panel.windowNumber,
                "hit=\(hitNumber) panel=\(panel.windowNumber) "
                    + "point=\(Int(hoverPoint.x)),\(Int(hoverPoint.y)) "
                    + "frame=\(Int(panel.frame.minX)),\(Int(panel.frame.minY)) "
                    + "\(Int(panel.frame.width))x\(Int(panel.frame.height))"
            )
            await movePointer(to: hoverPoint)
            try? await Task.sleep(for: .milliseconds(900))
        }
        // Extra panels own a separate DockWindowContext, so their pointer
        // state lives on that context's magnification service, not .shared.
        let magnification = panel.dockContext.magnification
        record(
            "panel \(index) tracks the hovering pointer",
            magnification.isTrackingPointer,
            "tracking=\(magnification.isTrackingPointer)"
        )
        if magnificationOn {
            record(
                "panel \(index) magnifies under the pointer",
                magnification.strength > 0.5,
                "strength=\(String(format: "%.2f", magnification.strength))"
            )
        } else {
            lines.append("- magnified strength: skipped (system magnification is off)")
        }

        await testOverlays(for: panel, index: index)

        await movePointer(to: NSPoint(x: screen.frame.midX, y: screen.frame.midY + 300))
        try? await Task.sleep(for: .milliseconds(800))
        if magnificationOn {
            record(
                "panel \(index) releases magnification",
                magnification.strength < 0.1,
                "strength=\(String(format: "%.2f", magnification.strength))"
            )
        }
    }

    /// Asserts the dock instrumentation produced the ADR-0003 reveal/hide and
    /// layout reports with their required steps and budgets.
    private func assertPerformanceReports(panels: [MainWindow]) async {
        try? await Task.sleep(for: .milliseconds(1200))
        let dockReports = PerformanceReportStore.shared.reports(in: .dock)
        let reveals = dockReports.filter { $0.title == "Dock reveal" }
        let hides = dockReports.filter { $0.title == "Dock hide" }
        let layouts = dockReports.filter { $0.title == "Dock layout pass" }

        let revealSteps = ["Pointer detected", "Presence confirmed", "Frame applied", "Alpha applied", "Hit-testable"]
        let hideSteps = ["Pointer left", "Presence lost", "Frame applied", "Alpha applied", "Ignores mouse events"]

        func hasSteps(_ report: PerformanceReport, _ names: [String]) -> Bool {
            names.allSatisfy { name in report.steps.contains { $0.name == name } }
        }

        let revealOK = reveals.contains { report in
            hasSteps(report, revealSteps) && report.budget != nil
                && report.structuredContext.displayID != nil
        }
        record(
            "dock reveal report exists with required steps and budget",
            revealOK,
            "reveals=\(reveals.count) complete=\(reveals.filter { $0.state == .complete }.count)"
        )

        let hideOK = hides.contains { report in
            hasSteps(report, hideSteps) && report.budget != nil
        }
        record(
            "dock hide report exists with required steps and budget",
            hideOK,
            "hides=\(hides.count) complete=\(hides.filter { $0.state == .complete }.count)"
        )

        let layoutOK = !layouts.isEmpty && layouts.contains { report in
            ["Pinned registry read", "Tile list rebuild", "Container layout", "Frames applied"]
                .allSatisfy { name in report.steps.contains { $0.name == name } }
        }
        let causes = Set(layouts.map(\.context))
        record(
            "dock layout reports exist with tile and frame steps",
            layoutOK,
            "passes=\(layouts.count) causes=\(causes.sorted().joined(separator: ","))"
        )
        let budgetFlagged = dockReports.contains { report in
            guard let budget = report.budget else { return false }
            return report.steps.contains { $0.durationMilliseconds > budget.milliseconds }
        }
        lines.append("- info: over-budget dock steps flagged=\(budgetFlagged)")
        let titles = Dictionary(grouping: dockReports, by: \.title).mapValues(\.count)
        let states = Dictionary(grouping: dockReports, by: { "\($0.title):\($0.state.rawValue)" }).mapValues(\.count)
        lines.append("- info: dock titles=\(titles.sorted { $0.key < $1.key })")
        lines.append("- info: dock states=\(states.sorted { $0.key < $1.key })")
        if let runningLayout = layouts.first(where: { $0.state == .running }) {
            lines.append("- info: running layout steps=\(runningLayout.steps.map(\.name))")
        }
        if let sample = layouts.last(where: { $0.steps.contains { $0.name == "Container layout" } || $0.steps.contains { $0.name == "Frames applied" } }) {
            lines.append("- info: sample layout state=\(sample.state.rawValue) steps=\(sample.steps.map(\.name))")
        }
    }

    private func livePanels() -> [MainWindow] {
        NSApp.windows
            .compactMap { $0 as? MainWindow }
            .filter { $0.isVisible }
    }

    private func testDisplayTransitions(_ snapshot: DisplayConfigSnapshot) async {
        let displays = DisplayTestController.currentDisplays()
        guard displays.count >= 2,
              let main = displays.first(where: { $0.isMain })?.id,
              let secondary = displays.first(where: { !$0.isMain && !$0.isSlave })?.id else {
            lines.append("- display transitions: skipped (need 2 unmirrored displays)")
            return
        }

        do {
            try DisplayTestController.moveMenuBar(to: secondary)
            let moved = await waitUntil(seconds: 6) {
                self.livePanels().contains {
                    $0.ownsOverlays && $0.assignedDisplayID == secondary
                }
            }
            record(
                "menu-bar move re-pins the overlay owner",
                moved,
                "owner=\(livePanels().first(where: \.ownsOverlays)?.assignedDisplayID.map(String.init) ?? "?")"
            )

            try DisplayTestController.moveMenuBar(to: main)
            let returned = await waitUntil(seconds: 6) {
                self.livePanels().contains {
                    $0.ownsOverlays && $0.assignedDisplayID == main
                }
            }
            record("menu-bar move back restores the owner", returned, "main=\(main)")
        } catch {
            record("menu-bar display transition", false, "\(error)")
        }

        do {
            try DisplayTestController.setMirrored(master: main, slave: secondary)
            let collapsed = await waitUntil(seconds: 6) {
                self.livePanels().count == 1
            }
            record("mirroring leaves one dock panel", collapsed, "panels=\(livePanels().count)")

            try DisplayTestController.unmirror(secondary)
            let restored = await waitUntil(seconds: 8) {
                self.livePanels().count == NSScreen.screens.count
            }
            record(
                "unmirror restores one panel per screen",
                restored,
                "panels=\(livePanels().count) screens=\(NSScreen.screens.count)"
            )
        } catch {
            record("mirror display transition", false, "\(error)")
        }

        try? DisplayTestController.restore(snapshot)
        _ = await waitUntil(seconds: 6) {
            self.livePanels().count == NSScreen.screens.count
        }
    }

    private func testStackedDisplays(_ snapshot: DisplayConfigSnapshot) async {
        let displays = DisplayTestController.currentDisplays()
        guard displays.count >= 2,
              let main = displays.first(where: { $0.isMain })?.id else {
            lines.append("- stacked displays: skipped (need 2 displays)")
            return
        }

        do {
            try DisplayTestController.stackVertically(menuBarID: main)
            let stacked = await waitUntil(seconds: 6) {
                let panels = self.livePanels()
                let panelIDs = Set(panels.compactMap(\.assignedDisplayID))
                let screenIDs = Set(NSScreen.screens.compactMap(MainWindow.displayID(for:)))
                return panels.count == NSScreen.screens.count && panelIDs == screenIDs
            }
            record(
                "stacked arrangement keeps one panel per screen",
                stacked,
                "panels=\(livePanels().map { $0.assignedDisplayID.map(String.init) ?? "?" }) "
                    + "screens=\(NSScreen.screens.compactMap(MainWindow.displayID(for:)))"
            )

            if stacked {
                for panel in livePanels() {
                    guard let screen = panel.screen else { continue }
                    let position = DockyPreferences.shared.windowPosition.resolved(
                        systemOrientation: DockSettingsService.shared.orientation
                    )
                    let bounds = position.isVertical ? screen.visibleFrame : screen.frame
                    let zone = DockRevealTriggerGeometry.zone(
                        in: bounds,
                        frame: panel.frame,
                        position: position
                    )
                    let away = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
                    await movePointer(to: away)
                    try? await Task.sleep(for: .milliseconds(600))
                    await movePointer(to: NSPoint(x: zone.midX, y: zone.midY))
                    try? await Task.sleep(for: .milliseconds(800))
                    let visible = livePanels().filter { $0.alphaValue > 0.9 }
                    record(
                        "stacked: only the panel at this edge reveals",
                        visible.count == 1 && visible.first === panel,
                        "visible=\(visible.compactMap { $0.assignedDisplayID.map(String.init) }) "
                            + "edge=\(panel.assignedDisplayID.map(String.init) ?? "?")"
                    )
                }
            }
        } catch {
            record("stacked display arrangement", false, "\(error)")
        }

        try? DisplayTestController.restore(snapshot)
        _ = await waitUntil(seconds: 6) {
            self.livePanels().count == NSScreen.screens.count
        }
    }

    private func testOverlays(for panel: MainWindow, index: Int) async {
        if DockyPreferences.shared.enablesLaunchpadOverlay {
            LaunchpadOverlayService.shared.present()
            let onPanel = await waitUntil(seconds: 7) {
                LaunchpadOverlayService.shared.isPresented
                    && self.overlayWindow(named: "LaunchpadOverlayWindow")?
                        .screen?.frame == panel.screen?.frame
            }
            record(
                "panel \(index) opens Launchpad on its own screen",
                onPanel,
                overlayDetail(panel, named: "LaunchpadOverlayWindow")
            )
            LaunchpadOverlayService.shared.dismiss()
            try? await Task.sleep(for: .milliseconds(400))
        } else {
            lines.append("- panel \(index) Launchpad: skipped (overlay disabled)")
        }

        if DockyPreferences.shared.enablesStartMenuOverlay {
            StartMenuService.shared.present()
            let onPanel = await waitUntil(seconds: 5) {
                StartMenuService.shared.isPresented
                    && self.overlayWindow(named: "StartMenuPanel")?
                        .screen?.frame == panel.screen?.frame
            }
            record(
                "panel \(index) opens Start menu on its own screen",
                onPanel,
                overlayDetail(panel, named: "StartMenuPanel")
            )
            StartMenuService.shared.dismiss()
            try? await Task.sleep(for: .milliseconds(400))
        } else {
            lines.append("- panel \(index) Start menu: skipped (overlay disabled)")
        }
    }

    private func overlayWindow(named name: String) -> NSWindow? {
        NSApp.windows.first {
            String(describing: type(of: $0)) == name
                && $0.isVisible
                && $0.alphaValue > 0.5
        }
    }

    private func overlayDetail(_ panel: MainWindow, named name: String) -> String {
        let screen = overlayWindow(named: name)?.screen
        return "overlay=\(Int(screen?.frame.origin.x ?? 0)),\(Int(screen?.frame.origin.y ?? 0)) "
            + "panel=\(Int(panel.screen?.frame.origin.x ?? 0)),\(Int(panel.screen?.frame.origin.y ?? 0))"
    }

    private func waitUntil(seconds: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    /// Glide like the swift-scripts `mouse-move` tool: a single teleport can
    /// be dropped by the window server, while a short stepped stream produces
    /// the same continuous mouse-moved events a hand does.
    private func movePointer(to point: NSPoint, steps: Int = 8) async {
        let mainMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let target = CGPoint(x: point.x, y: mainMaxY - point.y)
        let start = CGEvent(source: nil)?.location ?? target
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let eased = t < 0.5 ? 2 * t * t : -1 + (4 - 2 * t) * t
            let p = CGPoint(
                x: start.x + (target.x - start.x) * eased,
                y: start.y + (target.y - start.y) * eased
            )
            CGEvent(
                mouseEventSource: nil,
                mouseType: .mouseMoved,
                mouseCursorPosition: p,
                mouseButton: .left
            )?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(12))
        }
    }

    private func record(_ name: String, _ passed: Bool, _ detail: String) {
        if !passed { failures += 1 }
        lines.append("- [\(passed ? "PASS" : "FAIL")] \(name) — \(detail)")
    }

    private func writeReport() {
        lines.append("")
        lines.append(failures == 0 ? "POINTER_PROBE_RESULT: PASS" : "POINTER_PROBE_RESULT: FAIL (\(failures))")
        try? FileManager.default.createDirectory(
            at: Self.reportURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? lines.joined(separator: "\n").appending("\n").write(
            to: Self.reportURL,
            atomically: true,
            encoding: .utf8
        )
    }
}
#endif
