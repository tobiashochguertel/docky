//
//  SettingsRootView.swift
//  Docky
//

import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case profiles
    case appearanceGeneral
    case appearanceIndicators
    case appearanceTileLayout
    case appearanceWindowShape
    case appearanceWindowBackground
    case appearanceWidgets
    case appearanceThemes
    case appIcons
    case behaviorGeneral
    case behaviorPlacement
    case behaviorVisibility
    case behaviorAppTileClick
    case behaviorAppFolders
    case behaviorWidgets
    case hiddenApps
    case launchpad
    case startMenu
    case windowManagement
    case actions
    case externalWidgets
    case behaviorLaunch
    case behaviorSystemDock
    case permissions
    case updates
    case feedback
    case debug

    var id: String { rawValue }

    var title: String {
        switch self {
        case .profiles: "Profiles"
        case .appearanceGeneral: "General"
        case .appearanceIndicators: "Indicators"
        case .appearanceTileLayout: "Tile Layout"
        case .appearanceWindowShape: "Window Shape"
        case .appearanceWindowBackground: "Window Background"
        case .appearanceWidgets: "Widgets"
        case .appearanceThemes: "Themes"
        case .appIcons: "App Icons"
        case .behaviorGeneral: "General"
        case .behaviorPlacement: "Placement"
        case .behaviorVisibility: "Visibility"
        case .behaviorAppTileClick: "App Tile Click"
        case .behaviorAppFolders: "App Folders"
        case .behaviorWidgets: "Widgets"
        case .hiddenApps: "Hidden Apps"
        case .launchpad: "Launchpad"
        case .startMenu: "Start Menu"
        case .windowManagement: "Window Management"
        case .actions: "Actions"
        case .externalWidgets: "Widget Store"
        case .behaviorLaunch: "Launch"
        case .behaviorSystemDock: "System Dock"
        case .permissions: "Permissions"
        case .updates: "Updates"
        case .feedback: "Feedback"
        case .debug: "Debug"
        }
    }

    var symbolName: String {
        switch self {
        case .profiles: "person.crop.rectangle.stack"
        case .appearanceGeneral: "slider.horizontal.3"
        case .appearanceIndicators: "circle.bottomhalf.filled"
        case .appearanceTileLayout: "square.grid.3x3"
        case .appearanceWindowShape: "rectangle.dashed"
        case .appearanceWindowBackground: "rectangle.fill"
        case .appearanceWidgets: "puzzlepiece.extension.fill"
        case .appearanceThemes: "paintpalette"
        case .appIcons: "app.badge"
        case .behaviorGeneral: "slider.horizontal.3"
        case .behaviorPlacement: "arrow.up.and.down.and.arrow.left.and.right"
        case .behaviorVisibility: "eye"
        case .behaviorAppTileClick: "cursorarrow.click"
        case .behaviorAppFolders: "folder"
        case .behaviorWidgets: "puzzlepiece.extension"
        case .hiddenApps: "eye.slash"
        case .launchpad: "square.grid.3x3.fill"
        case .startMenu: "square.grid.2x2"
        case .windowManagement: "rectangle.on.rectangle"
        case .actions: "list.bullet.rectangle"
        case .externalWidgets: "bag"
        case .behaviorLaunch: "power"
        case .behaviorSystemDock: "dock.rectangle"
        case .permissions: "lock.shield"
        case .updates: "arrow.trianglehead.clockwise"
        case .feedback: "envelope"
        case .debug: "ladybug"
        }
    }

    var tileColor: Color {
        switch self {
        case .profiles: .indigo
        case .appearanceGeneral: .teal
        case .appearanceIndicators: .green
        case .appearanceTileLayout: .orange
        case .appearanceWindowShape: .indigo
        case .appearanceWindowBackground: .blue
        case .appearanceWidgets: .purple
        case .appearanceThemes: .pink
        case .appIcons: .pink
        case .behaviorGeneral: .gray
        case .behaviorPlacement: .teal
        case .behaviorVisibility: .cyan
        case .behaviorAppTileClick: .mint
        case .behaviorAppFolders: .yellow
        case .behaviorWidgets: .purple
        case .hiddenApps: .gray
        case .launchpad: .indigo
        case .startMenu: .mint
        case .windowManagement: .blue
        case .actions: .red
        case .externalWidgets: .purple
        case .behaviorLaunch: .green
        case .behaviorSystemDock: .gray
        case .permissions: .red
        case .updates: .blue
        case .feedback: .orange
        case .debug: .gray
        }
    }

}

