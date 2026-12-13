//
//  DisplayTopology.swift
//  Docky
//
//  Stable display identity and the panel plan for `.allDisplays`.
//  Extracted from AppDelegate so topology changes can be tested with fake
//  displays instead of a second monitor.
//

import AppKit

/// One connected display, independent of NSScreen reference identity.
struct DisplayIdentity: Hashable, Sendable {
    let id: UInt32
    let name: String
    let frame: CGRect

    init(id: UInt32, name: String, frame: CGRect) {
        self.id = id
        self.name = name
        self.frame = frame
    }
}

/// The connected displays in `NSScreen.screens` order. The first display is
/// the one that currently owns the menu bar, which is what decides overlay
/// ownership.
struct DisplayTopology: Equatable, Sendable {
    let displays: [DisplayIdentity]

    init(displays: [DisplayIdentity]) {
        self.displays = displays
    }

    var menuBarDisplayID: UInt32? { displays.first?.id }

    var secondaryDisplayIDs: [UInt32] {
        displays.dropFirst().map(\.id)
    }

    func contains(_ id: UInt32) -> Bool {
        displays.contains { $0.id == id }
    }

    func display(_ id: UInt32) -> DisplayIdentity? {
        displays.first { $0.id == id }
    }
}

/// What `synchronizeDisplayWindows()` should do for the current topology.
struct DisplayWindowPlan: Equatable {
    /// Display the owner panel must be pinned to. `nil` clears the pin, which
    /// is what every mode except `.allDisplays` needs so `targetScreen()` can
    /// follow the pointer or the primary display again.
    let ownerDisplayID: UInt32?
    /// Extra panels to create, in display order.
    let panelsToCreate: [UInt32]
    /// Extra panels whose display disappeared or became the owner.
    let panelsToClose: [UInt32]
}

enum DisplayWindowPlanner {
    /// Pure plan for one topology. `existingExtraIDs` are the displays that
    /// already have an extra panel; the owner is tracked separately.
    static func plan(
        topology: DisplayTopology,
        allDisplays: Bool,
        existingExtraIDs: Set<UInt32>
    ) -> DisplayWindowPlan {
        guard allDisplays, let ownerDisplayID = topology.menuBarDisplayID else {
            return DisplayWindowPlan(
                ownerDisplayID: nil,
                panelsToCreate: [],
                panelsToClose: existingExtraIDs.sorted()
            )
        }

        let desired = Set(topology.secondaryDisplayIDs)
        let panelsToCreate = topology.secondaryDisplayIDs.filter {
            !existingExtraIDs.contains($0)
        }
        // An extra on the menu-bar display is a duplicate: the owner moves
        // there. Displays that vanished also close their panels.
        let panelsToClose = existingExtraIDs
            .filter { !desired.contains($0) }
            .sorted()

        return DisplayWindowPlan(
            ownerDisplayID: ownerDisplayID,
            panelsToCreate: panelsToCreate,
            panelsToClose: panelsToClose
        )
    }
}

extension DisplayTopology {
    /// Builds the topology from the live screens. The first screen owns the
    /// menu bar; screens without a display ID are dropped because they cannot
    /// be keyed stably.
    static func current() -> DisplayTopology {
        let displays = NSScreen.screens.compactMap { screen -> DisplayIdentity? in
            guard let id = MainWindow.displayID(for: screen) else { return nil }
            return DisplayIdentity(
                id: id,
                name: screen.localizedName,
                frame: screen.frame
            )
        }
        return DisplayTopology(displays: displays)
    }
}
