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
    private static var paneRequest: (pane: String, at: ContinuousClock.Instant)?

    static func windowRequested() {
        windowRequest = .now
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
    }

    static func windowBecameKey() {
        if let start = windowRequest {
            DockyLog.timing("settings", "window became key", start.duration(to: .now))
            windowRequest = nil
        } else {
            DockyLog.write(.debug, "settings", "window became key")
        }
    }

    static func windowClosed() {
        DockyLog.write(.debug, "settings", "window closed")
    }

    static func rootAppeared(selection: String) {
        DockyLog.write(.debug, "settings", "root appeared selection=\(selection)")
    }

    static func paneRequested(_ pane: String) {
        paneRequest = (pane, .now)
        DockyLog.write(.debug, "settings", "pane requested \(pane)")
    }

    static func paneAppeared(_ pane: String) {
        if let request = paneRequest, request.pane == pane {
            DockyLog.timing("settings", "pane \(pane) appeared", request.at.duration(to: .now))
            paneRequest = nil
        } else {
            DockyLog.write(.debug, "settings", "pane \(pane) appeared")
        }
    }

    static func paneDisappeared(_ pane: String) {
        DockyLog.write(.debug, "settings", "pane \(pane) disappeared")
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
