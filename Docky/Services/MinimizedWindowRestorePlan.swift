//
//  MinimizedWindowRestorePlan.swift
//  Docky
//
//  Pure choice of which window to restore/focus when an app's tile or the
//  window switcher activates an app. Kept free of AX so mixed, all-minimized
//  and stale-registry cases can be unit-tested deterministically.
//

import Foundation

struct WindowRestoreCandidate: Equatable, Sendable {
    let identifier: String
    let isMinimized: Bool

    init(identifier: String, isMinimized: Bool) {
        self.identifier = identifier
        self.isMinimized = isMinimized
    }
}

enum WindowRestoreChoice: Equatable, Sendable {
    /// Nothing to focus (no windows).
    case none
    /// Focus the already-visible window with this identifier.
    case focusVisible(String)
    /// Deminiaturize then focus this minimized window.
    case restoreMinimized(String)
}

enum MinimizedWindowRestorePlan {
    /// Chooses which window to act on.
    ///
    /// - `windows` is the freshest list for the app in MRU order (frontmost
    ///   first), as returned by AX enumeration.
    /// - `fallbackMinimized` is the registry's minimized list in observation
    ///   order (newest minimized last), used when the fresh list is empty or
    ///   the registry knows a minimized window the fresh list missed.
    static func choice(
        windows: [WindowRestoreCandidate],
        fallbackMinimized: [WindowRestoreCandidate] = []
    ) -> WindowRestoreChoice {
        if let visible = windows.first(where: { !$0.isMinimized }) {
            return .focusVisible(visible.identifier)
        }
        if let minimized = windows.first(where: { $0.isMinimized }) {
            return .restoreMinimized(minimized.identifier)
        }
        if let lastMinimized = fallbackMinimized.last {
            return .restoreMinimized(lastMinimized.identifier)
        }
        return .none
    }

    /// Whether a focus failure should be retried after a fresh AX read. A
    /// stale element (closed/recreated window) returns false from `focus`;
    /// retrying after a resync only helps when the app still has windows.
    static func shouldRetry(focusSucceeded: Bool, hasFreshWindows: Bool) -> Bool {
        !focusSucceeded && hasFreshWindows
    }
}

/// Retry schedule for an AX deminiaturize + raise focus sequence. Raising
/// immediately after clearing `kAXMinimized` often loses the race against the
/// genie animation, so the raise is re-attempted a few times.
struct FocusRetrySchedule: Equatable, Sendable {
    static let defaultDelays: [Duration] = [
        .milliseconds(80),
        .milliseconds(220),
        .milliseconds(420),
    ]

    let delays: [Duration]

    init(delays: [Duration] = FocusRetrySchedule.defaultDelays) {
        self.delays = delays
    }

    var attempts: Int { delays.count }
}
