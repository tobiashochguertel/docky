//
//  SystemDockHiddenPreferencesTests.swift
//  DockyTests
//

import Foundation
import Testing
@testable import Docky

@Suite("System Dock hidden preferences")
struct SystemDockHiddenPreferencesTests {
    private let hidden: [String: CFPropertyList] = [
        "autohide": true as CFBoolean,
        "autohide-delay": 1000.0 as CFNumber,
        "autohide-time-modifier": 0.0 as CFNumber,
        "no-bouncing": true as CFBoolean,
        "launchanim": false as CFBoolean,
    ]

    @Test("Values already written in another number representation match")
    func matchingValues() {
        let current: [String: CFPropertyList] = [
            "autohide": NSNumber(value: 1),
            "autohide-delay": NSNumber(value: 1000),
            "autohide-time-modifier": NSNumber(value: 0),
            "no-bouncing": NSNumber(value: true),
            "launchanim": NSNumber(value: false),
        ]
        #expect(
            SystemDockHiddenPreferences.needsDockRestart(
                desired: hidden,
                current: { current[$0] }
            ) == false
        )
    }

    @Test("A different boolean needs a restart")
    func differentBoolean() {
        let current: [String: CFPropertyList] = [
            "autohide": NSNumber(value: 0),
            "autohide-delay": NSNumber(value: 1000),
            "autohide-time-modifier": NSNumber(value: 0),
            "no-bouncing": NSNumber(value: true),
            "launchanim": NSNumber(value: false),
        ]
        #expect(
            SystemDockHiddenPreferences.needsDockRestart(
                desired: hidden,
                current: { current[$0] }
            )
        )
    }

    @Test("A different number needs a restart")
    func differentNumber() {
        let current: [String: CFPropertyList] = [
            "autohide": NSNumber(value: 1),
            "autohide-delay": NSNumber(value: 0.2),
            "autohide-time-modifier": NSNumber(value: 0),
            "no-bouncing": NSNumber(value: true),
            "launchanim": NSNumber(value: false),
        ]
        #expect(
            SystemDockHiddenPreferences.needsDockRestart(
                desired: hidden,
                current: { current[$0] }
            )
        )
    }

    @Test("A missing key needs a restart")
    func missingKey() {
        var current: [String: CFPropertyList] = [
            "autohide": NSNumber(value: 1),
            "autohide-time-modifier": NSNumber(value: 0),
            "no-bouncing": NSNumber(value: true),
            "launchanim": NSNumber(value: false),
        ]
        current["autohide-delay"] = nil
        #expect(
            SystemDockHiddenPreferences.needsDockRestart(
                desired: hidden,
                current: { current[$0] }
            )
        )
    }

    @Test("String values fall back to CFEqual")
    func stringValues() {
        let desired: [String: CFPropertyList] = ["orientation": "left" as CFString]
        #expect(
            SystemDockHiddenPreferences.needsDockRestart(
                desired: desired,
                current: { _ in "left" as CFString }
            ) == false
        )
        #expect(
            SystemDockHiddenPreferences.needsDockRestart(
                desired: desired,
                current: { _ in "right" as CFString }
            )
        )
    }
}