private struct SettingsSection: Identifiable {
    let id: String
    let title: String?
    let panes: [SettingsPane]
}

private let settingsSections: [SettingsSection] = [
    SettingsSection(id: "profiles", title: "Profiles", panes: [.profiles]),
    SettingsSection(id: "appearance", title: "Appearance", panes: [
        .appearanceThemes,
        .appearanceGeneral,
        .appearanceIndicators,
        .appearanceTileLayout,
        .appearanceWindowShape,
        .appearanceWindowBackground,
        .appearanceWidgets,
        .appIcons
    ]),
    SettingsSection(id: "behavior", title: "Behavior", panes: [
        .behaviorGeneral,
        .behaviorPlacement,
        .behaviorVisibility,
        .behaviorAppTileClick,
        .behaviorAppFolders,
        .behaviorWidgets,
        .hiddenApps
    ]),
    SettingsSection(id: "features", title: "Features", panes: [
        .launchpad,
        .startMenu,
        .windowManagement,
        .actions,
        .externalWidgets
    ]),
    SettingsSection(id: "system", title: "System", panes: [
        .behaviorLaunch,
        .behaviorSystemDock,
        .permissions,
        .updates
    ]),
    SettingsSection(id: "support", title: "Support", panes: [
        .feedback,
        .debug
    ])
]

/// Deep-link mailbox for the Settings window. Surfaces in the
/// sidebar pane selector when the window opens (or on the next
/// observation tick if the window is already open). Used by the
/// divider context menu's "Send Feedback" entry today; can carry
/// any future "jump to pane X" shortcuts the rest of the app needs.
@MainActor
@Observable
final class SettingsNavigator {
    static let shared = SettingsNavigator()
    private init() {}

    /// String form of `SettingsPane.rawValue`. Untyped here so callers
    /// don't need to import the private enum.
    var pendingPaneID: String?

    func requestPane(id: String) {
        DockyLog.write(
            .debug,
            "settings",
            "navigator request pane \(id) delegate=\(NSApp.delegate != nil)"
        )
        pendingPaneID = id
        (NSApp.delegate as? AppDelegate)?.showSettingsWindow(nil)
    }
}

/// Permanent instrumentation for the Settings window and its panes.
///
/// Opening Settings and switching panes must stay fast, so every step records
/// a duration. New events are logged at debug; anything over `DockyLog`'s
/// slow threshold is promoted to info, which means a Release build reports
/// the slow opens even with its default level of `off`.
@MainActor
enum SettingsTrace {
    private static var windowRequest: ContinuousClock.Instant?
    private static var windowShownAt: ContinuousClock.Instant?
    private static var paneRequest: (pane: String, at: ContinuousClock.Instant)?

    private static var appLaunchReportID: UUID?
    private static var openSettingsReportID: UUID?
    private static var readyWatchdog: Task<Void, Never>?
    private static var openSettingsShownRecorded = false
    private static var openSettingsReadyRecorded = false
    private static var openSettingsPaneConsumed = false
    private static var paneReportID: UUID?
    private static var appIconsReportID: UUID?
    private static var appIconsReportStartedAt: Date?
    private static var appIconsAppearMilliseconds: Double?
    private static var appIconsEntriesMilliseconds: Double?
    private static var appIconsSnapshotMilliseconds: Double?
    private static var appIconsTaskTotalMilliseconds: Double?
    private static var appIconsFinalizeTask: Task<Void, Never>?
    private static var appIconsBackgroundReportID: UUID?

