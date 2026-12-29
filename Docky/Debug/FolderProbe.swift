//
//  FolderProbe.swift
//  Docky
//
//  Opt-in e2e for the app-folder popover. Opens a real folder, drives the
//  in-popover reorder gesture through synthesized AppKit events, resizes it
//  live, then checks that the popover holds the dock visible while it is open
//  and releases it again on close.
//
//  Launched with DOCKY_FOLDER_PROBE=1 by `mise run docky:folder-probe`.
//

#if DEBUG
import AppKit
import ApplicationServices

extension Notification.Name {
    static let dockyDebugOpenAppFolderPopover = Notification.Name("docky.debug.openAppFolderPopover")
    static let dockyDebugCloseAppFolderPopover = Notification.Name("docky.debug.closeAppFolderPopover")
    static let dockyDebugSetAppFolderReorder = Notification.Name("docky.debug.setAppFolderReorder")
}

@MainActor
final class FolderProbe {
    static let shared = FolderProbe()

    private static let reportURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: "Library/Logs/Docky", directoryHint: .isDirectory)
        .appending(path: "folder-probe.md", directoryHint: .notDirectory)

    private var lines: [String] = []
    private var failures = 0
    private let appElement = AXUIElementCreateApplication(getpid())

    private init() {}

    func start() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            await run()
        }
    }

    private func run() async {
        lines.append("# Folder popover probe")
        lines.append("")

        guard let folderInfo = firstFolder() else {
            lines.append("- skipped: no app folder in the dock")
            finish()
            return
        }
        let folder = folderInfo.folder
        let before = folder.apps.map(\.bundleIdentifier)
        lines.append("- folder: \(folder.displayName), \(before.count) apps")

        NotificationCenter.default.post(
            name: .dockyDebugOpenAppFolderPopover,
            object: folderInfo.tileID
        )
        guard let popover = await waitForPopover() else {
            record("folder popover opens", false, "no popover window")
            finish()
            return
        }
        record(
            "folder popover opens",
            true,
            "frame=\(Int(popover.frame.width))x\(Int(popover.frame.height))"
        )

        // Reorder mode is what attaches the in-popover drag gesture; the probe
        // turns it on the same way the header control does.
        NotificationCenter.default.post(name: .dockyDebugSetAppFolderReorder, object: true)
        try? await Task.sleep(for: .milliseconds(400))

        let cells = popoverCellCenters(popover: popover, folder: folder)
        record("popover exposes its cells", cells.count >= 3, "cells=\(cells.count)")

        if cells.count >= 3 {
            await reorderAtSizes(tileID: folderInfo.tileID)
        }

        await liveResize(popover: popover)
        await autohideWhileOpen(popover: popover)
        await springLoad(tileID: folderInfo.tileID, folderX: popover.frame.midX)
        await assertPerformanceReports()

        finish()
    }

    // MARK: - Steps

    /// Dragging is layout-dependent (the insertion mapping reads the cell
    /// frames), so the gesture runs at the smallest and the largest icon size.
    private func reorderAtSizes(tileID: String) async {
        let originalIcon = DockyPreferences.shared.appFolderIconSize
        for iconSize: CGFloat in [56, 128] {
            DockyPreferences.shared.appFolderIconSize = iconSize
            try? await Task.sleep(for: .milliseconds(900))
            guard let popover = currentPopover(),
                  let current = firstFolder()?.folder else {
                record("the popover survives the \(Int(iconSize)) pt resize", false, "no popover")
                continue
            }
            let cells = popoverCellCenters(popover: popover, folder: current)
            record(
                "the \(Int(iconSize)) pt popover exposes \(current.apps.count) cells",
                cells.count >= 3,
                "cells=\(cells.count)"
            )
            guard cells.count >= 3 else { continue }
            await reorderDrag(
                popover: popover,
                cells: cells,
                tileID: tileID,
                before: current.apps.map(\.bundleIdentifier),
                size: Int(iconSize)
            )
        }
        DockyPreferences.shared.appFolderIconSize = originalIcon
        try? await Task.sleep(for: .milliseconds(700))
    }

    private func reorderDrag(
        popover: NSWindow,
        cells: [CGPoint],
        tileID: String,
        before: [String],
        size: Int
    ) async {
        let first = cells[0]
        // Land in the trailing half of the last visible cell so the item moves
        // to the end; the leading half is the boundary and is ambiguous.
        let target = CGPoint(x: cells[2].x + 24, y: cells[2].y)
        await drag(in: popover, from: first, to: target)

        var after = before
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(150))
            after = firstFolder()?.folder.apps.map(\.bundleIdentifier) ?? []
            if after != before { break }
        }
        record(
            "dragging a cell reorders the folder at \(size) pt",
            after != before,
            "before=\(before) after=\(after)"
        )
        record(
            "the reordered folder keeps every app at \(size) pt",
            Set(after) == Set(before) && after.count == before.count,
            "count=\(after.count)"
        )
        restoreOrder(tileID: tileID, before: before)
    }

    /// The probe reorders the real folder, so it must leave the dock as it
    /// found it. Moving each app back into its original slot is idempotent.
    private func restoreOrder(tileID: String, before: [String]) {
        guard firstFolder()?.folder.apps.map(\.bundleIdentifier) != before else { return }
        for (index, identifier) in before.enumerated() {
            TileStore.shared.reorderAppsInFolder(
                tileID: tileID,
                movingBundleIdentifier: identifier,
                toIndex: index
            )
        }
        record(
            "the probe restores the original folder order",
            firstFolder()?.folder.apps.map(\.bundleIdentifier) == before,
            "restored=\(firstFolder()?.folder.apps.map(\.bundleIdentifier) ?? [])"
        )
    }

    private func liveResize(popover: NSWindow) async {
        let originalIcon = DockyPreferences.shared.appFolderIconSize
        let originalSize = popover.frame.size
        let newIcon: CGFloat = originalIcon >= 128 ? 56 : 128
        DockyPreferences.shared.appFolderIconSize = newIcon
        try? await Task.sleep(for: .milliseconds(900))
        let resized = currentPopover()?.frame.size
        record(
            "changing the icon size resizes the popover live",
            resized.map { abs($0.width - originalSize.width) > 1 || abs($0.height - originalSize.height) > 1 } ?? false,
            "before=\(Int(originalSize.width))x\(Int(originalSize.height)) "
                + "after=\(resized.map { "\(Int($0.width))x\(Int($0.height))" } ?? "nil")"
        )
        DockyPreferences.shared.appFolderIconSize = originalIcon
        try? await Task.sleep(for: .milliseconds(600))
    }

    private func autohideWhileOpen(popover: NSWindow) async {
        guard let panel = livePanels().first else {
            record("the dock is a live panel", false, "no visible MainWindow")
            return
        }

        let originalAutohide = DockyPreferences.shared.autohidesWindow
        lines.append("- before autohide: panel alpha=\(String(format: "%.2f", panel.alphaValue)) "
            + "popover=\(popover.isVisible) autohide=\(originalAutohide)")
        DockyPreferences.shared.autohidesWindow = true
        try? await Task.sleep(for: .milliseconds(400))
        lines.append("- after enabling autohide: panel alpha=\(String(format: "%.2f", panel.alphaValue)) "
            + "popover=\(popover.isVisible)")
        let away = NSPoint(
            x: (NSScreen.screens.first?.frame.midX ?? 800) + 200,
            y: (NSScreen.screens.first?.frame.midY ?? 500) + 300
        )
        await movePointer(to: away)
        try? await Task.sleep(for: .milliseconds(1600))

        record(
            "the dock stays visible while the folder is open",
            panel.alphaValue > 0.9,
            "alpha=\(String(format: "%.2f", panel.alphaValue)) pointer=away"
        )
        record(
            "the popover stays open with the dock",
            popover.isVisible,
            "visible=\(popover.isVisible)"
        )

        NotificationCenter.default.post(name: .dockyDebugCloseAppFolderPopover, object: nil)
        try? await Task.sleep(for: .milliseconds(1800))

        record(
            "closing the folder releases the dock to autohide",
            panel.alphaValue < 0.1,
            "alpha=\(String(format: "%.2f", panel.alphaValue))"
        )
        record(
            "the popover is gone after closing",
            currentPopover() == nil,
            "visible=\(currentPopover()?.isVisible ?? false)"
        )

        DockyPreferences.shared.autohidesWindow = originalAutohide
        try? await Task.sleep(for: .milliseconds(400))
    }

    /// A real external drag cannot be synthesized (the window server owns the
    /// drag session), so this drives the published state a real drag sets at
    /// the folder's position: hover dwell, then drag end. Everything
    /// downstream — the spring-load timer, the popover presenter, the
    /// drag-end close — is the real code.
    private func springLoad(tileID: String, folderX: CGFloat) async {
        guard let panel = livePanels().first else {
            record("the dock is a live panel", false, "no visible MainWindow")
            return
        }

        if panel.alphaValue < 0.9 {
            await revealDock(panel)
        }

        let folderScreenPoint = NSPoint(x: folderX, y: panel.frame.midY)
        let dragStart = panel.convertPoint(fromScreen: folderScreenPoint)
        DockDragService.shared.begin(
            kind: .document([URL(fileURLWithPath: "/tmp/docky-folder-probe")]),
            at: dragStart
        )
        try? await Task.sleep(for: .milliseconds(120))
        DockDragService.shared.updateSpringLoadCandidate(tileID)
        try? await Task.sleep(for: .milliseconds(1100))

        record(
            "hover dwell marks the folder for spring-loading",
            DockDragService.shared.springLoadedTileID == tileID,
            "springLoaded=\(DockDragService.shared.springLoadedTileID ?? "nil")"
        )
        record(
            "the spring-loaded folder opens",
            currentPopover() != nil,
            "popover=\(currentPopover() != nil)"
        )

        DockDragService.shared.clear()
        try? await Task.sleep(for: .milliseconds(900))
        record(
            "ending the drag closes the spring-loaded folder",
            currentPopover() == nil,
            "visible=\(currentPopover()?.isVisible ?? false)"
        )
        record(
            "ending the drag clears the spring-load state",
            DockDragService.shared.springLoadedTileID == nil && DockDragService.shared.kind == nil,
            "springLoaded=\(DockDragService.shared.springLoadedTileID ?? "nil") "
                + "kind=\(DockDragService.shared.kind == nil ? "nil" : "set")"
        )
    }

    private func revealDock(_ panel: MainWindow) async {
        let position = DockyPreferences.shared.windowPosition.resolved(
            systemOrientation: DockSettingsService.shared.orientation
        )
        let screen = panel.screen ?? NSScreen.screens.first
        let bounds = position.isVertical ? (screen?.visibleFrame ?? .zero) : (screen?.frame ?? .zero)
        let zone = DockRevealTriggerGeometry.zone(
            in: bounds,
            frame: panel.frame,
            position: position
        )
        await movePointer(to: NSPoint(x: zone.midX, y: zone.midY))
        try? await Task.sleep(for: .milliseconds(1000))
    }

    // MARK: - Performance reports

    private func assertPerformanceReports() async {
        try? await Task.sleep(for: .milliseconds(500))
        let reports = PerformanceReportStore.shared.reports(in: .folder)
        let open = reports.first { $0.title.hasPrefix("Folder open ") }
        let openSteps = ["Click", "Popover ordered front", "First cell painted", "All visible cells painted"]
        let openOK = open.map { report in
            openSteps.allSatisfy { name in report.steps.contains { $0.name == name } }
                && report.background.contains { $0.name == "Folder read/sort" }
                && report.background.contains { $0.name == "Icon loads" }
                && report.budget?.label == "folder open"
        } ?? false
        record(
            "folder open report exists with paint steps and background work",
            openOK,
            "open=\(open != nil) steps=\(open?.steps.map(\.name).joined(separator: ",") ?? "-")"
        )
        let reorderOK = reports.contains { report in
            report.title.hasPrefix("Folder reorder ")
                && ["Drag end", "Store write", "Grid repaint"].allSatisfy { name in
                    report.steps.contains { $0.name == name }
                }
        }
        record(
            "folder reorder report exists with store write and repaint",
            reorderOK,
            "reorders=\(reports.filter { $0.title.hasPrefix("Folder reorder ") }.count)"
        )
    }

    // MARK: - State

    private func firstFolder() -> (tileID: String, folder: AppFolderTile)? {
        for tile in TileStore.shared.tiles {
            if case .appFolder(let folder) = tile.content {
                return (tile.id, folder)
            }
        }
        return nil
    }

    private func livePanels() -> [MainWindow] {
        NSApp.windows.compactMap { $0 as? MainWindow }.filter { $0.isVisible }
    }

    private func currentPopover() -> NSWindow? {
        NSApp.windows.first {
            !($0 is MainWindow)
                && $0.isVisible
                && $0.frame.width > 150
                && $0.frame.height > 150
                && String(describing: type(of: $0)).contains("Popover")
        }
    }

    private func waitForPopover() async -> NSWindow? {
        for _ in 0..<40 {
            if let popover = currentPopover() { return popover }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    // MARK: - AX

    private func popoverCellCenters(popover: NSWindow, folder: AppFolderTile) -> [CGPoint] {
        let mainMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let axTop = mainMaxY - popover.frame.maxY
        let target = axWindows().first {
            guard let f = axFrame(of: $0) else { return false }
            return abs(f.minX - popover.frame.minX) < 3 && abs(f.minY - axTop) < 3
        }
        if let target {
            var centers: [CGPoint] = []
            for element in descendants(of: target) {
                guard role(of: element) == kAXImageRole as String else { continue }
                guard let rect = axFrame(of: element), rect.width >= 30, rect.height >= 30 else { continue }
                centers.append(CGPoint(x: rect.midX, y: rect.midY))
            }
            centers.sort { lhs, rhs in
                abs(lhs.y - rhs.y) < 4 ? lhs.x < rhs.x : lhs.y < rhs.y
            }
            if centers.count >= 3 {
                return centers
            }
        }

        // Geometry fallback: header 42 + padding, three columns.
        let metrics = AppFolderPopoverView.Metrics(
            iconSize: DockyPreferences.shared.appFolderIconSize,
            labelFontSize: DockyPreferences.shared.tileLabelStyle(for: .folder).fontSize,
            showsLabels: DockyPreferences.shared.showsAppFolderLabels
        )
        let origin = CGPoint(x: popover.frame.minX, y: mainMaxY - popover.frame.maxY)
        let count = min(folder.apps.count, 9)
        return (0..<count).map { index in
            let column = index % 3
            let row = index / 3
            return CGPoint(
                x: origin.x + metrics.padding
                    + CGFloat(column) * (metrics.iconSize + metrics.spacing)
                    + metrics.iconSize / 2,
                y: origin.y + 42 + metrics.padding
                    + CGFloat(row) * (metrics.cellHeight + metrics.spacing)
                    + metrics.iconSize / 2
            )
        }
    }

    private func axWindows() -> [AXUIElement] {
        attribute(appElement, kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    private func descendants(of element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        guard depth <= 8 else { return [] }
        let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children + children.flatMap { descendants(of: $0, depth: depth + 1) }
    }

    private func role(of element: AXUIElement) -> String? {
        attribute(element, kAXRoleAttribute) as? String
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        guard let position = pointAttribute(element, kAXPositionAttribute),
              let size = sizeAttribute(element, kAXSizeAttribute) else { return nil }
        return CGRect(origin: position, size: size)
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private func pointAttribute(_ element: AXUIElement, _ name: String) -> CGPoint? {
        guard let raw = attribute(element, name),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func sizeAttribute(_ element: AXUIElement, _ name: String) -> CGSize? {
        guard let raw = attribute(element, name),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(raw as! AXValue, .cgSize, &size) ? size : nil
    }

    // MARK: - Pointer

    /// Sends the drag straight to the popover window. A posted HID click only
    /// reaches an inactive app after it activates, which would steal focus and
    /// lose the gesture; `sendEvent` drives the same SwiftUI `DragGesture`
    /// without activating Docky.
    private func drag(in window: NSWindow, from start: CGPoint, to end: CGPoint) async {
        let a = windowPoint(window, fromScreenCG: start)
        let b = windowPoint(window, fromScreenCG: end)
        send(.leftMouseDown, at: a, in: window, pressure: 1)
        try? await Task.sleep(for: .milliseconds(40))
        for step in 1...14 {
            let t = CGFloat(step) / 14
            let point = NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            send(.leftMouseDragged, at: point, in: window, pressure: 1)
            try? await Task.sleep(for: .milliseconds(16))
        }
        send(.leftMouseUp, at: b, in: window, pressure: 0)
    }

    private func windowPoint(_ window: NSWindow, fromScreenCG point: CGPoint) -> NSPoint {
        let mainMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        return window.convertPoint(fromScreen: NSPoint(x: point.x, y: mainMaxY - point.y))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, pressure: Float) {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: pressure
        ) else { return }
        window.sendEvent(event)
    }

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

    // MARK: - Report

    private func record(_ name: String, _ passed: Bool, _ detail: String) {
        if !passed { failures += 1 }
        lines.append("- [\(passed ? "PASS" : "FAIL")] \(name) — \(detail)")
    }

    private func finish() {
        lines.append("")
        lines.append(failures == 0 ? "FOLDER_PROBE_RESULT: PASS" : "FOLDER_PROBE_RESULT: FAIL (\(failures))")
        try? FileManager.default.createDirectory(
            at: Self.reportURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? lines.joined(separator: "\n").appending("\n").write(
            to: Self.reportURL,
            atomically: true,
            encoding: .utf8
        )
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            NSApp.terminate(nil)
        }
    }
}
#endif
