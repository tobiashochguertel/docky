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
//  Recording is diagnostic-only: it is enabled when the log level reaches
//  `debug` (`mise run docky:perf-on`) or when `DOCKY_COMPOSITOR_PROBE=1` is
//  set in the environment. With both off, recording calls return immediately.
//  SwiftUI body counts require the DEBUG-only `traceChanges()` call sites;
//  WindowServer queries, blur changes and the GPU sample are available in
//  Release builds too.
//

import Foundation
import IOKit
import OSLog

nonisolated final class CompositorDiagnostics: @unchecked Sendable {
    static let shared = CompositorDiagnostics()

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
    private var timer: Timer?

    static let envProbeEnabled =
        ProcessInfo.processInfo.environment["DOCKY_COMPOSITOR_PROBE"] == "1"
    #if DEBUG
    private static let bodyCountingAvailable = true
    #else
    private static let bodyCountingAvailable = false
    #endif
    private static let sampleInterval: TimeInterval = 2

    private init() {}

    /// True while a diagnostic log level is active or the explicit probe
    /// environment variable is set.
    static var isRecording: Bool {
        envProbeEnabled || DockyLog.isEnabled(.debug)
    }

    /// Installs the periodic summary timer. Safe to call once from launch.
    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            self?.sample()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Counts one SwiftUI body evaluation. Called from `traceChanges()` only
    /// while diagnostics are recording, so the steady-state cost is one
    /// `isRecording` read per body.
    func recordBody(_ view: String) {
        guard Self.isRecording else { return }
        lock.lock()
        bodyCounts[view, default: 0] += 1
        lock.unlock()
    }

    /// Records one synchronous WindowServer query and its elapsed time.
    func recordWindowServerQuery(milliseconds: Double) {
        guard Self.isRecording else { return }
        lock.lock()
        windowServerQueries += 1
        windowServerMilliseconds += max(0, milliseconds)
        lock.unlock()
    }

    /// Records one change to a window-level backdrop blur radius.
    func recordBlurChange(radius: Int, windowNumber: Int, reason: String) {
        guard Self.isRecording else { return }
        lock.lock()
        blurChanges += 1
        lock.unlock()
        emit("blur radius=\(radius) window=\(windowNumber) reason=\(reason)")
    }

    /// Records one explicit layer/compositing change (for paths that do not
    /// issue a WindowServer query but alter the layer tree).
    func recordLayerChange(_ name: String) {
        guard Self.isRecording else { return }
        lock.lock()
        layerChanges += 1
        lock.unlock()
        emit("layer change \(name)")
    }

    /// Emits one summary line and resets the interval counters.
    func sample() {
        guard Self.isRecording else { return }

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
        emit(
            "\(gpuPart) \(bodyPart) windowserver=\(snapshot.windowServerQueries) "
                + "queries/\(String(format: "%.2f", snapshot.windowServerMilliseconds))ms "
                + "blurChanges=\(snapshot.blurChanges) layerChanges=\(snapshot.layerChanges)"
        )
    }

    private func emit(_ message: String) {
        if DockyLog.isEnabled(.debug) {
            DockyLog.write(.debug, "compositor", message)
        } else if Self.envProbeEnabled {
            // The explicit env probe should not require changing the shared
            // log level; bypass the level gate but use the same sink so the
            // line reaches both the unified log and the debug file.
            DockyLog.writeSink(message, "compositor", .debug)
        }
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