    static func appLaunched(at date: Date = Date()) {
        guard appLaunchReportID == nil else { return }
        appLaunchReportID = PerformanceReportStore.shared.beginReport(
            title: "App launch",
            context: "Docky start → menu bar ready",
            summary: "This report measures: app start until the menu bar is ready. Settings "
                + "prewarm runs in the background.",
            at: date
        )
    }

    static func windowRequested() {
        readyWatchdog?.cancel()
        readyWatchdog = nil
        if let openSettingsReportID {
            PerformanceReportStore.shared.finish(openSettingsReportID)
        }

        windowRequest = .now
        windowShownAt = nil
        openSettingsShownRecorded = false
        openSettingsReadyRecorded = false
        openSettingsPaneConsumed = false
        paneReportID = nil

        let now = Date()
        openSettingsReportID = PerformanceReportStore.shared.beginReport(
            title: "Open Settings",
            context: "Docky dock bar → context menu → Settings…",
            summary: "This report measures: invoking “Settings…” until the window accepts "
                + "keyboard input and the first pane is installed.",
            at: now
        )
        if let openSettingsReportID {
            PerformanceReportStore.shared.addForegroundStep(
                to: openSettingsReportID,
                name: "Menu action",
                definition: "The “Settings…” menu item was invoked; starts the report clock.",
                start: now,
                durationMilliseconds: 0
            )
        }

        readyWatchdog = Task { @MainActor in
            try? await Task.sleep(for: PerformanceReportStore.failureThreshold)
            guard !Task.isCancelled,
                  let openSettingsReportID,
                  !openSettingsPaneConsumed
            else { return }
            PerformanceReportStore.shared.fail(openSettingsReportID)
            self.openSettingsReportID = nil
            openSettingsPaneConsumed = true
            DockyLog.write(.info, "settings", "Open Settings failed: no pane after 2 s")
        }

        DockyLog.write(.debug, "settings", "window requested")
    }

    /// True while the controller is built in the background by the prewarm.
    /// The prewarm already reports the whole cost, so the controller's own
    /// timing is suppressed to avoid a second, misleading SLOW row.
    static var isPrewarmingWindow = false

    static func windowControllerCreated(duration: Duration) {
        guard !isPrewarmingWindow else { return }
        DockyLog.timing("settings", "window controller created", duration)
    }

    static func windowPrewarmed(duration: Duration) {
        DockyLog.timing("settings", "window prewarmed", duration)

        guard let appLaunchReportID else { return }
        PerformanceReportStore.shared.addBackgroundStep(
            to: appLaunchReportID,
            name: "Prewarm",
            definition: "Builds the Settings window controller in the background.",
            start: Date().addingTimeInterval(-duration.milliseconds / 1_000),
            durationMilliseconds: duration.milliseconds,
            cause: "App launch"
        )
        PerformanceReportStore.shared.finish(appLaunchReportID)
        self.appLaunchReportID = nil
    }

    /// Records the synchronous show before the window becomes key. The key
    /// callback can fire inside `makeKeyAndOrderFront`, so this must run first.
    static func windowShown(
        startedAt: ContinuousClock.Instant,
        shownAt: ContinuousClock.Instant
    ) {
        guard let openSettingsReportID,
              !openSettingsShownRecorded
        else { return }
        openSettingsShownRecorded = true

        windowShownAt = shownAt
        let duration = (windowRequest ?? startedAt).duration(to: shownAt)
        PerformanceReportStore.shared.addForegroundStep(
            to: openSettingsReportID,
            name: "Window shown",
            definition: "Synchronous show: switch to a regular app, order the window front.",
            start: Date().addingTimeInterval(-duration.milliseconds / 1_000),
            durationMilliseconds: duration.milliseconds
        )
    }

    static func windowBecameKey() {
        if let start = windowRequest {
            DockyLog.timing("settings", "window became key", start.duration(to: .now))
        } else {
            DockyLog.write(.debug, "settings", "window became key")
        }
    }

