//
//  AppIconsSettingsView.swift
//  Docky
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppIconsSettingsView: View {
    @Bindable private var preferences = DockyPreferences.shared
    @ObservedObject private var workspace = WorkspaceService.shared
    @State private var appEntries: [AppIconSettingsEntry] = []
    @State private var otherAppsModel = AppIconsOtherAppsModel()
    @State private var visibleAppEntriesCount = 50
    @State private var themeIconURLs: [String: URL] = [:]

    var body: some View {
        #if DEBUG
        let _ = Self.traceChanges()
        #endif

        Form {
            Section("Trash") {
                Text("Pick custom images for the Trash tile's empty and full states. Both default to the system Trash icons.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(TrashIconState.allCases) { state in
                    TrashIconOverrideRow(state: state)
                        .padding(.vertical, 4)
                }
            }

            Section("Folders") {
                Text("Pick custom images for any folder tile currently in the dock. Each folder defaults to its system icon.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if folderEntries.isEmpty {
                    Text("No folder tiles are currently in the dock.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(folderEntries) { entry in
                        FolderIconOverrideRow(entry: entry)
                            .padding(.vertical, 4)
                    }
                }
            }

            Section("Launchpad") {
                Text("Pick a custom image for the Launchpad tile. Defaults to the system Launchpad icon.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                LaunchpadIconOverrideRow()
                    .padding(.vertical, 4)
            }

            Section("Start Menu") {
                Text("Pick a custom image for the Start Menu tile. Defaults to Docky's own app icon.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                StartMenuIconOverrideRow()
                    .padding(.vertical, 4)
            }

            Section("Overrides") {
                Text("Choose a custom image for any app Docky currently knows about. Custom app icons follow Docky's circle tile clipping when circle tiles are enabled.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if appEntries.isEmpty {
                    Text("No apps are currently available for icon overrides.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(visibleAppEntries) { entry in
                        AppIconOverrideRow(
                            entry: entry,
                            themeIconURL: themeIconURLs[entry.bundleIdentifier]
                        )
                        .padding(.vertical, 4)
                    }
                    if appEntries.count > visibleAppEntries.count {
                        Button("Show more (\(appEntries.count - visibleAppEntries.count) remaining)") {
                            visibleAppEntriesCount += 50
                        }
                    }
                }
            }

            Section("Other Apps") {
                Text("Apps installed on this Mac that aren't currently in your dock. Set their icon ahead of time and it'll be ready when you add them.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                switch otherAppsModel.state {
                case .loading:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Scanning…")
                            .foregroundStyle(.secondary)
                    }
                case .empty:
                    Text("No other apps found in the configured Spotlight roots.")
                        .foregroundStyle(.secondary)
                case .noMatches:
                    otherAppsSearchField
                    Text("No apps match “\(otherAppsModel.query)”.")
                        .foregroundStyle(.secondary)
                case .rows:
                    otherAppsSearchField
                    ForEach(otherAppsModel.visible) { entry in
                        AppIconOverrideRow(
                            entry: entry,
                            themeIconURL: themeIconURLs[entry.bundleIdentifier]
                        )
                        .accessibilityIdentifier("appIcons.row.\(entry.bundleIdentifier)")
                        .padding(.vertical, 4)
                    }
                    if otherAppsModel.hasMore {
                        Button("Show more (\(otherAppsModel.remaining) remaining)") {
                            otherAppsModel.showMore()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: dockBundleIDsSignature) {
            let taskStart = ContinuousClock.now
            DockyLog.write(
                .debug,
                "settings",
                "app icons task start pinned=\(preferences.pinnedItems.count) "
                    + "trailing=\(preferences.trailingItems.count)"
            )
            let entriesStart = ContinuousClock.now
            appEntries = DockyLog.time("settings", "app icons build entries") {
                buildAppEntries()
            }
            visibleAppEntriesCount = 50
            SettingsTrace.recordAppIconsEntries(
                duration: entriesStart.duration(to: .now)
            )
            themeIconURLs = DockyLog.time("settings", "app icons theme map") {
                buildThemeIconURLs()
            }
            await refreshOtherApps()
            DockyLog.write(
                .debug,
                "settings",
                "app icons task done overrides=\(appEntries.count) "
                    + "folders=\(folderEntries.count) others=\(otherAppsModel.entries.count) "
                    + "loaded=\(otherAppsModel.isLoaded)"
            )
            let taskTotal = taskStart.duration(to: .now)
            DockyLog.timing("settings", "app icons task total", taskTotal)
            SettingsTrace.recordAppIconsTaskTotal(duration: taskTotal)
        }
    }

    /// Stable string fingerprint of every bundle id already shown in
    /// the Overrides section. When the dock's app set changes (pin,
    /// launch, drag) this re-fires the catalog load so a freshly pinned
    /// app moves out of "Other Apps" without a restart.
    private var dockBundleIDsSignature: String {
        var bundleIdentifiers: Set<String> = ["com.apple.finder"]
        bundleIdentifiers.formUnion(workspace.runningApps.map(\.bundleIdentifier))
        bundleIdentifiers.formUnion(preferences.appIconOverrides.map(\.bundleIdentifier))
        bundleIdentifiers.formUnion(preferences.widgetPlacements.map(\.ownerBundleIdentifier))

        for item in preferences.pinnedItems {
            if let bundleIdentifier = item.bundleIdentifier {
                bundleIdentifiers.insert(bundleIdentifier)
            }
            bundleIdentifiers.formUnion(item.folderBundleIdentifiers)
        }

        return bundleIdentifiers.sorted().joined(separator: ",")
    }

    private func buildAppEntries() -> [AppIconSettingsEntry] {
        var bundleIdentifiers: Set<String> = ["com.apple.finder"]
        bundleIdentifiers.formUnion(workspace.runningApps.map(\.bundleIdentifier))
        bundleIdentifiers.formUnion(preferences.appIconOverrides.map(\.bundleIdentifier))
        bundleIdentifiers.formUnion(preferences.widgetPlacements.map(\.ownerBundleIdentifier))

        for item in preferences.pinnedItems {
            if let bundleIdentifier = item.bundleIdentifier {
                bundleIdentifiers.insert(bundleIdentifier)
            }

            bundleIdentifiers.formUnion(item.folderBundleIdentifiers)
        }

        return bundleIdentifiers.compactMap { bundleIdentifier in
            let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            let displayName = appURL.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleIdentifier
            let subtitle = appURL == nil
                ? "\(bundleIdentifier) • App not currently found on disk"
                : bundleIdentifier

            return AppIconSettingsEntry(
                bundleIdentifier: bundleIdentifier,
                displayName: displayName,
                subtitle: subtitle,
                url: appURL
            )
        }
        .sorted { lhs, rhs in
            let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if comparison == .orderedSame {
                return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
            }
            return comparison == .orderedAscending
        }
    }

    /// Resolves the active theme's per-app icon URLs once instead of on
    /// every row body evaluation.
    private func buildThemeIconURLs() -> [String: URL] {
        var result: [String: URL] = [:]
        for bundleIdentifier in ThemeManager.shared.activeAppIconBundleIDs() {
            if let url = ThemeManager.shared.activeAppIconURL(forBundleIdentifier: bundleIdentifier) {
                result[bundleIdentifier] = url
            }
        }
        return result
    }

    /// Asks the discovery service for the standard-root snapshot and keeps
    /// everything that isn't already in the Overrides section.
    private func refreshOtherApps() async {
        let startedAt = ContinuousClock.now
        let excluded = Set(appEntries.map(\.bundleIdentifier))
        let snapshot = await AppDiscoveryService.shared.snapshot(for: .standard)
        let mapStart = ContinuousClock.now
        let entries = snapshot.apps
            .filter { !excluded.contains($0.bundleIdentifier) }
            .map { app in
                AppIconSettingsEntry(
                    bundleIdentifier: app.bundleIdentifier,
                    displayName: app.displayName,
                    subtitle: app.bundleIdentifier,
                    url: app.url
                )
            }
        otherAppsModel.update(entries: entries)
        DockyLog.timing(
            "settings",
            "app icons other apps map \(entries.count) rows",
            mapStart.duration(to: .now)
        )

        let elapsed = startedAt.duration(to: .now)
        DockyLog.timing(
            "settings",
            "app icons snapshot \(snapshot.apps.count) apps, \(otherAppsModel.entries.count) others",
            elapsed
        )
        SettingsTrace.recordAppIconsSnapshot(duration: elapsed)
    }

    private var visibleAppEntries: [AppIconSettingsEntry] {
        Array(appEntries.prefix(max(0, visibleAppEntriesCount)))
    }

    private var otherAppsSearchField: some View {
        TextField("Search apps", text: $otherAppsModel.query)
            .textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("appIcons.search")
            .onChange(of: otherAppsModel.query) { _, _ in
                otherAppsModel.resetPaging()
            }
    }

    private var folderEntries: [FolderIconSettingsEntry] {
        DockyLog.time("settings", "app icons folder entries") {
            buildFolderEntries()
        }
    }

    private func buildFolderEntries() -> [FolderIconSettingsEntry] {
        var seenPaths: Set<String> = []
        var entries: [FolderIconSettingsEntry] = []

        for item in preferences.trailingItems {
            guard item.kind == .folder, let url = item.folderURL else { continue }
            let path = url.path
            guard seenPaths.insert(path).inserted else { continue }
            let displayName = item.folderDisplayName?.isEmpty == false
                ? item.folderDisplayName!
                : FileManager.default.displayName(atPath: path)
            entries.append(FolderIconSettingsEntry(
                folderPath: path,
                displayName: displayName,
                systemIcon: IconCacheService.shared.previewIcon(forFileURL: url)
            ))
        }

        return entries.sorted { lhs, rhs in
            let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if comparison == .orderedSame {
                return lhs.folderPath.localizedCaseInsensitiveCompare(rhs.folderPath) == .orderedAscending
            }
            return comparison == .orderedAscending
        }
    }
}

private struct AppIconOverrideRow: View {
    let entry: AppIconSettingsEntry
    var themeIconURL: URL? = nil

    @Bindable private var preferences = DockyPreferences.shared
    @State private var previewImage: NSImage?

    var body: some View {
        #if DEBUG
        let _ = Self.traceChanges()
        #endif

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage ?? placeholderIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(.headline)

                    Text(entry.subtitle)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                        .textSelection(.enabled)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if let themeIconURL {
                        Button("Use Theme Icon") {
                            preferences.setAppIconOverride(
                                bundleIdentifier: entry.bundleIdentifier,
                                iconPath: themeIconURL.path
                            )
                        }
                        .help("Pin the active theme's icon for this app as your override. Without this, the theme icon already applies; pinning it preserves the choice if you switch themes.")
                    }

                    if overrideEntry != nil {
                        Button("Clear") {
                            preferences.removeAppIconOverride(bundleIdentifier: entry.bundleIdentifier)
                        }
                    }
                }
            }

            if overrideEntry != nil {
                paddingSlider
            }
        }
        .task(id: entry.bundleIdentifier) {
            previewImage = await loadPreviewImage()
        }
    }

    /// Per-icon padding slider, shown only when an override is set. The
    /// fraction is stored as 0...0.5 of the smaller cell dimension and
    /// rendered as 0–50 % in the UI.
    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((overrideEntry?.paddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { overrideEntry?.paddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.setAppIconPaddingFraction(
                    bundleIdentifier: entry.bundleIdentifier,
                    paddingFraction: clamped == 0 ? nil : clamped
                )
            }
        )
    }

    private var overrideEntry: AppIconOverride? {
        preferences.appIconOverride(forBundleIdentifier: entry.bundleIdentifier)
    }

    private var overrideName: String? {
        guard let iconPath = overrideEntry?.iconPath, !iconPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: iconPath).lastPathComponent
    }

    private var placeholderIcon: NSImage {
        NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) ?? NSImage()
    }

    /// Mirrors what the dock actually renders: user override → active
    /// theme icon → system icon. The system icon load is asynchronous so
    /// opening the pane never blocks on LaunchServices for hundreds of rows.
    private func loadPreviewImage() async -> NSImage {
        let startedAt = ContinuousClock.now
        let overrideURL = preferences.appIconOverride(
            forBundleIdentifier: entry.bundleIdentifier
        )?.effectiveIconURL

        let image: NSImage
        if let overrideURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            image = overrideImage
        } else if let themeIconURL,
                  let themeImage = IconCacheService.shared.image(forImageFileURL: themeIconURL) {
            image = themeImage
        } else {
            let awaitStart = ContinuousClock.now
            image = await IconCacheService.shared.loadIconAsync(
                forBundleIdentifier: entry.bundleIdentifier,
                fileURL: entry.url
            )
            DockyLog.timing(
                "icons",
                "settings row await \(entry.bundleIdentifier)",
                awaitStart.duration(to: .now),
                level: .trace,
                slowAfter: .seconds(2)
            )
        }

        let elapsed = startedAt.duration(to: .now)
        DockyLog.timing(
            "icons",
            "settings row \(entry.bundleIdentifier)",
            elapsed,
            level: .trace,
            slowAfter: .seconds(2)
        )
        return image
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.setAppIconOverride(
                bundleIdentifier: entry.bundleIdentifier,
                iconPath: url.path
            )
        }
    }
}

