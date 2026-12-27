//
//  AppContextActionPolicy.swift
//  Docky
//
//  Pure modifier-to-quit policy shared by the fallback context menu and the
//  MenuCatalog path. The system Dock swaps Quit for Force Quit while Option
//  is held; Docky also accepts Command so the user's muscle memory works,
//  and promotes Force Kill for an app that is not responding.
//

import AppKit

enum AppQuitMenuAction: Equatable, Sendable {
    /// Polite Quit item.
    case quit
    /// Destructive Force Kill item. `promoted` means the app is hung and the
    /// item sits at the top of the menu without needing a modifier.
    case forceKill(promoted: Bool)
}

enum AppContextActionPolicy {
    /// Command and Option (alone or combined, ignoring Caps Lock/Shift)
    /// request a forced termination.
    static func usesForceKill(modifierFlags: NSEvent.ModifierFlags) -> Bool {
        modifierFlags.contains(.option) || modifierFlags.contains(.command)
    }

    static func quitAction(
        modifierFlags: NSEvent.ModifierFlags,
        isNotResponding: Bool
    ) -> AppQuitMenuAction {
        if isNotResponding {
            return .forceKill(promoted: true)
        }
        return usesForceKill(modifierFlags: modifierFlags) ? .forceKill(promoted: false) : .quit
    }
}
