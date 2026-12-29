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

    @Test("Slow sections reach the sink even at level off")
    func timeSlowAtOff() {
        let env = LogEnvironment(level: "off", threshold: .zero)
        DockyLog.time("workspace", "refresh") {}
        #expect(env.captured.count == 1)
        #expect(env.captured[0].message.hasPrefix("SLOW refresh "))
        #expect(env.captured[0].type == .info)
    }

    @Test("timing() reports slow measurements and gates fast ones")
    func timingReportsSlowOnly() {
        let env = LogEnvironment(level: "off", threshold: .milliseconds(50))
        DockyLog.timing("icons", "row", .milliseconds(10))
        DockyLog.timing("icons", "row", .milliseconds(120))
        #expect(env.captured.count == 1)
        #expect(env.captured[0].message.hasPrefix("SLOW row "))
        #expect(env.captured[0].type == .info)
    }

    @Test("Path rules parse comma, whitespace and slash forms and ignore invalid entries")
    func pathRuleParsing() {
        let rules = DockyLog.parsePathRules(
            "compositor=debug, workspace/trace:info; bad icons=nope *=error"
        )
        #expect(rules == [
            DockyLog.PathRule(path: "compositor", level: .debug),
            DockyLog.PathRule(path: "workspace.trace", level: .info),
            DockyLog.PathRule(path: "*", level: .error),
        ])
        #expect(DockyLog.parsePathRules(nil).isEmpty)
        #expect(DockyLog.parsePathRules("   ").isEmpty)
    }

    @Test("Path levels enable or disable components independently of the global level")
    func pathLevelResolution() {
        let env = LogEnvironment(
            level: "off",
            pathLevels: "compositor=debug, compositor.gpu=trace, windowserver=error"
        )
        #expect(DockyLog.isEnabled(.debug, category: "compositor"))
        #expect(DockyLog.isEnabled(.debug, category: "compositor.blur"))
        #expect(!DockyLog.isEnabled(.trace, category: "compositor"))
        #expect(DockyLog.isEnabled(.trace, category: "compositor.gpu"))
        #expect(!DockyLog.isEnabled(.info, category: "windowserver"))
        #expect(DockyLog.isEnabled(.error, category: "windowserver"))
        #expect(!DockyLog.isEnabled(.info, category: "workspace"))
        _ = env
    }

    @Test("write() applies the category path gate")
    func pathWriteGating() {
        let env = LogEnvironment(level: "off", pathLevels: "compositor=debug, workspace=off")
        DockyLog.write(.debug, "compositor", "comp")
        DockyLog.write(.debug, "compositor.gpu", "gpu")
        DockyLog.write(.debug, "workspace", "ws")
        DockyLog.write(.debug, "icons", "icons")
        #expect(env.captured.map(\.message) == ["comp", "gpu"])
    }

    @Test("Path overrides control slow entries too when explicitly configured")
    func pathSlowOverride() {
        let env = LogEnvironment(
            level: "off",
            pathLevels: "workspace=off, compositor=debug",
            threshold: .milliseconds(50)
        )
        DockyLog.timing("workspace", "slow", .milliseconds(120))
        DockyLog.timing("icons", "slow", .milliseconds(120))
        DockyLog.timing("compositor.blur", "fast", .milliseconds(1))
        #expect(env.captured.map(\.message).first?.hasPrefix("SLOW slow ") == true)
        #expect(env.captured.count == 2)
        #expect(env.captured.last?.message.hasPrefix("fast ") == true)
    }

    @Test("Compositor measurements follow the compositor path configuration")
    func compositorPathLogging() {
        let env = LogEnvironment(level: "off", pathLevels: "compositor=debug")
        CompositorDiagnostics.shared.sample()
        CompositorDiagnostics.shared.recordBlurChange(radius: 0, windowNumber: 1, reason: "test")
        #expect(env.captured.contains { $0.category == "compositor.gpu" && $0.message.contains("gpu") })
        #expect(env.captured.contains { $0.category == "compositor.blur" && $0.message.contains("radius=0") })
    }

    @Test("Typed log paths stay normalized and unique")
    func typedPathValues() {
        #expect(DockyLogPath.compositor.rawValue == "compositor")
        #expect(DockyLogPath.compositorBlur.rawValue == "compositor.blur")
        #expect(DockyLogPath.compositorGPU.rawValue == "compositor.gpu")
        #expect(DockyLogPath.compositorHUD.rawValue == "compositor.hud")
        #expect(DockyLogPath.compositorLayer.rawValue == "compositor.layer")
        #expect(Set(DockyLogPath.allCases.map(\.rawValue)).count == DockyLogPath.allCases.count)
        #expect(DockyLogPath.allCases.allSatisfy {
            DockyLog.normalizePath($0.rawValue) == $0.rawValue
        })
    }

    @Test("Typed paths use the same gate and report string categories")
    func typedPathOverloads() {
        let env = LogEnvironment(
            level: "off",
            pathLevels: "compositor=debug, workspace=off",
            threshold: .milliseconds(50)
        )
        #expect(DockyLog.isEnabled(.debug, category: .compositorGPU))
        #expect(!DockyLog.isEnabled(.debug, category: .workspace))
        DockyLog.write(.debug, .compositorGPU, "gpu")
        DockyLog.write(.debug, .workspace, "ws")
        DockyLog.timing(.compositorBlur, "fast", .milliseconds(1))
        let result = DockyLog.time(.workspace, "refresh") { 7 }
        #expect(result == 7)
        #expect(env.captured.map(\.category) == ["compositor.gpu", "compositor.blur"])
        #expect(env.captured.first?.message == "gpu")
        #expect(env.captured.last?.message.hasPrefix("fast ") == true)
    }

    @Test("Duration.milliseconds converts seconds and attoseconds")
    func millisecondsConversion() {
        #expect(Duration.seconds(2).milliseconds == 2000)
        #expect(Duration.milliseconds(1500).milliseconds == 1500)
        #expect(Duration.microseconds(1500).milliseconds == 1.5)
        #expect(Duration.milliseconds(123).milliseconds == 123)
    }
}