struct AppIconSettingsEntry: Identifiable, Sendable {
    let bundleIdentifier: String
    let displayName: String
    let subtitle: String
    /// Known bundle location, when discovery already resolved it. Passing it
    /// to the icon loader skips a second LaunchServices lookup per row.
    let url: URL?

    init(
        bundleIdentifier: String,
        displayName: String,
        subtitle: String,
        url: URL? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.subtitle = subtitle
        self.url = url
    }

    var id: String { bundleIdentifier }
}

private struct TrashIconOverrideRow: View {
    let state: TrashIconState

    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Trash (\(state.title))")
                        .font(.headline)

                    Text(state == .empty
                         ? "Shown when the Trash is empty."
                         : "Shown when the Trash has items.")
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if overrideEntry != nil {
                        Button("Clear") {
                            preferences.removeTrashIconOverride(state: state)
                        }
                    }
                }
            }

            if overrideEntry != nil {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((overrideEntry?.paddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { overrideEntry?.paddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.setTrashIconPaddingFraction(
                    state: state,
                    paddingFraction: clamped == 0 ? nil : clamped
                )
            }
        )
    }

    private var overrideEntry: TrashIconOverride? {
        preferences.trashIconOverride(forState: state)
    }

    private var overrideName: String? {
        guard let iconPath = overrideEntry?.iconPath, !iconPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: iconPath).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = overrideEntry?.effectiveIconURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }

        return NSImage(named: state.systemImageName) ?? NSImage()
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.setTrashIconOverride(state: state, iconPath: url.path)
        }
    }
}