    /// Ends the ready step when the first pane request arrives. On a real
    /// open the gap between the synchronous show and the root view appearing
    /// is what the user waits for; the key callback alone can be near zero.
    private static func recordWindowReadyIfNeeded(at instant: ContinuousClock.Instant = .now) {
        guard let openSettingsReportID,
              !openSettingsReadyRecorded,
              let windowShownAt
        else { return }
        openSettingsReadyRecorded = true

        let duration = windowShownAt.duration(to: instant)
        PerformanceReportStore.shared.addForegroundStep(
            to: openSettingsReportID,
            name: "Window ready",
            definition: "The window accepts keyboard input and its first pane is ready to "
                + "install. This is the number behind “Settings takes a while”.",
            start: Date().addingTimeInterval(-duration.milliseconds / 1_000),
            durationMilliseconds: duration.milliseconds
        )
    }

    static func windowClosed() {
        readyWatchdog?.cancel()
        readyWatchdog = nil

        if let appIconsReportID {
            if appIconsAppearMilliseconds != nil {
                finalizeAppIconsReportIfReady(force: true)
            } else {
                PerformanceReportStore.shared.fail(appIconsReportID)
                self.appIconsReportID = nil
            }
        }
        appIconsFinalizeTask?.cancel()
        appIconsFinalizeTask = nil
        appIconsBackgroundReportID = nil

        if let openSettingsReportID {
            if openSettingsPaneConsumed {
                PerformanceReportStore.shared.finish(openSettingsReportID)
            } else {
                PerformanceReportStore.shared.fail(openSettingsReportID)
            }
            self.openSettingsReportID = nil
        }
        if let paneReportID {
            if PerformanceReportStore.shared.reports.first(where: { $0.id == paneReportID })?.state == .running {
                PerformanceReportStore.shared.fail(paneReportID)
            }
            self.paneReportID = nil
        }
        windowRequest = nil
        paneRequest = nil
        openSettingsPaneConsumed = false
        DockyLog.write(.debug, "settings", "window closed")
    }

    static func rootAppeared(selection: String) {
        // The initial pane has no explicit request; the root appearing is the
        // end of the window-ready span and the start of the pane clock.
        if openSettingsReportID != nil,
           !openSettingsPaneConsumed {
            let now = ContinuousClock.now
            recordWindowReadyIfNeeded(at: now)
            if paneRequest == nil {
                paneRequest = (selection, now)
            }
        }
        DockyLog.write(.debug, "settings", "root appeared selection=\(selection)")
    }

    static func paneRequested(_ pane: String) {
        if openSettingsReportID != nil, !openSettingsPaneConsumed {
            // The first pane belongs to the Open Settings report.
            recordWindowReadyIfNeeded()
        } else {
            beginPaneReport(pane, at: Date())
        }

        paneRequest = (pane, .now)

        DockyLog.write(.debug, "settings", "pane requested \(pane)")
    }

    static func paneAppeared(_ pane: String) {
        if let request = paneRequest, request.pane == pane {
            let duration = request.at.duration(to: .now)
            DockyLog.timing("settings", "pane \(pane) appeared", duration)
            if pane == "appIcons" {
                appIconsAppearMilliseconds = duration.milliseconds
                scheduleAppIconsFinalize()
            } else {
                addPaneInstalled(pane: pane, duration: duration)
            }
            paneRequest = nil
        } else {
            DockyLog.write(.debug, "settings", "pane \(pane) appeared")
        }
    }

    static func recordAppIconsEntries(duration: Duration) {
        guard appIconsReportID != nil else { return }
        appIconsEntriesMilliseconds = duration.milliseconds
        if appIconsTaskTotalMilliseconds != nil {
            finalizeAppIconsReportIfReady(force: false)
        }
    }

    static func recordAppIconsSnapshot(duration: Duration) {
        guard appIconsReportID != nil else { return }
        appIconsSnapshotMilliseconds = duration.milliseconds
        if appIconsTaskTotalMilliseconds != nil {
            finalizeAppIconsReportIfReady(force: false)
        }
    }

