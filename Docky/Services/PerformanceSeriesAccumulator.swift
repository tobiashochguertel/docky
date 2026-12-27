//
//  PerformanceSeriesAccumulator.swift
//  Docky
//
//  Always-on, bounded series accumulation for high-frequency per-frame work
//  while an area is not recording full reports. O(1)-amortized append with a
//  capped ring keeps a 120 Hz stream for 10 s inside a small window and
//  prevents per-frame work from evicting Settings measurements.
//

import Foundation

@MainActor
final class PerformanceSeriesAccumulator {
    static let shared = PerformanceSeriesAccumulator()

    struct Key: Hashable {
        let area: PerformanceArea
        let name: String
    }

    /// Configured sample window per series (20 s at 120 Hz). Old samples are
    /// dropped beyond this cap so memory stays bounded.
    var maximumSamples: Int = 2_400

    private var buffers: [Key: [Double]] = [:]

    init(maximumSamples: Int = 2_400) {
        self.maximumSamples = maximumSamples
    }

    func record(area: PerformanceArea, name: String, milliseconds: Double) {
        guard milliseconds.isFinite else { return }
        let key = Key(area: area, name: name)
        guard maximumSamples > 0 else { return }
        var samples = buffers[key] ?? []
        samples.append(milliseconds)
        if samples.count > maximumSamples {
            samples.removeFirst(samples.count - maximumSamples)
        }
        buffers[key] = samples
    }

    func series(area: PerformanceArea, name: String) -> PerformanceSeries? {
        guard let samples = buffers[Key(area: area, name: name)] else { return nil }
        return PerformanceSeries.compute(samples: samples)
    }

    func sampleCount(area: PerformanceArea, name: String) -> Int {
        buffers[Key(area: area, name: name)]?.count ?? 0
    }

    func reset(area: PerformanceArea? = nil) {
        guard let area else {
            buffers.removeAll()
            return
        }
        buffers = buffers.filter { $0.key.area != area }
    }
}
