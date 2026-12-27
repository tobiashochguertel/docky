//
//  IntegrationTests.swift
//  DockyTests
//
//  Real-system tests: launches DockyTestHelper.app and drives the actual
//  NSWorkspace / WindowRegistry / WorkspaceService pipeline — no mocks.
//  Requires the test host to be signed (docky.py test) so the app's
//  Accessibility grant applies; unpermissioned runs record an issue and
//  bail early rather than fail. Opt-in via `docky.runHelperIntegration`
//  because LaunchServices occasionally refuses to start the helper.
//

import AppKit
import ApplicationServices
import OSLog
import Testing
@testable import Docky

/// Launches a second app, so it is opt-in: `docky:test` skips it and
/// `docky:test-e2e` sets `docky.runHelperIntegration`. The environment is not
/// inherited by the test host, so the opt-in travels through the app's
/// defaults domain. The registration and quit contracts are covered in
/// process by WorkspaceSnapshotTests.
@Suite(
    "Docky integration",
    .serialized,
    .enabled(if: UserDefaults.standard.bool(forKey: "docky.runHelperIntegration"))
)
@MainActor
struct IntegrationTests {
    static let helperBundleID = "gt.quintero.Docky.TestHelper"
    static let helperWindowTitle = "Docky Test Helper"

    /// DockyTestHelper.app is a sibling product of the test host app.
    private var helperURL: URL {
        Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appending(path: "DockyTestHelper.app")
    }

    private func launchHelper(mode: String = "") async throws -> NSRunningApplication {
        // LaunchServices occasionally refuses to spawn the helper
        // (procNotFound); retry briefly before giving up.
        var lastError: Error?
        for attempt in 0..<4 {
            let configuration = NSWorkspace.OpenConfiguration()
            if !mode.isEmpty {
                configuration.environment = ProcessInfo.processInfo.environment.merging(
                    ["DOCKY_HELPER_MODE": mode],
                    uniquingKeysWith: { _, new in new }
                )
            }
            do {
                return try await NSWorkspace.shared.openApplication(at: helperURL, configuration: configuration)
            } catch {
                lastError = error
                try? await Task.sleep(for: .milliseconds(400 * (attempt + 1)))
            }
        }
        throw lastError ?? NSError(domain: "DockyTests", code: 1)
    }

