//
//  DockyLogTests.swift
//  DockyTests
//
//  Covers the leveled logging and timing helpers: level ordering, the
//  isEnabled gate, OSLogType mapping, time() output and SLOW promotion.
//  The seams under test (defaults, writeSink, slowThreshold) are swapped
//  per test via LogEnvironment and restored on deinit.
//

import OSLog
import Testing
@testable import Docky

@Suite("DockyLog", .serialized)
@MainActor
struct DockyLogTests {

    /// Swaps DockyLog's defaults suite, write sink, and slow threshold for
    /// the duration of a test, then restores them on deinit. The suite is
    /// unique per test, so no real `docky.logLevel` value is touched.
    private final class LogEnvironment {
        var captured: [(message: String, category: String, type: OSLogType)] = []

        private let previousDefaults: UserDefaults
        private let previousSink: (String, String, OSLogType) -> Void
        private let previousThreshold: Duration

        init(level: String?, threshold: Duration = .milliseconds(50)) {
            let suite = UserDefaults(suiteName: "DockyTests.\(UUID().uuidString)")!
            if let level {
                suite.set(level, forKey: DockyLog.levelKey)
            }
            previousDefaults = DockyLog.defaults
            previousSink = DockyLog.writeSink
            previousThreshold = DockyLog.slowThreshold
            DockyLog.defaults = suite
            DockyLog.slowThreshold = threshold
            DockyLog.writeSink = { [unowned self] message, category, type in
                captured.append((message, category, type))
            }
        }

        deinit {
            DockyLog.defaults = previousDefaults
            DockyLog.writeSink = previousSink
            DockyLog.slowThreshold = previousThreshold
        }
    }

    @Test("Levels order off < error < info < debug < trace")
    func levelOrdering() {
        #expect(DockyLogLevel.off < .error)
        #expect(DockyLogLevel.error < .info)
        #expect(DockyLogLevel.info < .debug)
        #expect(DockyLogLevel.debug < .trace)
        #expect(!(DockyLogLevel.trace < .off))
    }

    @Test("Default level is info when no preference is set")
    func defaultLevel() {
        let env = LogEnvironment(level: nil)
        #expect(DockyLog.level == .info)
        #expect(DockyLog.isEnabled(.info))
        #expect(!DockyLog.isEnabled(.debug))
        #expect(!DockyLog.isEnabled(.off))
        _ = env
    }

    @Test("write() emits at or below the configured level only")
    func writeGating() {
        let env = LogEnvironment(level: "info")
        DockyLog.write(.error, "cat", "err")
        DockyLog.write(.info, "cat", "inf")
        DockyLog.write(.debug, "cat", "dbg")
        DockyLog.write(.trace, "cat", "trc")
        DockyLog.write(.off, "cat", "never")
        #expect(env.captured.map(\.message) == ["err", "inf"])
        #expect(env.captured.map(\.type) == [.error, .info])
    }

    @Test("time() logs name plus duration and returns the body's value")
    func timeNormalPath() {
        let env = LogEnvironment(level: "trace", threshold: .seconds(3600))
        let result = DockyLog.time("tiles", "rebuildTiles") { 42 }
        #expect(result == 42)
        #expect(env.captured.count == 1)
        #expect(env.captured[0].category == "tiles")
        #expect(env.captured[0].message.hasPrefix("rebuildTiles "))
        #expect(env.captured[0].message.hasSuffix("ms"))
        #expect(env.captured[0].type == .debug)
    }

    @Test("time() promotes sections over the slow threshold to info")
    func timeSlowPath() {
        let env = LogEnvironment(level: "trace", threshold: .zero)
        DockyLog.time("ax", "copy kAXWindowsAttribute") {}
        #expect(env.captured.count == 1)
        #expect(env.captured[0].message.hasPrefix("SLOW copy kAXWindowsAttribute "))
        #expect(env.captured[0].type == .info)
    }

    @Test("time() honors the per-call level gate")
    func timeLevelGate() {
        let env = LogEnvironment(level: "debug", threshold: .seconds(3600))
        DockyLog.time("ax", "noisy", level: .trace) {}
        DockyLog.time("ax", "allowed", level: .debug) {}
        #expect(env.captured.count == 1)
        #expect(env.captured[0].message.hasPrefix("allowed "))
    }

    @Test("time() skips instrumentation entirely at level off but still runs the body")
    func timeLevelOff() {
        let env = LogEnvironment(level: "off")
        var ran = false
        let result = DockyLog.time("workspace", "refresh") { ran = true; return 7 }
        #expect(result == 7)
        #expect(ran)
        #expect(env.captured.isEmpty)
    }

    @Test("Duration.milliseconds converts seconds and attoseconds")
    func millisecondsConversion() {
        #expect(Duration.seconds(2).milliseconds == 2000)
        #expect(Duration.milliseconds(1500).milliseconds == 1500)
        #expect(Duration.microseconds(1500).milliseconds == 1.5)
        #expect(Duration.milliseconds(123).milliseconds == 123)
    }
}
