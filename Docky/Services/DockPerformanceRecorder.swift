//
//  DockPerformanceRecorder.swift
//  Docky
//
//  Builds the Dock, layout-pass and App-folder performance reports from the
//  existing interaction points (reveal/hide, TileStore rebuild, container
//  layout, folder popover show/paint/reorder). Recording is gated by
//  `PerformanceRecordingService` so dock/folder reports stay opt-in while
//  Settings reports remain unconditional.
//

import AppKit
import Foundation

@MainActor
final class DockPerformanceRecorder {
    static let shared = DockPerformanceRecorder()

    private let store: PerformanceReportStore
    private let recording: PerformanceRecordingService

    private struct ActiveGesture {
        let reportID: UUID
        let startedAt: Date
        var lastDate: Date
        var lastInstant: ContinuousClock.Instant
        var flags: Set<String>
    }

    private struct ActiveLayout {
        let reportID: UUID
        var lastDate: Date
        var lastInstant: ContinuousClock.Instant
        var flags: Set<String>
    }

    private var revealGestures: [String: ActiveGesture] = [:]
    private var hideGestures: [String: ActiveGesture] = [:]
    private var activeLayout: ActiveLayout?
    private var folderOpens: [String: ActiveGesture] = [:]
    private var folderReorders: [String: ActiveGesture] = [:]

    init(
        store: PerformanceReportStore = .shared,
        recording: PerformanceRecordingService = .shared
    ) {
        self.store = store
        self.recording = recording
    }

    // MARK: - Shared helpers

    private func frameMilliseconds() -> Double {
        let fps = max(60, NSScreen.main?.maximumFramesPerSecond ?? 60)
        return 1_000 / Double(fps)
    }

    private func frameBudgetLabel() -> String {
        let fps = max(60, NSScreen.main?.maximumFramesPerSecond ?? 60)
        return "frame \(fps) Hz"
    }

    private func addStep(
        _ gesture: inout ActiveGesture,
        name: String,
        definition: String,
        lane: PerformanceLane,
        durationOverride: Double? = nil,
        at now: ContinuousClock.Instant = .now
    ) {
        let measured = gesture.lastInstant.duration(to: now).milliseconds
        let duration = max(0, durationOverride ?? measured)
        let start = gesture.lastDate
        store.addForegroundStep(
            to: gesture.reportID,
            name: name,
            definition: definition,
            start: start,
            durationMilliseconds: duration,
            lane: lane
        )
        gesture.lastDate = start.addingTimeInterval(duration / 1_000)
        gesture.lastInstant = now
    }

    private func addStepOnce(
        _ gesture: inout ActiveGesture,
        flag: String,
        name: String,
        definition: String,
        lane: PerformanceLane
    ) {
        guard !gesture.flags.contains(flag) else { return }
        gesture.flags.insert(flag)
        addStep(&gesture, name: name, definition: definition, lane: lane)
    }

    private func finishGesture(
        _ gesture: inout ActiveGesture,
        finalName: String,
        finalDefinition: String,
        lane: PerformanceLane
    ) {
        guard !gesture.flags.contains("finished") else { return }
        gesture.flags.insert("finished")
        addStepOnce(&gesture, flag: "final", name: finalName, definition: finalDefinition, lane: lane)
        store.finish(gesture.reportID)
    }

