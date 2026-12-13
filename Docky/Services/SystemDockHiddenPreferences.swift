//
//  SystemDockHiddenPreferences.swift
//  Docky
//
//  Decides whether writing the hidden Dock values would change anything.
//  A repeated hide() (toggle already on, reapply after a settings sync)
//  should not restart the Dock for values it already has.
//

import Foundation

enum SystemDockHiddenPreferences {
    /// True when `current` already equals the value Docky would write.
    /// Numbers compare by value so a stored `1000` matches `1000.0`, and
    /// CFBoolean bridges through NSNumber.
    static func matches(_ current: CFPropertyList?, _ desired: CFPropertyList) -> Bool {
        guard let current else { return false }
        if let currentNumber = current as? NSNumber,
           let desiredNumber = desired as? NSNumber {
            return currentNumber.doubleValue == desiredNumber.doubleValue
        }
        return CFEqual(current, desired)
    }

    /// True when at least one managed key is missing or holds another value.
    static func needsDockRestart(
        desired: [String: CFPropertyList],
        current: (String) -> CFPropertyList?
    ) -> Bool {
        desired.contains { key, value in
            !matches(current(key), value)
        }
    }
}