    /// Polls `condition` until it holds or the timeout elapses.
    @MainActor
    private func eventually(
        _ description: String,
        timeout: Duration = .seconds(15),
        poll: Duration = .milliseconds(200),
        until condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: poll)
        }
        return condition()
    }

    private func requireHarness() -> Bool {
        guard FileManager.default.fileExists(atPath: helperURL.path) else {
            Issue.record("DockyTestHelper.app not built at \(helperURL.path)")
            return false
        }
        guard AXIsProcessTrusted() else {
            Issue.record("Test host lacks Accessibility permission; run `docky.py test` so the signed host inherits the app's grant")
            return false
        }
        return true
    }

    /// One real launch, covering registration over AX and the quit path.
    /// Everything else about these contracts runs in process in
    /// WorkspaceSnapshotTests.
    @Test("Helper registers over AX, then quits and leaves the running list")
    func helperLifecycle() async throws {
        guard requireHarness() else { return }
        let env = LogEnvironment(level: "trace")
        let app = try await NSWorkspace.shared.openApplication(
            at: helperURL,
            configuration: NSWorkspace.OpenConfiguration()
        )
        defer { app.terminate() }

        #expect(await eventually("running applications lists helper") {
            !NSRunningApplication.runningApplications(withBundleIdentifier: Self.helperBundleID).isEmpty
        })
        #expect(await eventually("WorkspaceService reports helper running") {
            WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID)
        })
        #expect(await eventually("WindowRegistry sees helper window") {
            WindowRegistry.shared.windows(forBundleIdentifier: Self.helperBundleID)
                .contains { $0.windowTitle == Self.helperWindowTitle }
        })

        WorkspaceService.shared.quit(bundleIdentifier: Self.helperBundleID)

        #expect(await eventually("helper process exited") {
            NSRunningApplication.runningApplications(withBundleIdentifier: Self.helperBundleID).isEmpty
        })
        #expect(await eventually("workspace dropped helper") {
            !WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID)
        })

        let quitMessages = env.captured.filter { $0.category == "quit" }
        #expect(quitMessages.contains { $0.message.contains("requested \(Self.helperBundleID)") })
        #expect(quitMessages.contains {
            $0.type == .info
                && $0.message.contains(Self.helperBundleID)
                && $0.message.contains("left running list")
                && $0.message.contains("ms after quit request")
        })
    }

    @Test("A quit-ignoring helper survives polite quit and dies on Force Kill")
    func forceKillHonorsPolicy() async throws {
        guard requireHarness() else { return }
        let env = LogEnvironment(level: "info")
        let app = try await launchHelper(mode: "ignoreQuit")
        defer {
            if !app.isTerminated { app.forceTerminate() }
        }

        #expect(await eventually("helper running") {
            WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID)
        })

        WorkspaceService.shared.quit(bundleIdentifier: Self.helperBundleID, force: false)
        try? await Task.sleep(for: .milliseconds(500))
        #expect(!app.isTerminated, "politely-terminating helper should still be alive")
        #expect(WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID))

        WorkspaceService.shared.quit(bundleIdentifier: Self.helperBundleID, force: true)
        #expect(await eventually("force-killed helper exited", timeout: .seconds(2)) {
            app.isTerminated && !WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID)
        })
        #expect(env.captured.contains { $0.message.contains("outcome=forced") })
    }

    @Test("Closing the last window while alive becomes a background process only when opted in")
    func backgroundProcessOptIn() async throws {
        guard requireHarness() else { return }
        let preferences = DockyPreferences.shared
        let original = preferences.showsBackgroundProcessApps
        defer {
            preferences.showsBackgroundProcessApps = original
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: Self.helperBundleID) {
                running.forceTerminate()
            }
        }
        preferences.showsBackgroundProcessApps = true

        let app = try await launchHelper(mode: "background")
        #expect(await eventually("helper registers as background process") {
            WorkspaceService.shared.isBackgroundProcess(bundleIdentifier: Self.helperBundleID)
        })
        #expect(!WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID))
        #expect(app.isTerminated == false)

        preferences.showsBackgroundProcessApps = false
        #expect(await eventually("opt-out drops background entry") {
            WorkspaceService.shared.runningProcessKind(bundleIdentifier: Self.helperBundleID) == nil
        })
        #expect(!app.isTerminated, "process keeps running while hidden")

        preferences.showsBackgroundProcessApps = true
        #expect(await eventually("opt-in restores background entry") {
            WorkspaceService.shared.isBackgroundProcess(bundleIdentifier: Self.helperBundleID)
        })
    }

    @Test("Clicking a minimized app restores and focuses its window repeatedly")
    func minimizedWindowRestores() async throws {
        guard requireHarness() else { return }
        let app = try await launchHelper()
        defer { if !app.isTerminated { app.forceTerminate() } }
        #expect(await eventually("helper window registered") {
            WindowRegistry.shared.windows(forBundleIdentifier: Self.helperBundleID)
                .contains { $0.windowTitle == Self.helperWindowTitle }
        })

        func liveWindow() -> AppWindow? {
            WindowRegistry.shared.liveWindows(for: app.processIdentifier)
                .first { $0.windowTitle == Self.helperWindowTitle }
                ?? WindowRegistry.shared.windows(forBundleIdentifier: Self.helperBundleID)
                    .first { $0.windowTitle == Self.helperWindowTitle }
        }

        for iteration in 1...3 {
            let window = try #require(liveWindow())
            // Minimize directly through the registry so the test does not
            // depend on a pointer. Read the state from a fresh AX
            // enumeration: observers can lag the AX attribute on a busy
            // runner.
            #expect(WorkspaceService.shared.minimize(window: window), "minimize #\(iteration)")
            #expect(await eventually("window minimized #\(iteration)") {
                liveWindow()?.isMinimized == true
            })

            WorkspaceService.shared.activateOrOpen(
                bundleIdentifier: Self.helperBundleID,
                focusSingleWindow: true
            )

            #expect(await eventually("window restored #\(iteration)", timeout: .seconds(4)) {
                liveWindow()?.isMinimized == false
            })
            #expect(await eventually("window on screen #\(iteration)", timeout: .seconds(4)) {
                let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                return entries.contains { entry in
                    (entry[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
                        && (entry[kCGWindowLayer as String] as? Int) == 0
                }
            })
        }
    }

    @Test("A helper that sets a dock badge surface appears in the badge map")
    func badgeHelperIntegration() async throws {
        guard requireHarness() else { return }
        let app = try await launchHelper(mode: "badge")
        defer { if !app.isTerminated { app.forceTerminate() } }

        #expect(await eventually("badge map publishes helper badge", timeout: .seconds(10)) {
            DockBadgeService.shared.refreshNow()
            return DockBadgeService.shared.badge(forBundleIdentifier: Self.helperBundleID) == "3"
        })
    }

    @Test("A stopped (hung) helper is flagged not responding and clears on resume")
    func hangDetectionIntegration() async throws {
        guard requireHarness() else { return }
        let app = try await launchHelper()
        defer {
            kill(app.processIdentifier, SIGCONT)
            if !app.isTerminated { app.forceTerminate() }
        }
        #expect(await eventually("helper running") {
            WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID)
        })

        kill(app.processIdentifier, SIGSTOP)
        let service = AppResponsivenessService.shared
        // The service does not self-start in the test host, so drive probes
        // manually until the debounce threshold is reached.
        var flagged = false
        for _ in 0..<8 where !flagged {
            service.probeNow()
            try? await Task.sleep(for: .milliseconds(1500))
            flagged = service.isNotResponding(bundleIdentifier: Self.helperBundleID)
        }
        #expect(flagged, "service flags stopped helper")

        kill(app.processIdentifier, SIGCONT)
        try? await Task.sleep(for: .milliseconds(300))
        var cleared = false
        for _ in 0..<8 where !cleared {
            service.probeNow()
            try? await Task.sleep(for: .milliseconds(600))
            cleared = !service.isNotResponding(bundleIdentifier: Self.helperBundleID)
        }
        #expect(cleared, "service clears resumed helper")
    }
}
