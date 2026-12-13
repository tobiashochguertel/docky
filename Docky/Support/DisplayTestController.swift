//
//  DisplayTestController.swift
//  Docky
//
//  Test-only display configuration for the all-displays suites. Uses
//  CoreGraphics to snapshot the current arrangement, move the menu bar by
//  re-origining displays, mirror/unmirror, and restore everything.
//
//  Compiled into the Debug app (DEBUG only) so both the tests and the e2e
//  probe can drive real display changes without shelling out to displayplacer.
//

#if DEBUG
import AppKit
import CoreGraphics

struct DisplayDescriptor: Equatable {
    let id: CGDirectDisplayID
    let bounds: CGRect
    let isMain: Bool
    let isMirrored: Bool
    /// True when this display mirrors another one (the slave side).
    let isSlave: Bool

    var width: CGFloat { bounds.width }
    var height: CGFloat { bounds.height }
}

struct DisplayConfigSnapshot {
    struct Entry {
        let id: CGDirectDisplayID
        let mode: CGDisplayMode?
        let origin: CGPoint
        let mirrorOf: CGDirectDisplayID?
    }

    let entries: [Entry]

    var mainID: CGDirectDisplayID? {
        entries.first { $0.origin == .zero }?.id
    }
}

enum DisplayLayoutPlanner {
    /// Left-to-right arrangement with `menuBarID` at (0,0). Displays keep the
    /// order given; widths decide the offsets.
    static func origins(
        displays: [(id: CGDirectDisplayID, width: CGFloat)],
        menuBarID: CGDirectDisplayID
    ) -> [CGDirectDisplayID: CGPoint] {
        guard displays.contains(where: { $0.id == menuBarID }) else { return [:] }
        var result: [CGDirectDisplayID: CGPoint] = [menuBarID: .zero]
        var x = displays.first(where: { $0.id == menuBarID })?.width ?? 0
        for display in displays where display.id != menuBarID {
            result[display.id] = CGPoint(x: x, y: 0)
            x += display.width
        }
        return result
    }

    /// Stacked arrangement with `menuBarID` on top at (0,0); the others are
    /// placed below it at cumulative heights.
    static func verticalOrigins(
        displays: [(id: CGDirectDisplayID, height: CGFloat)],
        menuBarID: CGDirectDisplayID
    ) -> [CGDirectDisplayID: CGPoint] {
        guard displays.contains(where: { $0.id == menuBarID }) else { return [:] }
        var result: [CGDirectDisplayID: CGPoint] = [menuBarID: .zero]
        var y = displays.first(where: { $0.id == menuBarID })?.height ?? 0
        for display in displays where display.id != menuBarID {
            result[display.id] = CGPoint(x: 0, y: y)
            y += display.height
        }
        return result
    }
}

