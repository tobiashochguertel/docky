//
//  QuitLatencyTrackerTests.swift
//  DockyTests
//
//  Covers the quit-request → running-dot-clear latency measurement:
//  message content, entry consumption, unknown bundle IDs, and the
//  log-level gate. The tracker's clock is a fake Instant source.
//

import OSLog
import Testing
@testable import Docky

@Suite("QuitLatencyTracker", .serialized)
@MainActor
struct QuitLatencyTrackerTests {

    @Test("Departure after a request logs elapsed ms at info")
    func reportsLatency() {
        let env = LogEnvironment(level: "info")
        let start = ContinuousClock.now
        var instant = start
        var tracker = QuitLatencyTracker(now: { instant })

        tracker.recordRequest("com.example.app")
        instant = start.advanced(by: .milliseconds(123))
        tracker.reportDeparted(["com.example.app"])

        #expect(env.captured.count == 1)
        #expect(env.captured[0].category == "quit")
        #expect(env.captured[0].type == .info)
        #expect(env.captured[0].message.contains("com.example.app"))
        #expect(env.captured[0].message.contains("123.0 ms"))
    }

    @Test("A reported request is consumed, not reported twice")
    func consumesEntries() {
        let env = LogEnvironment(level: "info")
        let start = ContinuousClock.now
        var instant = start
        var tracker = QuitLatencyTracker(now: { instant })

        tracker.recordRequest("com.example.app")
        instant = start.advanced(by: .milliseconds(10))
        tracker.reportDeparted(["com.example.app"])
        tracker.reportDeparted(["com.example.app"])

        #expect(env.captured.count == 1)
    }

    @Test("Departures without a recorded request are ignored")
    func ignoresUnknown() {
        let env = LogEnvironment(level: "info")
        var tracker = QuitLatencyTracker(now: { ContinuousClock.now })

        tracker.reportDeparted(["com.example.never-requested"])

        #expect(env.captured.isEmpty)
    }

    @Test("Each pending request is matched to its own departure")
    func matchesBundleIDs() {
        let env = LogEnvironment(level: "info")
        let start = ContinuousClock.now
        var instant = start
        var tracker = QuitLatencyTracker(now: { instant })

        tracker.recordRequest("com.example.one")
        tracker.recordRequest("com.example.two")
        instant = start.advanced(by: .milliseconds(50))
        tracker.reportDeparted(["com.example.two"])

        #expect(env.captured.count == 1)
        #expect(env.captured[0].message.contains("com.example.two"))
    }

    @Test("Latency report is suppressed below info level")
    func respectsLogLevel() {
        let env = LogEnvironment(level: "error")
        var instant = ContinuousClock.now
        var tracker = QuitLatencyTracker(now: { instant })

        tracker.recordRequest("com.example.app")
        instant = instant.advanced(by: .milliseconds(200))
        tracker.reportDeparted(["com.example.app"])

        #expect(env.captured.isEmpty)
    }

    @Test("Samples record the outcome and flag over-budget departures")
    func outcomeAndBudget() {
        let env = LogEnvironment(level: "info")
        let start = ContinuousClock.now
        var instant = start
        var tracker = QuitLatencyTracker(now: { instant })

        tracker.recordRequest("com.example.forced", outcome: .forced)
        tracker.recordRequest("com.example.background", outcome: .background)
        instant = start.advanced(by: .milliseconds(750))
        let samples = tracker.reportDeparted(["com.example.forced", "com.example.background"])
        let byID = Dictionary(uniqueKeysWithValues: samples.map { ($0.bundleIdentifier, $0) })
        #expect(byID["com.example.forced"]?.outcome == .forced)
        #expect(byID["com.example.forced"]?.overBudget == true)
        #expect(byID["com.example.background"]?.outcome == .background)
        #expect(byID["com.example.background"]?.overBudget == true)
        #expect(env.captured.count == 2)
        #expect(env.captured.allSatisfy { $0.message.contains("SLOW budget=500ms") })
    }

    @Test("Departures inside the budget are not flagged")
    func insideBudget() {
        let env = LogEnvironment(level: "info")
        let start = ContinuousClock.now
        var instant = start
        var tracker = QuitLatencyTracker(now: { instant })

        tracker.recordRequest("com.example.app")
        instant = start.advanced(by: .milliseconds(120))
        let samples = tracker.reportDeparted(["com.example.app"])
        #expect(samples.first?.overBudget == false)
        #expect(env.captured.first?.message.contains("outcome=polite") == true)
        #expect(env.captured.first?.message.contains("SLOW") == false)
    }
}
