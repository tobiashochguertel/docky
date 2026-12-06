//
//  DockyLog.swift
//  Docky
//
//  Leveled logging and timing for hot paths. Level order: off < error <
//  info < debug < trace. Read live from `docky.logLevel` on every call, so
//  `docky.py debug --log-level <level>` applies without a restart. Build
//  default: info in Debug builds, off in Release. Launch override:
//  `open -a Docky --args -docky.logLevel trace`.
//

import Foundation
import OSLog
import SwiftUI

nonisolated enum DockyLogLevel: String, CaseIterable, Comparable {
    case off, error, info, debug, trace

    static func < (lhs: DockyLogLevel, rhs: DockyLogLevel) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }

    fileprivate var osLogType: OSLogType {
        switch self {
        case .off, .error: .error
        case .info: .info
        case .debug, .trace: .debug
        }
    }
}

// Nonisolated: the logging API is called from AX, folder, and badge reads
// that run on detached tasks, so it must not inherit the module's default
// MainActor isolation.
nonisolated enum DockyLog {
    static let levelKey = "docky.logLevel"

    #if DEBUG
    static let buildDefault: DockyLogLevel = .info
    #else
    static let buildDefault: DockyLogLevel = .off
    #endif

    static var slowThreshold: Duration = .milliseconds(50)

    /// Test seam: where `level` is read from. Tests point this at an
    /// isolated suite instead of mutating the app's real defaults.
    static var defaults: UserDefaults = .standard

    /// Test seam: destination for emitted writes. Tests substitute a
    /// capture buffer and restore it, keeping log output out of the
    /// real debug log file.
    static var writeSink: (String, String, OSLogType) -> Void = {
        DockyDebugService.shared.record($0, category: $1, type: $2)
    }

    static var level: DockyLogLevel {
        defaults.string(forKey: levelKey).flatMap(DockyLogLevel.init(rawValue:)) ?? buildDefault
    }

    static func isEnabled(_ messageLevel: DockyLogLevel) -> Bool {
        messageLevel != .off && messageLevel <= level
    }

    static func write(_ messageLevel: DockyLogLevel, _ category: String, _ message: @autoclosure () -> String) {
        guard isEnabled(messageLevel) else { return }
        writeSink(message(), category, messageLevel.osLogType)
    }

    /// Reports one measurement. Entries at or above `slowThreshold` are
    /// always emitted (as `SLOW`) regardless of the configured level, so a
    /// Release build — whose build default is `off` — still surfaces stalls
    /// in the unified log. Faster entries follow the normal level gate.
    static func timing(
        _ category: String,
        _ name: @autoclosure () -> String,
        _ duration: Duration,
        level: DockyLogLevel = .debug
    ) {
        let ms = String(format: "%.2f ms", duration.milliseconds)
        if duration >= slowThreshold {
            writeSink("SLOW \(name()) \(ms)", category, .info)
        } else if isEnabled(level) {
            writeSink("\(name()) \(ms)", category, level.osLogType)
        }
    }

    /// Times `body` and reports `name` with its duration. Slow sections are
    /// reported even when the level is off; the rest follow `level`.
    @discardableResult
    static func time<T>(
        _ category: String,
        _ name: @autoclosure () -> String,
        level: DockyLogLevel = .debug,
        _ body: () throws -> T
    ) rethrows -> T {
        let start = ContinuousClock.now
        defer {
            let elapsed = start.duration(to: .now)
            let ms = String(format: "%.2f ms", elapsed.milliseconds)
            if elapsed >= slowThreshold {
                writeSink("SLOW \(name()) \(ms)", category, .info)
            } else if isEnabled(level) {
                writeSink("\(name()) \(ms)", category, level.osLogType)
            }
        }
        return try body()
    }
}

extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1_000_000_000_000_000
    }
}

extension View {
    /// Per-body-evaluation view-churn trace. Emits the view type at trace
    /// level — giving re-render rates in deployed builds via
    /// `docky.py debug --log-level trace`, where Apple's `_printChanges()`
    /// is silently inert (it only logs in Xcode-launched processes). When
    /// trace is on under Xcode, `_printChanges()` still adds its
    /// property-change detail on top. Guarded so the steady-state cost is
    /// one defaults read per body evaluation.
    @inline(__always) static func traceChanges() {
        guard DockyLog.isEnabled(.trace) else { return }
        DockyLog.write(.trace, "view", "\(Self.self) body")
        _ = Self._printChanges()
    }
}
