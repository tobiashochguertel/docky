//
//  CompositorDiagnostics.swift
//  Docky
//
//  Correlates Docky's compositor-facing work with actual GPU utilization.
//  WindowServer GPU time is spent on backdrop blurs, window snapshots and
//  layer updates. This service counts those operations and samples the GPU
//  performance statistics once per interval so a log excerpt can show which
//  Docky path grows alongside the load.
//
//  Logging is permanent and follows the DockyLog path configuration:
//  `compositor` (or `compositor.gpu`) at debug enables the summary,
//  `compositor.blur` logs blur changes and `compositor.layer` logs layer
//  changes. Global debug (`mise run docky:perf-on`) enables all of them.
//  With every matching path below debug, recording calls return immediately.
//  SwiftUI body counts require the DEBUG-only `traceChanges()` call sites;
//  WindowServer queries, blur changes and the GPU sample are available in
//  Release builds too.
//

import Foundation
import IOKit

nonisolated final class CompositorDiagnostics: @unchecked Sendable {
    static let shared = CompositorDiagnostics()

    /// Logging path for the periodic GPU/compositor summary.
    static let logCategory: DockyLogPath = .compositorGPU
    /// Logging path for backdrop-blur changes.
    static let blurCategory: DockyLogPath = .compositorBlur
    /// Logging path for explicit layer/compositing changes.
    static let layerCategory: DockyLogPath = .compositorLayer

    private struct Snapshot {
        var bodyCounts: [String: Int]
        var windowServerQueries: Int
        var windowServerMilliseconds: Double
        var blurChanges: Int
        var layerChanges: Int
    }

    private let lock = NSLock()
    private var bodyCounts: [String: Int] = [:]
    private var windowServerQueries = 0
    private var windowServerMilliseconds: Double = 0
    private var blurChanges = 0
    private var layerChanges = 0
    private var timer: DispatchSourceTimer?

    #if DEBUG
    private static let bodyCountingAvailable = true
    #else
    private static let bodyCountingAvailable = false
    #endif
    private static let sampleInterval: TimeInterval = 2

    private init() {}

    /// True while the `compositor.gpu` path is enabled at debug or lower.
    static var isSummaryEnabled: Bool {
        DockyLog.isEnabled(.debug, category: logCategory)
    }

    /// Installs the periodic summary timer. Safe to call once from launch.
    func start() {
        guard timer == nil else { return }
        DockyLog.write(.debug, Self.logCategory, "sampling every \(Int(Self.sampleInterval))s")
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + Self.sampleInterval,
            repeating: Self.sampleInterval,
            leeway: .milliseconds(200)
        )
        timer.setEventHandler { [weak self] in
            self?.sample()
        }
        timer.resume()
        self.timer = timer
    }

    /// Counts one SwiftUI body evaluation. `traceChanges()` already checked
    /// the path gate before calling, so this stays a single locked increment.
    func recordBody(_ view: String) {
        lock.lock()
        bodyCounts[view, default: 0] += 1
        lock.unlock()
    }

    /// Records one synchronous WindowServer query and its elapsed time.
    func recordWindowServerQuery(milliseconds: Double) {
        guard Self.isSummaryEnabled else { return }
        lock.lock()
        windowServerQueries += 1
        windowServerMilliseconds += max(0, milliseconds)
        lock.unlock()
    }

    /// Records one change to a window-level backdrop blur radius.
    func recordBlurChange(radius: Int, windowNumber: Int, reason: String) {
        if Self.isSummaryEnabled {
            lock.lock()
            blurChanges += 1
            lock.unlock()
        }
        DockyLog.write(
            .debug,
            Self.blurCategory,
            "blur radius=\(radius) window=\(windowNumber) reason=\(reason)"
        )
    }

    /// Records one explicit layer/compositing change (for paths that do not
    /// issue a WindowServer query but alter the layer tree).
    func recordLayerChange(_ name: String) {
        if Self.isSummaryEnabled {
            lock.lock()
            layerChanges += 1
            lock.unlock()
        }
        DockyLog.write(.trace, Self.layerCategory, "layer change \(name)")
    }

    /// Emits one summary line and resets the interval counters.
    func sample() {
        guard Self.isSummaryEnabled else { return }

        lock.lock()
        let snapshot = Snapshot(
            bodyCounts: bodyCounts,
            windowServerQueries: windowServerQueries,
            windowServerMilliseconds: windowServerMilliseconds,
            blurChanges: blurChanges,
            layerChanges: layerChanges
        )
        bodyCounts.removeAll(keepingCapacity: true)
        windowServerQueries = 0
        windowServerMilliseconds = 0
        blurChanges = 0
        layerChanges = 0
        lock.unlock()

        let gpu = Self.gpuUtilization()
        let totalBodies = snapshot.bodyCounts.values.reduce(0, +)
        let topBodies = snapshot.bodyCounts
            .sorted { $0.value > $1.value }
            .prefix(5)
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ", ")
        let bodyPart: String
        if Self.bodyCountingAvailable {
            bodyPart = topBodies.isEmpty
                ? "bodies=\(totalBodies) [none]"
                : "bodies=\(totalBodies) [\(topBodies)]"
        } else {
            bodyPart = "bodies=release-not-instrumented"
        }
        let gpuPart: String
        if let gpu {
            gpuPart = "gpu device=\(gpu.device)% renderer=\(gpu.renderer)% tiler=\(gpu.tiler)%"
        } else {
            gpuPart = "gpu unavailable"
        }
        DockyLog.write(
            .debug,
            Self.logCategory,
            "\(gpuPart) \(bodyPart) windowserver=\(snapshot.windowServerQueries) "
                + "queries/\(String(format: "%.2f", snapshot.windowServerMilliseconds))ms "
                + "blurChanges=\(snapshot.blurChanges) layerChanges=\(snapshot.layerChanges)"
        )
    }

    /// Reads the system GPU counters from the first IOAccelerator node.
    /// Returns nil on Macs where the node or its PerformanceStatistics
    /// dictionary is unavailable.
    private static func gpuUtilization() -> (device: Int, renderer: Int, tiler: Int)? {
        guard let matching = IOServiceMatching("IOAccelerator") else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(
            service,
            &properties,
            kCFAllocatorDefault,
            0
        ) == KERN_SUCCESS,
            let dictionary = properties?.takeRetainedValue() as? [String: Any],
            let statistics = dictionary["PerformanceStatistics"] as? [String: Any]
        else { return nil }

        func value(_ key: String) -> Int {
            (statistics[key] as? NSNumber)?.intValue ?? 0
        }
        return (
            value("Device Utilization %"),
            value("Renderer Utilization %"),
            value("Tiler Utilization %")
        )
    }
}
