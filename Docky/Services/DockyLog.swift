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
//  Per-component overrides live in `docky.logPathLevels` as `path=level`
//  entries (`compositor=debug,workspace=off`). A path matches its exact
//  category and all descendants (`compositor` also matches
//  `compositor.gpu`), with the most specific path winning. Set it from
//  Settings → Debug or `docky.py debug --path-level compositor=debug`.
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

/// The permanent logging paths used across Docky. The raw values are the
/// categories passed to `DockyLog` and to OSLog, so they must stay stable and
/// compatible with `docky.logPathLevels` and path-prefix matching.
nonisolated enum DockyLogPath: String, CaseIterable, Sendable {
    case applescript
    case ax
    case badges
    case compositor
    case compositorBlur = "compositor.blur"
    case compositorGPU = "compositor.gpu"
    case compositorHUD = "compositor.hud"
    case compositorLayer = "compositor.layer"
    case discovery
    case displays
    case folders
    case handoff
    case icons
    case magnification
    case media
    case overlays
    case pointer
    case quit
    case registry
    case responsiveness
    case settings
    case signing
    case systemdock
    case tiles
    case tooltip
    case updates
    case view
    case widgets
    case window
    case windowserver
    case workspace
}

/// One timing measurement, independent of whether it was written to the log.
/// A live consumer (the Performance HUD) uses this to show numbers while the
/// log level is `off`.
nonisolated struct DockyMeasurement: Sendable {
    let category: String
    let name: String
    let milliseconds: Double
    let isSlow: Bool
}

