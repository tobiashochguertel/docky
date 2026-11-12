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

enum DockyLogLevel: String, CaseIterable, Comparable {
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

enum DockyLog {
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

    /// Times `body` and logs `name` with its duration at `level`. Sections
    /// over `slowThreshold` are logged at info regardless of `level`, so
    /// slow work stays visible at the default setting.
    @discardableResult
    static func time<T>(
        _ category: String,
        _ name: @autoclosure () -> String,
        level: DockyLogLevel = .debug,
        _ body: () throws -> T
    ) rethrows -> T {
        guard self.level != .off else { return try body() }
        let start = ContinuousClock.now
        defer {
            let elapsed = start.duration(to: .now)
            let ms = String(format: "%.2f ms", elapsed.milliseconds)
            if elapsed >= slowThreshold {
                write(.info, category, "SLOW \(name()) \(ms)")
            } else {
                write(level, category, "\(name()) \(ms)")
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
