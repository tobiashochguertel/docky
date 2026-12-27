//
//  PerformanceRecordingService.swift
//  Docky
//
//  Per-area opt-in recording for dock, folder and display performance
//  reports. Settings reports stay always on. Controls live in Syntax:
//  Settings > Debug > Dock Performance, the `DOCKY_PERF_AREA=dock,folder,display`
//  probe environment variable, and a one-shot "Record Next Gesture" arm.
//

import Foundation
import Observation

@MainActor
@Observable
final class PerformanceRecordingService {
    static let shared = PerformanceRecordingService()

    private static let dockKey = "docky.perfRecordDock"
    private static let folderKey = "docky.perfRecordFolders"
    private static let displayKey = "docky.perfRecordDisplay"
    private static let environmentKey = "DOCKY_PERF_AREA"

    private let defaults: UserDefaults
    private let environmentAreas: Set<PerformanceArea>
    private var armedArea: PerformanceArea?

    var recordsDock: Bool {
        didSet {
            guard recordsDock != oldValue else { return }
            defaults.set(recordsDock, forKey: Self.dockKey)
        }
    }

    var recordsFolders: Bool {
        didSet {
            guard recordsFolders != oldValue else { return }
            defaults.set(recordsFolders, forKey: Self.folderKey)
        }
    }

    var recordsDisplays: Bool {
        didSet {
            guard recordsDisplays != oldValue else { return }
            defaults.set(recordsDisplays, forKey: Self.displayKey)
        }
    }

    init(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.defaults = defaults
        self.environmentAreas = Self.parseAreas(environment[Self.environmentKey])
        self.recordsDock = defaults.bool(forKey: Self.dockKey)
        self.recordsFolders = defaults.bool(forKey: Self.folderKey)
        self.recordsDisplays = defaults.bool(forKey: Self.displayKey)
    }

    nonisolated static func parseAreas(_ raw: String?) -> Set<PerformanceArea> {
        guard let raw, !raw.isEmpty else { return [] }
        let values = raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var areas = Set<PerformanceArea>()
        for value in values {
            switch value {
            case "dock": areas.insert(.dock)
            case "folder", "folders": areas.insert(.folder)
            case "display", "displays": areas.insert(.display)
            case "launch": areas.insert(.launch)
            case "settings": areas.insert(.settings)
            default: break
            }
        }
        return areas
    }

    func isPersistentlyEnabled(_ area: PerformanceArea) -> Bool {
        switch area {
        case .settings, .launch: return true
        case .dock: return recordsDock
        case .folder: return recordsFolders
        case .display: return recordsDisplays
        }
    }

    /// Environment override wins for probes. Settings is always on.
    func isRecording(_ area: PerformanceArea) -> Bool {
        if area == .settings { return true }
        if environmentAreas.contains(area) { return true }
        if isPersistentlyEnabled(area) { return true }
        return armedArea == area
    }

    var isArmed: Bool { armedArea != nil }

    /// Arms the next gesture in `area` for a single report without turning
    /// persistent recording on. Returns false for Settings (always on).
    @discardableResult
    func armNextGesture(_ area: PerformanceArea) -> Bool {
        guard area != .settings else { return false }
        armedArea = area
        return true
    }

    func disarm() {
        armedArea = nil
    }

    /// Called by a report producer at the start of a gesture. Consumes a
    /// one-shot arm when it applies and returns whether this area should
    /// create a report right now.
    func takeRecordingPermission(for area: PerformanceArea) -> Bool {
        if area == .settings { return true }
        if environmentAreas.contains(area) || isPersistentlyEnabled(area) {
            if armedArea == area { armedArea = nil }
            return true
        }
        if armedArea == area {
            armedArea = nil
            return true
        }
        return false
    }

    /// Persists the toggles to a fresh defaults store; useful for reset paths.
    func resetToDefaults() {
        recordsDock = false
        recordsFolders = false
        recordsDisplays = false
        armedArea = nil
    }
}
