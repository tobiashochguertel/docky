//
//  MinimizedWindowRestorePlanTests.swift
//  DockyTests
//
//  Covers the pure minimized-window restore decision: visible-first, then
//  minimized, then the registry's newest minimized fallback, plus retry
//  decisions.
//

import Testing
@testable import Docky

@Suite("Minimized window restore plan")
struct MinimizedWindowRestorePlanTests {
    private func window(_ id: String, minimized: Bool = false) -> WindowRestoreCandidate {
        WindowRestoreCandidate(identifier: id, isMinimized: minimized)
    }

    @Test("A visible window wins even when a minimized window is newer")
    func visibleWinsInMixedState() {
        let choice = MinimizedWindowRestorePlan.choice(
            windows: [window("min", minimized: true), window("visible", minimized: false)]
        )
        #expect(choice == .focusVisible("visible"))
    }

    @Test("The most recent minimized window is restored when all are minimized")
    func restoresFirstMinimizedInMRUOrder() {
        let choice = MinimizedWindowRestorePlan.choice(
            windows: [window("recent", minimized: true), window("older", minimized: true)]
        )
        #expect(choice == .restoreMinimized("recent"))
    }

    @Test("A stale registry minimized entry is used when fresh windows are missing")
    func fallsBackToRegistryMinimized() {
        let choice = MinimizedWindowRestorePlan.choice(
            windows: [],
            fallbackMinimized: [
                window("first", minimized: true),
                window("newest", minimized: true),
            ]
        )
        #expect(choice == .restoreMinimized("newest"))
    }

    @Test("No windows anywhere yields no focus action")
    func noWindows() {
        #expect(MinimizedWindowRestorePlan.choice(windows: []) == .none)
    }

    @Test("Only a failed focus with fresh windows is retried")
    func retryDecision() {
        #expect(MinimizedWindowRestorePlan.shouldRetry(focusSucceeded: false, hasFreshWindows: true))
        #expect(!MinimizedWindowRestorePlan.shouldRetry(focusSucceeded: true, hasFreshWindows: true))
        #expect(!MinimizedWindowRestorePlan.shouldRetry(focusSucceeded: false, hasFreshWindows: false))
    }

    @Test("Default focus retry schedule has bounded attempts")
    func retrySchedule() {
        let schedule = FocusRetrySchedule()
        #expect(schedule.attempts == 3)
        #expect(schedule.delays == FocusRetrySchedule.defaultDelays)
    }
}
