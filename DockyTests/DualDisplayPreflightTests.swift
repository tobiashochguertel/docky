//
//  DualDisplayPreflightTests.swift
//  DockyTests
//
//  Always runs, so a strict dual-display run reports the missing screen
//  instead of only showing skipped tests.
//

import AppKit
import Testing
@testable import Docky

@Suite("Dual display preflight")
@MainActor
struct DualDisplayPreflightTests {
    @Test("Screen availability is what the dual-display suite expects")
    func screenAvailability() {
        let count = NSScreen.screens.count
        let required = DualDisplayTestSupport.isRequired
        let skipped = DualDisplayTestSupport.isSkippedByPreference
        print(
            "dual-display preflight: screens=\(count) required=\(required) skippedByPreference=\(skipped)"
        )
        if required, count < 2 {
            let message = "dual-display tests require at least 2 screens; found \(count). "
                + "Connect a second display, or unset docky.requireDualDisplayTests to skip."
            Issue.record("\(message)")
        }
    }
}
