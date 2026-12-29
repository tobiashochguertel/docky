//
//  LogEnvironment.swift
//  DockyTests
//
//  Shared test fixture: swaps DockyLog's defaults suite and write sink for
//  the duration of a test, then restores them on deinit. The suite is
//  unique per instance, so no real `docky.logLevel` value is touched.
//

import OSLog
@testable import Docky

@MainActor
final class LogEnvironment {
    var captured: [(message: String, category: String, type: OSLogType)] = []

    private let previousDefaults: UserDefaults
    private let previousSink: (String, String, OSLogType) -> Void
    private let previousThreshold: Duration

    init(level: String?, pathLevels: String? = nil, threshold: Duration = .milliseconds(50)) {
        let suite = UserDefaults(suiteName: "DockyTests.\(UUID().uuidString)")!
        if let level {
            suite.set(level, forKey: DockyLog.levelKey)
        }
        if let pathLevels {
            suite.set(pathLevels, forKey: DockyLog.pathLevelsKey)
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
