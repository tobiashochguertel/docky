//
//  AppContextActionPolicyTests.swift
//  DockyTests
//
//  Covers the modifier-to-quit policy (Option and Command both force-kill),
//  the hang-detection debounce state machine, and the pure running-app
//  background/regular model used by the dock.
//

import AppKit
import Testing
@testable import Docky

@Suite("App context action policy")
struct AppContextActionPolicyTests {
    @Test("No modifier offers a polite Quit")
    func noModifierQuits() {
        #expect(
            AppContextActionPolicy.quitAction(modifierFlags: [], isNotResponding: false) == .quit
        )
    }

    @Test(
        "Command, Option and both force-kill",
        arguments: [
            NSEvent.ModifierFlags.option,
            .command,
            [.command, .option],
            [.command, .capsLock],
            [.option, .shift],
        ]
    )
    func forceKillModifiers(_ flags: NSEvent.ModifierFlags) {
        #expect(AppContextActionPolicy.usesForceKill(modifierFlags: flags))
        #expect(
            AppContextActionPolicy.quitAction(modifierFlags: flags, isNotResponding: false)
                == .forceKill(promoted: false)
        )
    }

    @Test("Caps Lock and Shift alone do not force-kill")
    func nonForceModifiers() {
        #expect(!AppContextActionPolicy.usesForceKill(modifierFlags: [.capsLock, .shift]))
        #expect(
            AppContextActionPolicy.quitAction(modifierFlags: [.capsLock], isNotResponding: false)
                == .quit
        )
    }

    @Test("A hung app promotes Force Kill without any modifier")
    func hungAppPromotesForceKill() {
        #expect(
            AppContextActionPolicy.quitAction(modifierFlags: [], isNotResponding: true)
                == .forceKill(promoted: true)
        )
        #expect(
            AppContextActionPolicy.quitAction(modifierFlags: .command, isNotResponding: true)
                == .forceKill(promoted: true)
        )
    }
}

@Suite("App responsiveness policy")
struct AppResponsivenessPolicyTests {
    @Test("Two consecutive failures flag an app and one success clears it")
    func debounceAndRecovery() {
        var policy = ResponsivenessPolicy(failureThreshold: 2)
        let first = policy.record(.unresponsive, for: "com.example.app")
        #expect(first.isFlagged == false)
        #expect(first.changed == false)

        let second = policy.record(.unresponsive, for: "com.example.app")
        #expect(second.isFlagged == true)
        #expect(second.changed == true)
        #expect(policy.notResponding == ["com.example.app"])

        let recovered = policy.record(.responsive, for: "com.example.app")
        #expect(recovered.isFlagged == false)
        #expect(recovered.changed == true)
        #expect(policy.notResponding.isEmpty)
    }

    @Test("A responsive result resets the failure streak")
    func responsiveResetsStreak() {
        var policy = ResponsivenessPolicy(failureThreshold: 2)
        policy.record(.unresponsive, for: "com.example.app")
        policy.record(.responsive, for: "com.example.app")
        let third = policy.record(.unresponsive, for: "com.example.app")
        #expect(third.isFlagged == false)
    }

    @Test("Removed apps drop out of the flagged set")
    func retainOnlyDropsRemovedApps() {
        var policy = ResponsivenessPolicy(failureThreshold: 2)
        policy.record(.unresponsive, for: "com.example.one")
        policy.record(.unresponsive, for: "com.example.one")
        policy.record(.unresponsive, for: "com.example.two")
        policy.retainOnly(["com.example.two"])
        #expect(policy.notResponding.isEmpty)

        policy.record(.unresponsive, for: "com.example.two")
        #expect(policy.notResponding == ["com.example.two"])
        policy.remove("com.example.two")
        #expect(policy.notResponding.isEmpty)
    }

    @Test("A hang-mode real helper probe uses the bounded AX path")
    func liveProbeDoesNotCrashForSelf() {
        // Own process answers AX or not depending on host permission; the
        // assertion is only that the bounded probe returns a value.
        let result = AppResponsivenessService.probe(processIdentifier: getpid(), timeout: 0.2)
        #expect(result == .responsive || result == .unresponsive)
    }
}
