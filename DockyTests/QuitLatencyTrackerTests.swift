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

    private final class LogEnvironment {
        var captured: [(message: String, category: String, type: OSLogType)] = []

        private let previousDefaults: UserDefaults
        private let previousSink: (String, String, OSLogType) -> Void

        init(level: String) {
            let suite = UserDefaults(suiteName: "DockyTests.\(UUID().uuidString)")!
            suite.set(level, forKey: DockyLog.levelKey)
            previousDefaults = DockyLog.defaults
            previousSink = DockyLog.writeSink
            DockyLog.defaults = suite
            DockyLog.writeSink = { [unowned self] message, category, type in
                captured.append((message, category, type))
            }
        }

        deinit {
            DockyLog.defaults = previousDefaults
            DockyLog.writeSink = previousSink
        }
    }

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
}