    /// The task total is the only point where every phase (and a cold catalog
    /// wait) is known. Finalizing there keeps the report honest: a cold App
    /// Icons open shows the seconds spent in Snapshot instead of stopping at
    /// the 30 ms pane appearance.
    static func recordAppIconsTaskTotal(duration: Duration) {
        guard appIconsReportID != nil else { return }
        appIconsTaskTotalMilliseconds = duration.milliseconds
        finalizeAppIconsReportIfReady(force: false)
    }

    static func recordAppIconsBackgroundRefresh(duration: Duration, cause: String) {
        guard let appIconsBackgroundReportID else { return }
        PerformanceReportStore.shared.addBackgroundStep(
            to: appIconsBackgroundReportID,
            name: "Catalog refresh",
            definition: "Refreshes the catalog after a stale read. The pane is already visible; this "
                + "runs in the background and is not part of the click.",
            start: Date().addingTimeInterval(-duration.milliseconds / 1_000),
            durationMilliseconds: duration.milliseconds,
            cause: cause
        )
    }

    static func paneDisappeared(_ pane: String) {
        if pane == "appIcons" {
            finalizeAppIconsReportIfReady(force: true)
        }
        DockyLog.write(.debug, "settings", "pane \(pane) disappeared")
    }

    private static func beginPaneReport(_ pane: String, at date: Date) {
        let title = paneTitle(pane)
        let reportID = PerformanceReportStore.shared.beginReport(
            title: "\(title) pane",
            context: "Docky Settings → sidebar → \(title)",
            summary: "This report measures: selecting \(title) until its view is installed.",
            at: date
        )
        PerformanceReportStore.shared.addForegroundStep(
            to: reportID,
            name: "Pane requested",
            definition: "The sidebar selection was recorded; starts the pane switch clock.",
            start: date,
            durationMilliseconds: 0
        )
        paneReportID = reportID

        if pane == "appIcons" {
            appIconsReportID = reportID
            appIconsReportStartedAt = date
            appIconsAppearMilliseconds = nil
            appIconsEntriesMilliseconds = nil
            appIconsSnapshotMilliseconds = nil
            appIconsTaskTotalMilliseconds = nil
            appIconsFinalizeTask?.cancel()
            appIconsFinalizeTask = nil
            appIconsBackgroundReportID = reportID
        }
    }

    private static func scheduleAppIconsFinalize() {
        appIconsFinalizeTask?.cancel()
        appIconsFinalizeTask = Task { @MainActor in
            // Cold catalog scans take ~10-12 s; this is a final fallback only.
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            finalizeAppIconsReportIfReady(force: true)
        }
    }

    /// Builds a contiguous App Icons report: Pane requested, Entries built,
    /// Snapshot, Pane installed. The pane appearance is the total; the data
    /// phases are measured inside it. The 500 ms task is only a fallback for a
    /// missing phase so the report cannot stay running forever.
    private static func finalizeAppIconsReportIfReady(force: Bool) {
        guard let appIconsReportID,
              let startedAt = appIconsReportStartedAt,
              let appear = appIconsAppearMilliseconds
        else { return }

        let dataTotal = appIconsTaskTotalMilliseconds
            ?? (appIconsEntriesMilliseconds ?? 0) + (appIconsSnapshotMilliseconds ?? 0)
        guard appIconsTaskTotalMilliseconds != nil || force else { return }
        let total = max(appear, dataTotal)

        var offset = 0.0
        if let entries = appIconsEntriesMilliseconds {
            PerformanceReportStore.shared.addForegroundStep(
                to: appIconsReportID,
                name: "Entries built",
                definition: "Builds the Overrides rows from dock apps and saved overrides.",
                start: startedAt,
                durationMilliseconds: entries
            )
            offset += entries
        }
        if let snapshot = appIconsSnapshotMilliseconds {
            PerformanceReportStore.shared.addForegroundStep(
                to: appIconsReportID,
                name: "Snapshot",
                definition: "Returns the Other Apps catalog. On a cold or stale cache this waits "
                    + "for the Spotlight scan and normalization.",
                start: startedAt.addingTimeInterval(offset / 1_000),
                durationMilliseconds: snapshot
            )
            offset += snapshot
        }

        PerformanceReportStore.shared.addForegroundStep(
            to: appIconsReportID,
            name: "Pane installed",
            definition: "Selection until the pane view and its data task are installed.",
            start: startedAt.addingTimeInterval(offset / 1_000),
            durationMilliseconds: max(0, total - offset)
        )
        PerformanceReportStore.shared.finish(
            appIconsReportID,
            at: startedAt.addingTimeInterval(total / 1_000)
        )

        self.appIconsReportID = nil
        appIconsFinalizeTask?.cancel()
        appIconsFinalizeTask = nil
    }

