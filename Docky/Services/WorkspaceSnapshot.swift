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

enum WorkspaceSnapshot {
    /// Regular apps only, without the excluded bundle (Docky itself), one
    /// entry per bundle identifier, oldest launch first.
    static func runningApps(
        from observed: [WorkspaceRunningApp],
        excludingBundleIdentifier excluded: String?
    ) -> [RunningApp] {
        var byBundleIdentifier: [String: RunningApp] = [:]
        for app in observed where app.activationPolicy == .regular {
            guard let bundleIdentifier = app.bundleIdentifier,
                  bundleIdentifier != excluded else { continue }
            byBundleIdentifier[bundleIdentifier] = RunningApp(
                bundleIdentifier: bundleIdentifier,
                localizedName: app.localizedName ?? bundleIdentifier,
                processIdentifier: app.processIdentifier,
                bundleURL: app.bundleURL,
                launchDate: app.launchDate,
                isHidden: app.isHidden
            )
        }
        return byBundleIdentifier.values.sorted(by: byLaunchDate)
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
