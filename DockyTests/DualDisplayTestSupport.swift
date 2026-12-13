//
//  DualDisplayTestSupport.swift
//  DockyTests
//
//  Tests that need two real screens must not fail (or hang) when the Mac is
//  presenting a single virtual display, for example Ferry's portrait screen
//  while working remotely. They skip with a printed reason by default.
//
//  Preferences:
//    docky.requireDualDisplayTests = YES  fail clearly when fewer than 2 screens
//    docky.skipDualDisplayTests    = YES  skip even when 2 screens are attached
//

import AppKit
import Testing

@MainActor
enum DualDisplayTestSupport {
    static var screenCount: Int { NSScreen.screens.count }

    static var isRequired: Bool {
        UserDefaults.standard.bool(forKey: "docky.requireDualDisplayTests")
    }

    static var isSkippedByPreference: Bool {
        UserDefaults.standard.bool(forKey: "docky.skipDualDisplayTests")
    }

    /// Returns the screens when the suite can run, otherwise records why not.
    static func screensOrExplain() -> [NSScreen]? {
        let screens = NSScreen.screens
        if isSkippedByPreference {
            print("dual-display tests skipped by docky.skipDualDisplayTests")
            return nil
        }
        guard screens.count >= 2 else {
            let message = "dual-display tests require at least 2 screens; found \(screens.count). "
                + "Connect a second display, or leave docky.requireDualDisplayTests unset to skip."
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