// Nonisolated: the logging API is called from AX, folder, and badge reads
// that run on detached tasks, so it must not inherit the module's default
// MainActor isolation.
nonisolated enum DockyLog {
    static let levelKey = "docky.logLevel"
    /// Per-component path overrides, e.g. `compositor=debug,workspace=off`.
    /// A path matches itself and every descendant (`compositor` matches
    /// `compositor.gpu`); the most specific matching path wins. Separators
    /// may be `.` or `/`.
    static let pathLevelsKey = "docky.logPathLevels"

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

    /// Live consumer for every measurement, even when the level suppresses
    /// file and unified output. The Performance HUD installs itself here.
    static var measurementSink: (@Sendable (DockyMeasurement) -> Void)?

    /// One parsed `path=level` rule from `docky.logPathLevels`.
    nonisolated struct PathRule: Equatable, Sendable {
        let path: String
        let level: DockyLogLevel

        var specificity: Int {
            path == "*" ? 0 : path.split(separator: ".").count
        }

        func matches(_ normalizedCategory: String) -> Bool {
            if path == "*" { return true }
            return normalizedCategory == path || normalizedCategory.hasPrefix(path + ".")
        }
    }

    /// Snapshot of the live logging configuration for one log call. Read
    /// once so a call never mixes two levels while a preference changes.
    nonisolated struct Configuration: Sendable {
        let globalLevel: DockyLogLevel
        let pathRules: [PathRule]

        func override(for category: String) -> PathRule? {
            let normalized = DockyLog.normalizePath(category)
            guard !normalized.isEmpty else { return nil }
            var best: PathRule?
            for rule in pathRules where rule.matches(normalized) {
                if let current = best {
                    let better = rule.specificity > current.specificity
                        || (rule.specificity == current.specificity && rule.path.count > current.path.count)
                    if better { best = rule }
                } else {
                    best = rule
                }
            }
            return best
        }

        func level(forCategory category: String) -> DockyLogLevel {
            override(for: category)?.level ?? globalLevel
        }

        func isEnabled(_ messageLevel: DockyLogLevel, category: String) -> Bool {
            messageLevel != .off && messageLevel <= level(forCategory: category)
        }
    }

    static var level: DockyLogLevel {
        defaults.string(forKey: levelKey).flatMap(DockyLogLevel.init(rawValue:)) ?? buildDefault
    }

    static var configuration: Configuration {
        Configuration(
            globalLevel: level,
            pathRules: parsePathRules(defaults.string(forKey: pathLevelsKey))
        )
    }

    static func normalizePath(_ raw: String) -> String {
        raw
            .lowercased()
            .split(whereSeparator: { $0 == "." || $0 == "/" })
            .map(String.init)
            .joined(separator: ".")
    }

    static func parsePathRules(_ raw: String?) -> [PathRule] {
        guard let raw, !raw.isEmpty else { return [] }
        var byPath: [String: DockyLogLevel] = [:]
        var order: [String] = []
        let tokens = raw.split(whereSeparator: {
            $0 == "," || $0 == ";" || $0.isWhitespace || $0.isNewline
        })
        for token in tokens {
            let text = token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let separator = text.firstIndex(where: { $0 == "=" || $0 == ":" }) else {
                continue
            }
            let rawPath = String(text[..<separator]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawLevel = String(text[text.index(after: separator)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let path: String
            if rawPath == "*" {
                path = "*"
            } else {
                path = normalizePath(rawPath)
            }
            guard !path.isEmpty, let level = DockyLogLevel(rawValue: rawLevel) else {
                continue
            }
            if byPath[path] == nil {
                order.append(path)
            }
            byPath[path] = level
        }
        return order.compactMap { path in
            byPath[path].map { PathRule(path: path, level: $0) }
        }
    }

    static func isEnabled(_ messageLevel: DockyLogLevel, category: String? = nil) -> Bool {
        let snapshot = configuration
        guard let category else {
            return messageLevel != .off && messageLevel <= snapshot.globalLevel
        }
        return snapshot.isEnabled(messageLevel, category: category)
    }

    static func isEnabled(_ messageLevel: DockyLogLevel, category: DockyLogPath) -> Bool {
        isEnabled(messageLevel, category: category.rawValue)
    }

    static func write(_ messageLevel: DockyLogLevel, _ category: String, _ message: @autoclosure () -> String) {
        let snapshot = configuration
        guard snapshot.isEnabled(messageLevel, category: category) else { return }
        writeSink(message(), category, messageLevel.osLogType)
    }

    static func write(_ messageLevel: DockyLogLevel, _ category: DockyLogPath, _ message: @autoclosure () -> String) {
        write(messageLevel, category.rawValue, message())
    }

    /// Reports one measurement. Entries at or above `slowThreshold` are
    /// always emitted (as `SLOW`) regardless of the configured level, so a
    /// Release build — whose build default is `off` — still surfaces stalls
    /// in the unified log. Faster entries follow the normal level gate.
    ///
    /// `slowAfter` raises the threshold for one entry. Use it for spans that
    /// legitimately wait on a shared gate: those durations overlap with other
    /// work and do not mean the caller stalled.
    static func timing(
        _ category: DockyLogPath,
        _ name: @autoclosure () -> String,
        _ duration: Duration,
        level: DockyLogLevel = .debug,
        slowAfter: Duration? = nil
    ) {
        timing(category.rawValue, name(), duration, level: level, slowAfter: slowAfter)
    }

    static func timing(
        _ category: String,
        _ name: @autoclosure () -> String,
        _ duration: Duration,
        level: DockyLogLevel = .debug,
        slowAfter: Duration? = nil
    ) {
        let snapshot = configuration
        let pathRule = snapshot.override(for: category)
        let effectiveLevel = pathRule?.level ?? snapshot.globalLevel
        let label = name()
        let ms = String(format: "%.2f ms", duration.milliseconds)
        let isSlow = duration >= (slowAfter ?? slowThreshold)
        measurementSink?(
            DockyMeasurement(
                category: category,
                name: label,
                milliseconds: duration.milliseconds,
                isSlow: isSlow
            )
        )
        if isSlow {
            // Slow entries bypass the *global* level so stalls surface in
            // Release builds. An explicit path override still controls its
            // component, including letting `path=off` silence it.
            let allowed = pathRule.map { $0.level >= .info } ?? true
            if allowed {
                writeSink("SLOW \(label) \(ms)", category, .info)
            }
        } else if level != .off, level <= effectiveLevel {
            writeSink("\(label) \(ms)", category, level.osLogType)
        }
    }

    /// Times `body` and reports `name` with its duration. Slow sections are
    /// reported even when the level is off; the rest follow `level` and any
    /// matching path override.
    @discardableResult
    static func time<T>(
        _ category: DockyLogPath,
        _ name: @autoclosure () -> String,
        level: DockyLogLevel = .debug,
        _ body: () throws -> T
    ) rethrows -> T {
        try time(category.rawValue, name(), level: level, body)
    }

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
            let snapshot = configuration
            let pathRule = snapshot.override(for: category)
            let effectiveLevel = pathRule?.level ?? snapshot.globalLevel
            let label = name()
            let ms = String(format: "%.2f ms", elapsed.milliseconds)
            let isSlow = elapsed >= slowThreshold
            measurementSink?(
                DockyMeasurement(
                    category: category,
                    name: label,
                    milliseconds: elapsed.milliseconds,
                    isSlow: isSlow
                )
            )
            if isSlow {
                let allowed = pathRule.map { $0.level >= .info } ?? true
                if allowed {
                    writeSink("SLOW \(label) \(ms)", category, .info)
                }
            } else if level != .off, level <= effectiveLevel {
                writeSink("\(label) \(ms)", category, level.osLogType)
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
    ///
    /// At debug level in Debug builds the evaluation is also counted by
    /// `CompositorDiagnostics`, whose two-second summary pairs body churn
    /// with WindowServer queries, backdrop-blur changes and GPU utilization.
    /// Release builds count WindowServer queries and blur changes only.
    @inline(__always) static func traceChanges() {
        let snapshot = DockyLog.configuration
        if snapshot.isEnabled(.debug, category: CompositorDiagnostics.logCategory.rawValue) {
            CompositorDiagnostics.shared.recordBody("\(Self.self)")
        }
        guard snapshot.isEnabled(.trace, category: DockyLogPath.view.rawValue) else { return }
        DockyLog.write(.trace, DockyLogPath.view, "\(Self.self) body")
        _ = Self._printChanges()
    }
}