    private static func addPaneInstalled(pane: String, duration: Duration) {
        let start = Date().addingTimeInterval(-duration.milliseconds / 1_000)

        if let openSettingsReportID, !openSettingsPaneConsumed {
            PerformanceReportStore.shared.addForegroundStep(
                to: openSettingsReportID,
                name: "Pane installed",
                definition: "Selection until the pane view is installed.",
                start: start,
                durationMilliseconds: duration.milliseconds
            )
            readyWatchdog?.cancel()
            readyWatchdog = nil
            PerformanceReportStore.shared.finish(openSettingsReportID)
            self.openSettingsReportID = nil
            openSettingsPaneConsumed = true
            return
        }

        guard let paneReportID else { return }
        PerformanceReportStore.shared.addForegroundStep(
            to: paneReportID,
            name: "Pane installed",
            definition: "Selection until the pane view is installed.",
            start: start,
            durationMilliseconds: duration.milliseconds
        )
        PerformanceReportStore.shared.finish(paneReportID)
        self.paneReportID = nil
    }

    private static func paneTitle(_ raw: String) -> String {
        SettingsPane(rawValue: raw)?.title ?? raw
    }
}


struct SettingsRootView: View {
    @State private var selection: SettingsPane = .profiles
    @State private var history: [SettingsPane] = [.profiles]
    @State private var historyIndex: Int = 0
    // Suppresses history pushes when the selection change originated from
    // a back/forward button rather than a fresh user navigation.
    @State private var isNavigatingHistory = false
    @Bindable private var navigator = SettingsNavigator.shared

    var body: some View {
        #if DEBUG
        let _ = Self.traceChanges()
        #endif

        NavigationSplitView {
            List(selection: selectionBinding) {
                ForEach(settingsSections) { section in
                    if let title = section.title {
                        Section(title) {
                            paneRows(section.panes)
                        }
                    } else {
                        Section {
                            paneRows(section.panes)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            .listStyle(.sidebar)
        } detail: {
            SettingsDetailView(pane: selection)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 2) {
                    Button(action: goBack) {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!canGoBack)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back")

                    Button(action: goForward) {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!canGoForward)
                    .keyboardShortcut("]", modifiers: .command)
                    .help("Forward")
                }
            }
        }
        .onAppear {
            SettingsTrace.rootAppeared(selection: selection.rawValue)
            consumePendingPane()
        }
        .onChange(of: navigator.pendingPaneID) { _ in consumePendingPane() }
        .onChange(of: selection) { newPane in
            recordHistory(newPane)
        }
    }

    private var canGoBack: Bool { historyIndex > 0 }
    private var canGoForward: Bool { historyIndex < history.count - 1 }

    /// Records the pane request before the selection changes: SwiftUI updates
    /// the detail view before `onChange` runs, so logging there measured the
    /// appearance as if it had happened before the request.
    private var selectionBinding: Binding<SettingsPane> {
        Binding(
            get: { selection },
            set: { pane in
                SettingsTrace.paneRequested(pane.rawValue)
                selection = pane
            }
        )
    }

    private func goBack() {
        guard canGoBack else { return }
        isNavigatingHistory = true
        historyIndex -= 1
        SettingsTrace.paneRequested(history[historyIndex].rawValue)
        selection = history[historyIndex]
    }

    private func goForward() {
        guard canGoForward else { return }
        isNavigatingHistory = true
        historyIndex += 1
        SettingsTrace.paneRequested(history[historyIndex].rawValue)
        selection = history[historyIndex]
    }

    private func recordHistory(_ pane: SettingsPane) {
        if isNavigatingHistory {
            isNavigatingHistory = false
            return
        }
        if historyIndex < history.count - 1 {
            history.removeSubrange((historyIndex + 1)...)
        }
        if history.last != pane {
            history.append(pane)
            historyIndex = history.count - 1
        }
    }

    private func consumePendingPane() {
        guard let id = navigator.pendingPaneID,
              let pane = SettingsPane(rawValue: id) else { return }
        SettingsTrace.paneRequested(pane.rawValue)
        selection = pane
        navigator.pendingPaneID = nil
    }

    @ViewBuilder
    private func paneRows(_ panes: [SettingsPane]) -> some View {
        ForEach(panes) { pane in
            HStack(spacing: 8) {
                PaneIconBadge(symbol: pane.symbolName, color: pane.tileColor)
                Text(pane.title)
                Spacer(minLength: 8)
            }
            .tag(pane)
        }
    }
}

private struct PaneIconBadge: View {
    let symbol: String
    let color: Color

    @Environment(\.colorScheme) private var colorScheme

    private static let tileSize: CGFloat = 22
    private static let symbolSize: CGFloat = 12
    private static let cornerRadius: CGFloat = 5

    var body: some View {
        let isDark = colorScheme == .dark
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            .fill(isDark ? Color.black : color)
            .frame(width: Self.tileSize, height: Self.tileSize)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: Self.symbolSize, weight: .semibold))
                    .foregroundStyle(isDark ? color : Color.white)
            }
    }
}

