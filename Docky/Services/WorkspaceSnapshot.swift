//
//  WorkspaceSnapshot.swift
//  Docky
//
//  Pure mapping from observed running applications to the workspace list.
//  Kept free of NSRunningApplication so the filtering and ordering rules run
//  deterministically in tests without launching another app.
//

import AppKit

/// One observed running application. Mirrors the NSRunningApplication fields
/// the workspace uses, but as a value type.
struct WorkspaceRunningApp: Equatable, Sendable {
    let bundleIdentifier: String?
    let localizedName: String?
    let processIdentifier: pid_t
    let bundleURL: URL?
    let launchDate: Date?
    let isHidden: Bool
    let activationPolicy: NSApplication.ActivationPolicy

    init(
        bundleIdentifier: String?,
        localizedName: String? = nil,
        processIdentifier: pid_t,
        bundleURL: URL? = nil,
        launchDate: Date? = nil,
        isHidden: Bool = false,
        activationPolicy: NSApplication.ActivationPolicy = .regular
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.localizedName = localizedName
        self.processIdentifier = processIdentifier
        self.bundleURL = bundleURL
        self.launchDate = launchDate
        self.isHidden = isHidden
        self.activationPolicy = activationPolicy
    }
}

/// How a running entry relates to the user's dock: a regular windowed app
/// (the classic running tile) or a closed-window/background-process app that
/// macOS keeps in the dock while its process is alive (opt-in).
enum RunningProcessKind: String, Equatable, Sendable {
    case regular
    case background
}

enum WorkspaceSnapshot {
    /// Regular apps, plus optionally eligible background-process apps when
    /// `includeBackgroundProcesses` is on, without the excluded bundle
    /// (Docky itself), one entry per bundle identifier, oldest launch first.
    /// A bundle that has both a regular and a background process is shown
    /// once as `.regular`.
    static func runningApps(
        from observed: [WorkspaceRunningApp],
        excludingBundleIdentifier excluded: String?,
        includeBackgroundProcesses: Bool = false
    ) -> [RunningApp] {
        var byBundleIdentifier: [String: RunningApp] = [:]
        for app in observed where app.activationPolicy == .regular {
            guard let bundleIdentifier = app.bundleIdentifier,
                  bundleIdentifier != excluded else { continue }
            byBundleIdentifier[bundleIdentifier] = makeRunningApp(app, kind: .regular)
        }
        if includeBackgroundProcesses {
            for app in observed where isBackgroundProcessEligible(app, excluding: excluded) {
                guard let bundleIdentifier = app.bundleIdentifier else { continue }
                // Regular entry wins when the same bundle is also windowed.
                guard byBundleIdentifier[bundleIdentifier]?.processKind != .regular else { continue }
                byBundleIdentifier[bundleIdentifier] = makeRunningApp(app, kind: .background)
            }
        }
        return byBundleIdentifier.values.sorted(by: byLaunchDate)
    }

    private static func makeRunningApp(_ app: WorkspaceRunningApp, kind: RunningProcessKind) -> RunningApp {
        let bundleIdentifier = app.bundleIdentifier ?? ""
        return RunningApp(
            bundleIdentifier: bundleIdentifier,
            localizedName: app.localizedName ?? bundleIdentifier,
            processIdentifier: app.processIdentifier,
            bundleURL: app.bundleURL,
            launchDate: app.launchDate,
            isHidden: app.isHidden,
            processKind: kind
        )
    }

    /// Whether a non-regular process should be shown as a background tile
    /// when the opt-in is enabled. Requires a user-facing app bundle (bundle
    /// id, localized name and bundle URL) and excludes system daemons and
    /// Docky itself.
    static func isBackgroundProcessEligible(
        _ app: WorkspaceRunningApp,
        excluding excluded: String?
    ) -> Bool {
        guard app.activationPolicy != .regular,
              let bundleIdentifier = app.bundleIdentifier,
              bundleIdentifier != excluded,
              !isSystemBundleIdentifier(bundleIdentifier),
              let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              let bundleURL = app.bundleURL else {
            return false
        }
        let path = bundleURL.standardizedFileURL.path
        let systemPrefixes = [
            "/System/",
            "/usr/",
            "/sbin/",
            "/Library/CoreServices/",
            "/Library/Apple/",
        ]
        return !systemPrefixes.contains { path.hasPrefix($0) }
    }

    private static func isSystemBundleIdentifier(_ bundleIdentifier: String) -> Bool {
        let lowered = bundleIdentifier.lowercased()
        return lowered == "com.apple.dock"
            || lowered == "com.apple.systemuiserver"
            || lowered == "com.apple.controlcenter"
            || lowered == "com.apple.windowmanager"
    }

    /// Oldest → newest. Apps without a launchDate (rare; system apps launched
    /// before our process) are treated as oldest. Bundle identifier is used
    /// as a deterministic tiebreaker.
    static func byLaunchDate(_ lhs: RunningApp, _ rhs: RunningApp) -> Bool {
        switch (lhs.launchDate, rhs.launchDate) {
        case let (l?, r?):
            return l == r
                ? lhs.bundleIdentifier < rhs.bundleIdentifier
                : l < r
        case (nil, _?): return true
        case (_?, nil): return false
        case (nil, nil): return lhs.bundleIdentifier < rhs.bundleIdentifier
        }
    }
}

/// Which termination call a quit request should make.
enum WorkspaceQuitAction: Equatable {
    case terminate
    case forceTerminate

    static func action(force: Bool) -> WorkspaceQuitAction {
        force ? .forceTerminate : .terminate
    }
}

/// How a quit request was issued, recorded with its latency.
enum QuitRequestOutcome: String, Equatable, Sendable {
    case polite
    case forced
    case background
}