private struct FolderIconSettingsEntry: Identifiable {
    let folderPath: String
    let displayName: String
    let systemIcon: NSImage

    var id: String { folderPath }
}

private struct FolderIconOverrideRow: View {
    let entry: FolderIconSettingsEntry

    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(.headline)

                    Text(entry.folderPath)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if overrideEntry != nil {
                        Button("Clear") {
                            preferences.removeFolderIconOverride(folderPath: entry.folderPath)
                        }
                    }
                }
            }

            if overrideEntry != nil {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((overrideEntry?.paddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { overrideEntry?.paddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.setFolderIconPaddingFraction(
                    folderPath: entry.folderPath,
                    paddingFraction: clamped == 0 ? nil : clamped
                )
            }
        )
    }

    private var overrideEntry: FolderIconOverride? {
        preferences.folderIconOverride(forPath: entry.folderPath)
    }

    private var overrideName: String? {
        guard let iconPath = overrideEntry?.iconPath, !iconPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: iconPath).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = overrideEntry?.effectiveIconURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }

        return entry.systemIcon
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.setFolderIconOverride(folderPath: entry.folderPath, iconPath: url.path)
        }
    }
}

private struct LaunchpadIconOverrideRow: View {
    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Launchpad")
                        .font(.headline)

                    Text("Replaces the Launchpad tile's icon.")
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if hasOverride {
                        Button("Clear") {
                            preferences.launchpadIconPath = nil
                            preferences.launchpadIconPaddingFraction = nil
                        }
                    }
                }
            }

            if hasOverride {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((preferences.launchpadIconPaddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { preferences.launchpadIconPaddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.launchpadIconPaddingFraction = clamped == 0 ? nil : clamped
            }
        )
    }

    private var hasOverride: Bool {
        guard let path = preferences.launchpadIconPath else { return false }
        return !path.isEmpty
    }

    private var overrideName: String? {
        guard let path = preferences.launchpadIconPath, !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = preferences.effectiveLaunchpadIconOverrideURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }
        return IconCacheService.shared.icon(forBundleIdentifier: LaunchpadTile.spotlightBundleIdentifier)
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.launchpadIconPath = url.path
        }
    }
}

private struct StartMenuIconOverrideRow: View {
    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Start Menu")
                        .font(.headline)

                    Text("Replaces the Start Menu tile's icon.")
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if hasOverride {
                        Button("Clear") {
                            preferences.startMenuIconPath = nil
                            preferences.startMenuIconPaddingFraction = nil
                        }
                    }
                }
            }

            if hasOverride {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((preferences.startMenuIconPaddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { preferences.startMenuIconPaddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.startMenuIconPaddingFraction = clamped == 0 ? nil : clamped
            }
        )
    }

    private var hasOverride: Bool {
        guard let path = preferences.startMenuIconPath else { return false }
        return !path.isEmpty
    }

    private var overrideName: String? {
        guard let path = preferences.startMenuIconPath, !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = preferences.effectiveStartMenuIconOverrideURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }
        return IconCacheService.shared.icon(forBundleIdentifier: StartMenuTile.iconBundleIdentifier)
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.startMenuIconPath = url.path
        }
    }
}