private struct SettingsDetailView: View {
    let pane: SettingsPane

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            selectedView
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationTitle(pane.title)
        // `.task(id:)` re-runs when the selected pane changes; `.onAppear`
        // fires only when the detail view is first inserted, which would
        // report the first pane and nothing after it.
        .task(id: pane) { SettingsTrace.paneAppeared(pane.rawValue) }
        .onDisappear { SettingsTrace.paneDisappeared(pane.rawValue) }
    }

    @ViewBuilder
    private var selectedView: some View {
        switch pane {
        case .profiles:
            ProfilesSettingsView()
        case .appearanceGeneral:
            AppearanceSettingsView(subsection: .general)
        case .appearanceIndicators:
            AppearanceSettingsView(subsection: .indicators)
        case .appearanceTileLayout:
            AppearanceSettingsView(subsection: .tileLayout)
        case .appearanceWindowShape:
            AppearanceSettingsView(subsection: .windowShape)
        case .appearanceWindowBackground:
            AppearanceSettingsView(subsection: .windowBackground)
        case .appearanceWidgets:
            AppearanceSettingsView(subsection: .widgets)
        case .appearanceThemes:
            ThemesSettingsView()
        case .appIcons:
            AppIconsSettingsView()
        case .behaviorGeneral:
            BehaviorSettingsView(subsection: .general)
        case .behaviorPlacement:
            BehaviorSettingsView(subsection: .placement)
        case .behaviorVisibility:
            BehaviorSettingsView(subsection: .visibility)
        case .behaviorAppTileClick:
            BehaviorSettingsView(subsection: .appTileClick)
        case .behaviorAppFolders:
            BehaviorSettingsView(subsection: .appFolders)
        case .behaviorWidgets:
            BehaviorSettingsView(subsection: .widgets)
        case .hiddenApps:
            HiddenAppsSettingsView()
        case .launchpad:
            LaunchpadSettingsView()
        case .startMenu:
            StartMenuSettingsView()
        case .windowManagement:
            WindowManagementSettingsView()
        case .actions:
            ActionCatalogSettingsView()
        case .externalWidgets:
            WidgetsSettingsView()
        case .behaviorLaunch:
            BehaviorSettingsView(subsection: .launch)
        case .behaviorSystemDock:
            BehaviorSettingsView(subsection: .systemDock)
        case .permissions:
            PermissionsSettingsView()
        case .updates:
            UpdatesSettingsView()
        case .feedback:
            FeedbackSettingsView()
        case .debug:
            DebugSettingsView()
        }
    }
}
