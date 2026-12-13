//
//  SystemDockVisibilityIntegrationTests.swift
//  DockyTests
//
//  Destructive: it writes the hidden values into com.apple.dock, restarts the
//  Dock, and restores the captured snapshot afterwards. Opt-in because the
//  Dock visibly restarts twice.
//
//  Enable with:
//    defaults write gt.quintero.Docky docky.runSystemDockIntegration -bool YES
//  Then run:
//    xcodebuild test-without-building ... -only-testing:DockyTests/SystemDockVisibilityIntegrationTests
//  Disable it again with the same key set to NO.
//

import AppKit
import Testing
@testable import Docky

@Suite(
    "System Dock visibility",
    .serialized,
    .enabled(if: UserDefaults.standard.bool(forKey: "docky.runSystemDockIntegration"))
)
@MainActor
struct SystemDockVisibilityIntegrationTests {
    @Test("A repeated hide() does not restart the Dock again")
    func hideIsIdempotent() async throws {
        let service = SystemDockVisibilityService.shared
        // If Docky already hides the Dock, leave the user's configuration
        // alone: only the no-op branch can be checked safely.
        let alreadyHidden = service.hasSnapshot

        let initialPID = dockPID()
        service.hide()

        if alreadyHidden {
            #expect(
                await stays(at: initialPID, for: .seconds(1.5)),
                "hide() must not restart a Dock whose preferences are already hidden"
            )
            return
        }

        #expect(
            await eventually { current in current != nil && current != initialPID },
            "the first hide() should write the values and restart the Dock"
        )

        let hiddenPID = dockPID()
        #expect(hiddenPID != nil)
        service.hide()
        #expect(
            await stays(at: hiddenPID, for: .seconds(1.5)),
            "the second hide() must not restart the Dock"
        )

        service.restore()
        #expect(
            await eventually { current in current != nil && current != hiddenPID },
            "restore() should put the original values back and restart the Dock"
        )
    }

    private func dockPID() -> pid_t? {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock")
            .first?
            .processIdentifier
    }

    private func stays(at pid: pid_t?, for duration: Duration) async -> Bool {
        let deadline = ContinuousClock.now + duration
        while ContinuousClock.now < deadline {
            if dockPID() != pid { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return dockPID() == pid
    }

    private func eventually(
        _ condition: @escaping (pid_t?) -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            if condition(dockPID()) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition(dockPID())
    }
}