    private func scheduleFinish(
        key: String,
        kind: Kind,
        delay: TimeInterval,
        finalName: String,
        finalDefinition: String,
        lane: PerformanceLane
    ) {
        let nanoseconds = UInt64(max(0, delay) * 1_000_000_000)
        Task { @MainActor [weak self] in
            if nanoseconds > 0 {
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
            guard let self else { return }
            switch kind {
            case .reveal:
                guard var gesture = self.revealGestures[key] else { return }
                self.finishGesture(&gesture, finalName: finalName, finalDefinition: finalDefinition, lane: lane)
                self.revealGestures.removeValue(forKey: key)
            case .hide:
                guard var gesture = self.hideGestures[key] else { return }
                self.finishGesture(&gesture, finalName: finalName, finalDefinition: finalDefinition, lane: lane)
                self.hideGestures.removeValue(forKey: key)
            }
        }
    }

    private enum Kind { case reveal, hide }

    // MARK: - Reveal / hide

    func beginReveal(
        key: String,
        displayID: UInt32?,
        windowMode: String,
        animationDuration: TimeInterval
    ) {
        guard revealGestures[key] == nil else { return }
        guard recording.takeRecordingPermission(for: .dock) else { return }
        let nowDate = Date()
        let now = ContinuousClock.now
        let budgetMs = animationDuration * 1_000 + frameMilliseconds()
        let context = PerformanceContext(displayID: displayID, windowMode: windowMode)
        let reportID = store.beginReport(
            title: "Dock reveal",
            context: "Docky dock bar ← pointer entered the reveal zone",
            summary: "Pointer detected until the dock is visible and hit-testable. "
                + "Budget is the configured animation duration plus one display frame.",
            at: nowDate,
            area: .dock,
            structuredContext: context,
            budget: PerformanceBudget(
                label: "reveal \(String(format: "%.2f", animationDuration))s + frame",
                milliseconds: budgetMs,
                source: "autohideAnimationDuration + NSScreen.maximumFramesPerSecond"
            )
        )
        var gesture = ActiveGesture(
            reportID: reportID,
            startedAt: nowDate,
            lastDate: nowDate,
            lastInstant: now,
            flags: []
        )
        addStep(
            &gesture,
            name: "Pointer detected",
            definition: "Pointer movement reached the dock's reveal trigger zone.",
            lane: .pointer,
            durationOverride: 0
        )
        revealGestures[key] = gesture
    }

    func markRevealPresenceConfirmed(key: String) {
        guard var gesture = revealGestures[key] else { return }
        addStepOnce(
            &gesture,
            flag: "presence",
            name: "Presence confirmed",
            definition: "Tracking area or pointer presence was accepted for the panel.",
            lane: .pointer
        )
        revealGestures[key] = gesture
    }

    func markRevealApplied(key: String, animationDuration: TimeInterval, animated: Bool) {
        guard var gesture = revealGestures[key] else { return }
        addStepOnce(
            &gesture,
            flag: "presence",
            name: "Presence confirmed",
            definition: "Tracking area or pointer presence was accepted for the panel.",
            lane: .pointer
        )
        addStepOnce(
            &gesture,
            flag: "frame",
            name: "Frame applied",
            definition: "Panel frame resolved for the current display and position.",
            lane: .animation
        )
        addStepOnce(
            &gesture,
            flag: "alpha",
            name: "Alpha applied",
            definition: "Panel alpha transition toward visible started.",
            lane: .animation
        )
        revealGestures[key] = gesture
        scheduleFinish(
            key: key,
            kind: .reveal,
            delay: animated ? animationDuration : 0.02,
            finalName: "Hit-testable",
            finalDefinition: "Panel accepts pointer input after the reveal transition.",
            lane: .animation
        )
    }

    func beginHide(
        key: String,
        displayID: UInt32?,
        windowMode: String,
        animationDuration: TimeInterval
    ) {
        // A hide interrupts an unfinished reveal; finish the reveal first so
        // no report stays running forever.
        if var reveal = revealGestures.removeValue(forKey: key) {
            finishGesture(
                &reveal,
                finalName: "Hit-testable",
                finalDefinition: "Panel interrupted by pointer leave.",
                lane: .animation
            )
        }
        guard hideGestures[key] == nil else { return }
        guard recording.takeRecordingPermission(for: .dock) else { return }
        let nowDate = Date()
        let now = ContinuousClock.now
        let budgetMs = animationDuration * 1_000 + frameMilliseconds()
        let reportID = store.beginReport(
            title: "Dock hide",
            context: "Docky dock bar ← pointer left",
            summary: "Pointer left until the dock is hidden and ignores mouse events. "
                + "Budget is the configured animation duration plus one display frame.",
            at: nowDate,
            area: .dock,
            structuredContext: PerformanceContext(displayID: displayID, windowMode: windowMode),
            budget: PerformanceBudget(
                label: "hide \(String(format: "%.2f", animationDuration))s + frame",
                milliseconds: budgetMs,
                source: "autohideAnimationDuration + NSScreen.maximumFramesPerSecond"
            )
        )
        var gesture = ActiveGesture(
            reportID: reportID,
            startedAt: nowDate,
            lastDate: nowDate,
            lastInstant: now,
            flags: []
        )
        addStep(
            &gesture,
            name: "Pointer left",
            definition: "Pointer exited the dock body and tracking area.",
            lane: .pointer,
            durationOverride: 0
        )
        hideGestures[key] = gesture
    }

    func markHidePresenceLost(key: String) {
        guard var gesture = hideGestures[key] else { return }
        addStepOnce(
            &gesture,
            flag: "presence",
            name: "Presence lost",
            definition: "Autohide delay elapsed and the panel decided to hide.",
            lane: .pointer
        )
        hideGestures[key] = gesture
    }

    func markHideApplied(key: String, animationDuration: TimeInterval, animated: Bool) {
        guard var gesture = hideGestures[key] else { return }
        addStepOnce(
            &gesture,
            flag: "presence",
            name: "Presence lost",
            definition: "Autohide delay elapsed and the panel decided to hide.",
            lane: .pointer
        )
        addStepOnce(
            &gesture,
            flag: "frame",
            name: "Frame applied",
            definition: "Panel frame settled for the hidden state.",
            lane: .animation
        )
        addStepOnce(
            &gesture,
            flag: "alpha",
            name: "Alpha applied",
            definition: "Panel alpha transition toward hidden started.",
            lane: .animation
        )
        hideGestures[key] = gesture
        scheduleFinish(
            key: key,
            kind: .hide,
            delay: animated ? animationDuration + 0.04 : 0.02,
            finalName: "Ignores mouse events",
            finalDefinition: "Hidden panel no longer accepts pointer input.",
            lane: .animation
        )
    }

    // MARK: - Dock layout pass

    func beginLayoutPass(cause: String) {
        if let previous = activeLayout {
            store.finish(previous.reportID)
            activeLayout = nil
        }
        guard recording.takeRecordingPermission(for: .dock) else { return }
        let nowDate = Date()
        let now = ContinuousClock.now
        let reportID = store.beginReport(
            title: "Dock layout pass",
            context: "Cause: \(cause)",
            summary: "One dock layout pass: pinned registry read, tile list rebuild, container layout and frames applied.",
            at: nowDate,
            area: .dock,
            structuredContext: PerformanceContext(
                displayID: NSScreen.main.flatMap { MainWindow.displayID(for: $0) },
                windowMode: DockyPreferences.shared.windowDisplayTarget.rawValue
            ),
            budget: PerformanceBudget(
                label: frameBudgetLabel(),
                milliseconds: frameMilliseconds(),
                source: "NSScreen.maximumFramesPerSecond"
            )
        )
        activeLayout = ActiveLayout(
            reportID: reportID,
            lastDate: nowDate,
            lastInstant: now,
            flags: []
        )
    }

    func recordPinnedRegistryRead(durationMilliseconds: Double) {
        guard var layout = activeLayout else { return }
        let start = layout.lastDate
        store.addForegroundStep(
            to: layout.reportID,
            name: "Pinned registry read",
            definition: "Reads pinned/trailing items and hidden-app filters.",
            start: start,
            durationMilliseconds: max(0, durationMilliseconds),
            lane: .workspace
        )
        layout.lastDate = start.addingTimeInterval(max(0, durationMilliseconds) / 1_000)
        layout.flags.insert("pinned")
        let now = ContinuousClock.now
        layout.lastInstant = now
        activeLayout = layout
    }

    func recordTileListRebuild(durationMilliseconds: Double) {
        guard var layout = activeLayout else { return }
        let start = layout.lastDate
        store.addForegroundStep(
            to: layout.reportID,
            name: "Tile list rebuild",
            definition: "TileStore composes pinned, running, folder and trailing tiles.",
            start: start,
            durationMilliseconds: max(0, durationMilliseconds),
            lane: .layout
        )
        layout.lastDate = start.addingTimeInterval(max(0, durationMilliseconds) / 1_000)
        layout.flags.insert("rebuild")
        activeLayout = layout

        let reportID = layout.reportID
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(32))
            guard let self, let current = self.activeLayout, current.reportID == reportID else { return }
            if !current.flags.contains("container") {
                self.markLayoutContainerLayout()
            }
            guard let updated = self.activeLayout, updated.reportID == reportID else { return }
            let tiles = TileStore.shared.tiles
            let appBundleIDs = tiles.compactMap { tile -> String? in
                if case .app(let app) = tile.content { return app.bundleIdentifier }
                return nil
            }
            self.markLayoutFramesApplied(
                tileIDs: tiles.map(\.id),
                appBundleIDs: appBundleIDs
            )
        }
    }

    func markLayoutContainerLayout() {
        guard var layout = activeLayout, !layout.flags.contains("container") else { return }
        layout.flags.insert("container")
        let now = ContinuousClock.now
        let duration = max(0, layout.lastInstant.duration(to: now).milliseconds)
        let start = layout.lastDate
        store.addForegroundStep(
            to: layout.reportID,
            name: "Container layout",
            definition: "TileContainerView evaluates tile sizes and positions for this pass.",
            start: start,
            durationMilliseconds: duration,
            lane: .layout
        )
        layout.lastDate = start.addingTimeInterval(duration / 1_000)
        layout.lastInstant = now
        activeLayout = layout

        // Guarantee a complete report even if no frame-preference change
        // arrives (for example a rebuild whose geometry stayed identical).
        let reportID = layout.reportID
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self, let current = self.activeLayout, current.reportID == reportID else { return }
            let tiles = TileStore.shared.tiles
            let appBundleIDs = tiles.compactMap { tile -> String? in
                if case .app(let app) = tile.content { return app.bundleIdentifier }
                return nil
            }
            self.markLayoutFramesApplied(
                tileIDs: tiles.map(\.id),
                appBundleIDs: appBundleIDs
            )
        }
    }

    func markLayoutFramesApplied(tileIDs: [String], appBundleIDs: [String]) {
        guard var layout = activeLayout, !layout.flags.contains("frames") else { return }
        layout.flags.insert("frames")
        let now = ContinuousClock.now
        let duration = max(0, layout.lastInstant.duration(to: now).milliseconds)
        let start = layout.lastDate
        let framesStart = start.addingTimeInterval(duration / 1_000)
        store.addForegroundStep(
            to: layout.reportID,
            name: "Frames applied",
            definition: "SwiftUI preference reported tile frames; \(tileIDs.count) tiles measured.",
            start: start,
            durationMilliseconds: duration,
            lane: .layout
        )
        for bundleIdentifier in appBundleIDs.sorted() {
            store.addBackgroundStep(
                to: layout.reportID,
                name: "Icon resolve \(bundleIdentifier)",
                definition: "Icon lookup/paint for this tile attached as background work.",
                start: framesStart,
                durationMilliseconds: 0,
                cause: "tile paint"
            )
        }
        store.finish(layout.reportID, at: Date())
        activeLayout = nil
    }

    // MARK: - Folder open / reorder

    func beginFolderOpen(tileID: String, folderName: String, appCount: Int) {
        guard folderOpens[tileID] == nil else { return }
        guard recording.takeRecordingPermission(for: .folder) else { return }
        let nowDate = Date()
        let now = ContinuousClock.now
        let reportID = store.beginReport(
            title: "Folder open \(folderName)",
            context: "Docky dock → app folder \(folderName) (\(appCount) apps)",
            summary: "Click until the opened folder popover has painted its cells. "
                + "Folder read/sort and icon loads are background and do not inflate the open total.",
            at: nowDate,
            area: .folder,
            structuredContext: PerformanceContext(
                subject: .folder,
                subjectID: tileID,
                subjectLabel: folderName,
                displayID: NSScreen.main.flatMap { MainWindow.displayID(for: $0) },
                windowMode: DockyPreferences.shared.windowDisplayTarget.rawValue
            ),
            budget: PerformanceBudget(label: "folder open", milliseconds: 100, source: "policy")
        )
        var gesture = ActiveGesture(
            reportID: reportID,
            startedAt: nowDate,
            lastDate: nowDate,
            lastInstant: now,
            flags: []
        )
        addStep(
            &gesture,
            name: "Click",
            definition: "The folder tile click or spring-load request started the open.",
            lane: .pointer,
            durationOverride: 0
        )
        // Background phases are attached immediately and never add to the
        // foreground total.
        store.addBackgroundStep(
            to: reportID,
            name: "Folder read/sort",
            definition: "Cached folder snapshot and sort used by the opened grid.",
            start: nowDate,
            durationMilliseconds: 0,
            cause: "folder cache"
        )
        store.addBackgroundStep(
            to: reportID,
            name: "Icon loads",
            definition: "App icon loads triggered while painting the opened grid.",
            start: nowDate,
            durationMilliseconds: 0,
            cause: "background icon loads"
        )
        folderOpens[tileID] = gesture
    }

    func markFolderPopoverShown(tileID: String) {
        guard var gesture = folderOpens[tileID] else { return }
        addStepOnce(
            &gesture,
            flag: "shown",
            name: "Popover ordered front",
            definition: "AppKit ordered the folder popover window front.",
            lane: .animation
        )
        folderOpens[tileID] = gesture
    }

    func markFolderCellsPainted(tileID: String, totalApps: Int, paintedCount: Int) {
        if var gesture = folderOpens[tileID] {
            if paintedCount > 0 {
                addStepOnce(
                    &gesture,
                    flag: "first",
                    name: "First cell painted",
                    definition: "The first app cell reported its frame.",
                    lane: .layout
                )
            }
            let visibleTarget = min(max(totalApps, 1), AppFolderPopoverView.columns * 3)
            if paintedCount >= visibleTarget {
                addStepOnce(
                    &gesture,
                    flag: "all",
                    name: "All visible cells painted",
                    definition: "Every visible app cell reported its frame.",
                    lane: .layout
                )
            }
            if gesture.flags.contains("all") {
                finishGesture(
                    &gesture,
                    finalName: "Grid ready",
                    finalDefinition: "Opened folder grid is painted and interactive.",
                    lane: .layout
                )
                folderOpens.removeValue(forKey: tileID)
            } else {
                folderOpens[tileID] = gesture
            }
        }
        // A pending reorder repaint completes here too.
        if var reorder = folderReorders[tileID], reorder.flags.contains("write"), paintedCount > 0 {
            addStepOnce(
                &reorder,
                flag: "repaint",
                name: "Grid repaint",
                definition: "The reordered grid repainted after the store write.",
                lane: .layout
            )
            store.finish(reorder.reportID)
            folderReorders.removeValue(forKey: tileID)
        }
    }

    func beginFolderReorder(tileID: String, folderName: String) {
        guard folderReorders[tileID] == nil else { return }
        guard recording.takeRecordingPermission(for: .folder) else { return }
        let nowDate = Date()
        let now = ContinuousClock.now
        let reportID = store.beginReport(
            title: "Folder reorder \(folderName)",
            context: "Docky dock → app folder \(folderName) → drag reorder",
            summary: "Drag end through store write to grid repaint.",
            at: nowDate,
            area: .folder,
            structuredContext: PerformanceContext(subject: .folder, subjectID: tileID, subjectLabel: folderName)
        )
        var gesture = ActiveGesture(
            reportID: reportID,
            startedAt: nowDate,
            lastDate: nowDate,
            lastInstant: now,
            flags: []
        )
        addStep(
            &gesture,
            name: "Drag end",
            definition: "The reorder gesture ended with a new target index.",
            lane: .pointer,
            durationOverride: 0
        )
        folderReorders[tileID] = gesture
    }

    func markFolderReorderStoreWrite(tileID: String) {
        guard var gesture = folderReorders[tileID] else { return }
        addStepOnce(
            &gesture,
            flag: "write",
            name: "Store write",
            definition: "TileStore persisted the new folder ordering.",
            lane: .workspace
        )
        folderReorders[tileID] = gesture

        // Fallback: if SwiftUI coalesces the frame preference update and no
        // repaint callback arrives, close the reorder report after one frame
        // so it cannot stay running forever.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, var pending = self.folderReorders[tileID],
                  pending.flags.contains("write"), !pending.flags.contains("repaint") else { return }
            self.addStepOnce(
                &pending,
                flag: "repaint",
                name: "Grid repaint",
                definition: "The reordered grid was repainted after the store write.",
                lane: .layout
            )
            self.store.finish(pending.reportID)
            self.folderReorders.removeValue(forKey: tileID)
        }
    }
}
