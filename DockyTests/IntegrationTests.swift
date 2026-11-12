//
//  IntegrationTests.swift
//  DockyTests
//
//  Real-system tests: launches DockyTestHelper.app and drives the actual
//  NSWorkspace / WindowRegistry / WorkspaceService pipeline — no mocks.
//  Requires the test host to be signed (docky.py test) so the app's
//  Accessibility grant applies; unpermissioned runs record an issue and
//  bail early rather than fail.
//

import AppKit
import ApplicationServices
import OSLog
import Testing
@testable import Docky

@Suite("Docky integration", .serialized)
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

    @Test("Helper launches, registers in workspace, and exposes its window over AX")
    func helperRegisters() async throws {
        guard requireHarness() else { return }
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
    }

    @Test("quit() removes the helper from the running list and logs real latency")
    func quitLatency() async throws {
        guard requireHarness() else { return }
        let env = LogEnvironment(level: "trace")
        let app = try await NSWorkspace.shared.openApplication(
            at: helperURL,
            configuration: NSWorkspace.OpenConfiguration()
        )
        defer { app.terminate() }

        #expect(await eventually("workspace sees helper before quit") {
            WorkspaceService.shared.isRunning(bundleIdentifier: Self.helperBundleID)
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
}
