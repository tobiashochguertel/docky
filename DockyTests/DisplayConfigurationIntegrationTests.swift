//
//  DisplayConfigurationIntegrationTests.swift
//  DockyTests
//
//  Real display reconfiguration: move the menu bar, mirror and unmirror, then
//  restore the captured arrangement. Opt-in because it visibly changes the
//  user's displays:
//
//    defaults write gt.quintero.Docky docky.runDisplayE2E -bool YES
//    mise run docky:test-display-e2e
//

import AppKit
import Testing
@testable import Docky

@MainActor
enum DisplayE2ESupport {
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "docky.runDisplayE2E")
    }

    static var isRequired: Bool {
        UserDefaults.standard.bool(forKey: "docky.requireDisplayE2E")
    }

    static func screensOrExplain() -> [NSScreen]? {
        let screens = NSScreen.screens
        guard isEnabled else {
            print("display E2E skipped: set docky.runDisplayE2E to YES")
            return nil
        }
        guard screens.count >= 2 else {
            let message = "display E2E requires at least 2 screens; found \(screens.count)."
            if isRequired {
                Issue.record("\(message)")
            } else {
                print(message + " Skipping.")
            }
            return nil
        }
        return screens
    }
}

@MainActor
private func waitUntil(
    seconds: TimeInterval = 6,
    _ condition: () -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(100))
    }
    return condition()
}

@Suite("Display configuration E2E")
@MainActor
struct DisplayConfigurationIntegrationTests {
    @Test("The menu bar moves to the other display and back")
    func menuBarMove() async throws {
        guard let screens = DisplayE2ESupport.screensOrExplain() else { return }
        let displays = DisplayTestController.currentDisplays()
        guard let originalMain = displays.first(where: { $0.isMain })?.id,
              let target = displays.first(where: { !$0.isMain && !$0.isSlave })?.id else {
            Issue.record("expected one main and one secondary display")
            return
        }
        let snapshot = DisplayTestController.capture()
        defer { try? DisplayTestController.restore(snapshot) }

        try DisplayTestController.moveMenuBar(to: target)
        #expect(
            await DisplayTestController.waitForFirstScreen(id: target),
            "menu bar did not move to display \(target)"
        )

        try DisplayTestController.restore(snapshot)
        #expect(
            await DisplayTestController.waitForFirstScreen(id: originalMain),
            "menu bar did not return to display \(originalMain)"
        )
        #expect(NSScreen.screens.count == screens.count)
    }

    @Test("Displays stack vertically and restore")
    func stackedDisplays() async throws {
        guard let screens = DisplayE2ESupport.screensOrExplain() else { return }
        let displays = DisplayTestController.currentDisplays()
        guard let main = displays.first(where: { $0.isMain })?.id else {
            Issue.record("expected a main display")
            return
        }
        let snapshot = DisplayTestController.capture()
        defer { try? DisplayTestController.restore(snapshot) }

        try DisplayTestController.stackVertically(menuBarID: main)
        let stacked = await waitUntil(seconds: 6) {
            let frames = NSScreen.screens.map(\.frame)
            guard frames.count == displays.count else { return false }
            let sorted = frames.sorted { $0.minY < $1.minY }
            return sorted.dropFirst().indices.allSatisfy { index in
                abs(sorted[index - 1].maxY - sorted[index].minY) < 1
                    && abs(sorted[index - 1].minX - sorted[index].minX) < 1
            }
        }
        #expect(stacked, "displays are not stacked vertically")
        #expect(await DisplayTestController.waitForScreens(count: screens.count))

        try DisplayTestController.restore(snapshot)
        #expect(await DisplayTestController.waitForScreens(count: screens.count))
    }

    @Test("Mirroring collapses to one screen and unmirror restores both")
    func mirroring() async throws {
        guard let screens = DisplayE2ESupport.screensOrExplain() else { return }
        let displays = DisplayTestController.currentDisplays()
        guard let master = displays.first(where: { $0.isMain })?.id,
              let slave = displays.first(where: { !$0.isMain && !$0.isSlave })?.id else {
            Issue.record("expected two unmirrored displays")
            return
        }
        let snapshot = DisplayTestController.capture()
        defer { try? DisplayTestController.restore(snapshot) }

        try DisplayTestController.setMirrored(master: master, slave: slave)
        #expect(
            await DisplayTestController.waitForScreens(count: 1),
            "mirroring did not collapse the screens"
        )

        try DisplayTestController.unmirror(slave)
        #expect(
            await DisplayTestController.waitForScreens(count: screens.count),
            "unmirror did not restore both screens"
        )

        try DisplayTestController.restore(snapshot)
        #expect(await DisplayTestController.waitForScreens(count: screens.count))
    }
}