@MainActor
enum DisplayTestController {
    static func currentDisplays() -> [DisplayDescriptor] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        return ids.map { id in
            DisplayDescriptor(
                id: id,
                bounds: CGDisplayBounds(id),
                isMain: CGDisplayIsMain(id) != 0,
                isMirrored: CGDisplayIsInMirrorSet(id) != 0,
                isSlave: CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay
            )
        }
    }

    static func capture() -> DisplayConfigSnapshot {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let entries = ids.map { id -> DisplayConfigSnapshot.Entry in
            let master = CGDisplayMirrorsDisplay(id)
            return DisplayConfigSnapshot.Entry(
                id: id,
                mode: CGDisplayCopyDisplayMode(id),
                origin: CGDisplayBounds(id).origin,
                mirrorOf: master == kCGNullDirectDisplay ? nil : master
            )
        }
        return DisplayConfigSnapshot(entries: entries)
    }

    static func restore(_ snapshot: DisplayConfigSnapshot) throws {
        guard let config = beginConfiguration() else { throw DisplayTestError.configurationFailed }
        defer { CGCompleteDisplayConfiguration(config, .forSession) }

        for entry in snapshot.entries {
            if entry.mirrorOf == nil, CGDisplayIsInMirrorSet(entry.id) != 0 {
                CGConfigureDisplayMirrorOfDisplay(config, entry.id, kCGNullDirectDisplay)
            }
        }
        for entry in snapshot.entries {
            if let mode = entry.mode {
                CGConfigureDisplayWithDisplayMode(config, entry.id, mode, nil)
            }
        }
        for entry in snapshot.entries {
            CGConfigureDisplayOrigin(
                config,
                entry.id,
                Int32(entry.origin.x.rounded()),
                Int32(entry.origin.y.rounded())
            )
        }
        for entry in snapshot.entries {
            if let master = entry.mirrorOf {
                CGConfigureDisplayMirrorOfDisplay(config, entry.id, master)
            }
        }
    }

    static func moveMenuBar(to targetID: CGDirectDisplayID) throws {
        let displays = currentDisplays().filter { !$0.isSlave }
        guard displays.contains(where: { $0.id == targetID }) else {
            throw DisplayTestError.unknownDisplay(targetID)
        }
        let origins = DisplayLayoutPlanner.origins(
            displays: displays.map { ($0.id, $0.width) },
            menuBarID: targetID
        )
        try apply(origins: origins, displays: displays)
    }

    /// Stack the displays vertically below the menu-bar display.
    static func stackVertically(menuBarID: CGDirectDisplayID? = nil) throws {
        let displays = currentDisplays().filter { !$0.isSlave }
        guard let target = menuBarID ?? displays.first(where: { $0.isMain })?.id else {
            throw DisplayTestError.configurationFailed
        }
        guard displays.contains(where: { $0.id == target }) else {
            throw DisplayTestError.unknownDisplay(target)
        }
        let origins = DisplayLayoutPlanner.verticalOrigins(
            displays: displays.map { ($0.id, $0.height) },
            menuBarID: target
        )
        try apply(origins: origins, displays: displays)
    }

    private static func apply(
        origins: [CGDirectDisplayID: CGPoint],
        displays: [DisplayDescriptor]
    ) throws {
        guard let config = beginConfiguration() else { throw DisplayTestError.configurationFailed }
        defer { CGCompleteDisplayConfiguration(config, .forSession) }
        for display in displays {
            guard let origin = origins[display.id] else { continue }
            CGConfigureDisplayOrigin(
                config,
                display.id,
                Int32(origin.x.rounded()),
                Int32(origin.y.rounded())
            )
        }
    }

    static func setMirrored(
        master: CGDirectDisplayID,
        slave: CGDirectDisplayID
    ) throws {
        guard master != slave else { return }
        guard let config = beginConfiguration() else { throw DisplayTestError.configurationFailed }
        defer { CGCompleteDisplayConfiguration(config, .forSession) }
        CGConfigureDisplayMirrorOfDisplay(config, slave, master)
    }

    static func unmirror(_ displayID: CGDirectDisplayID) throws {
        guard let config = beginConfiguration() else { throw DisplayTestError.configurationFailed }
        defer { CGCompleteDisplayConfiguration(config, .forSession) }
        CGConfigureDisplayMirrorOfDisplay(config, displayID, kCGNullDirectDisplay)
    }

    static func waitForScreens(
        count: Int,
        timeout: Duration = .seconds(6)
    ) async -> Bool {
        await waitUntil(timeout: timeout) { NSScreen.screens.count == count }
    }

    static func waitForFirstScreen(
        id: CGDirectDisplayID,
        timeout: Duration = .seconds(6)
    ) async -> Bool {
        await waitUntil(timeout: timeout) {
            NSScreen.screens.first.flatMap(MainWindow.displayID(for:)) == id
        }
    }

    private static func waitUntil(
        timeout: Duration,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    private static func beginConfiguration() -> CGDisplayConfigRef? {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else { return nil }
        return config
    }

}

enum DisplayTestError: Error, CustomStringConvertible {
    case configurationFailed
    case unknownDisplay(CGDirectDisplayID)

    var description: String {
        switch self {
        case .configurationFailed: "CGBeginDisplayConfiguration failed"
        case .unknownDisplay(let id): "display \(id) is not active"
        }
    }
}
#endif
