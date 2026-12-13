//
//  SigningIdentityGuardTests.swift
//  DockyTests
//

import Testing
@testable import Docky

@Suite("Signing identity guard")
struct SigningIdentityGuardTests {
    @Test("No installed app means nothing to compare and nothing to block")
    func noInstalledApp() {
        #expect(SigningIdentityGuard.isForeign(running: "self", installed: nil) == false)
        #expect(SigningIdentityGuard.isForeign(running: nil, installed: nil) == false)
    }

    @Test("A matching requirement is not foreign")
    func matchingRequirement() {
        #expect(
            SigningIdentityGuard.isForeign(
                running: "identifier \"gt.quintero.Docky\" and anchor apple generic",
                installed: "identifier \"gt.quintero.Docky\" and anchor apple generic"
            ) == false
        )
    }

    @Test("A different requirement is foreign")
    func differentRequirement() {
        #expect(
            SigningIdentityGuard.isForeign(
                running: "identifier \"gt.quintero.Docky\" and certificate leaf = H\"abc\"",
                installed: "identifier \"gt.quintero.Docky\" and anchor apple generic"
            )
        )
    }

    @Test("An unsigned or ad-hoc build cannot match the installed requirement")
    func missingRunningRequirement() {
        #expect(
            SigningIdentityGuard.isForeign(
                running: nil,
                installed: "identifier \"gt.quintero.Docky\" and anchor apple generic"
            )
        )
    }
}
