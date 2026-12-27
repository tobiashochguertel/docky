//
//  HandoffActivityService.swift
//  Docky
//
//  Represents a nearby iPhone/iPad Handoff activity as a dock tile, matching
//  the system Dock's "Continue on this Mac" app icon. Remote Handoff
//  activities are advertised through Continuity/ContextKit, which exposes no
//  public observation API to third-party apps; the service therefore models
//  the activity lifecycle behind a provider/signal seam and ships a debug
//  fixture for probes. A real system source can be plugged into `ingest` and
//  `clear` without changing the tile/policy code.
//

import AppKit
import Combine

enum HandoffDeviceKind: String, Equatable, Sendable {
    case iPhone
    case iPad
    case mac
    case other

    var symbolName: String {
        switch self {
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .mac: "laptopcomputer"
        case .other: "dot.radiowaves.left.and.right"
        }
    }

    var displayName: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        case .other: "Device"
        }
    }
}

/// One advertisement pushed by a Handoff source.
struct HandoffActivitySignal: Equatable, Sendable {
    let id: String
    let bundleIdentifier: String?
    let appName: String
    let deviceName: String
    let deviceKind: HandoffDeviceKind

    init(
        id: String,
        bundleIdentifier: String?,
        appName: String,
        deviceName: String,
        deviceKind: HandoffDeviceKind
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.deviceName = deviceName
        self.deviceKind = deviceKind
    }
}

/// Active Handoff tile state.
struct HandoffActivity: Equatable, Identifiable, Sendable {
    let id: String
    let bundleIdentifier: String?
    let appName: String
    let deviceName: String
    let deviceKind: HandoffDeviceKind
    let lastSeen: Date

    var tileID: String { "handoff:\(id)" }
    var displayName: String {
        appName.isEmpty ? deviceName : appName
    }
    var accessibilityLabel: String {
        "Continue \(appName) from \(deviceName)"
    }

    init(signal: HandoffActivitySignal, lastSeen: Date) {
        self.id = signal.id
        self.bundleIdentifier = signal.bundleIdentifier
        self.appName = signal.appName
        self.deviceName = signal.deviceName
        self.deviceKind = signal.deviceKind
        self.lastSeen = lastSeen
    }

    func refreshed(at date: Date) -> HandoffActivity {
        HandoffActivity(signal: signal, lastSeen: date)
    }

    var signal: HandoffActivitySignal {
        HandoffActivitySignal(
            id: id,
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            deviceName: deviceName,
            deviceKind: deviceKind
        )
    }
}

/// Pure Handoff activity lifecycle: dedupe by id, stable ordering, idle
/// expiry. No timers or AX so tests drive a fake clock.
struct HandoffActivityPolicy: Equatable {
    var idleTimeout: TimeInterval = 30
    private(set) var activities: [HandoffActivity] = []

    /// Records an advertisement. Re-recording the same id refreshes its
    /// `lastSeen` without duplicating the tile. Returns whether the visible
    /// activity list changed (new id or changed metadata/expiry state).
    @discardableResult
    mutating func record(_ signal: HandoffActivitySignal, now: Date) -> Bool {
        let before = activities
        var updated = activities.filter { $0.id != signal.id }
        updated.append(HandoffActivity(signal: signal, lastSeen: now))
        activities = updated.sorted(by: Self.byStableOrder)
        return activities != before
    }

    /// Drops activities whose last advertisement is older than the idle
    /// timeout. Returns whether anything was removed.
    @discardableResult
    mutating func expire(now: Date) -> Bool {
        let before = activities
        activities = activities.filter { now.timeIntervalSince($0.lastSeen) <= idleTimeout }
        return activities != before
    }

    @discardableResult
    mutating func clear(id: String) -> Bool {
        let before = activities
        activities.removeAll { $0.id == id }
        return activities != before
    }

    mutating func clearAll() {
        activities = []
    }

    private static func byStableOrder(_ lhs: HandoffActivity, _ rhs: HandoffActivity) -> Bool {
        let lhsDevice = lhs.deviceName.lowercased()
        let rhsDevice = rhs.deviceName.lowercased()
        if lhsDevice != rhsDevice { return lhsDevice < rhsDevice }
        let lhsApp = lhs.appName.lowercased()
        let rhsApp = rhs.appName.lowercased()
        if lhsApp != rhsApp { return lhsApp < rhsApp }
        return lhs.id < rhs.id
    }
}

@MainActor
final class HandoffActivityService: ObservableObject {
    static let shared = HandoffActivityService()

    /// Current handoff tiles, ordered for stable placement.
    @Published private(set) var activities: [HandoffActivity] = []

    private var policy = HandoffActivityPolicy()
    private var expiryTimer: Timer?
    private var now: () -> Date = { Date() }
    private let fixtureDefaultsKey = "docky.handoffFixture"
    private let fixtureEnvironmentKey = "DOCKY_HANDOFF_FIXTURE"

    private init() {}

    func start() {
        guard expiryTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.expireNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer

        if isFixtureEnabled {
            ingest(Self.fixtureSignal)
            DockyLog.write(.info, "handoff", "debug fixture active: \(Self.fixtureSignal.id)")
        } else {
            DockyLog.write(
                .info,
                "handoff",
                "no system Handoff source configured; waiting for a provider signal"
            )
        }
    }

    func stop() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }

    var isFixtureEnabled: Bool {
        ProcessInfo.processInfo.environment[fixtureEnvironmentKey] == "1"
            || UserDefaults.standard.bool(forKey: fixtureDefaultsKey)
    }

    static let fixtureSignal = HandoffActivitySignal(
        id: "fixture-iphone-safari",
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        deviceName: "Tobias's iPhone",
        deviceKind: .iPhone
    )

    /// Entry point for a Handoff source (and tests/probes).
    func ingest(_ signal: HandoffActivitySignal, now date: Date? = nil) {
        let timestamp = date ?? now()
        guard policy.record(signal, now: timestamp) else { return }
        publish()
    }

    func clear(id: String) {
        guard policy.clear(id: id) else { return }
        publish()
    }

    func expireNow(now date: Date? = nil) {
        guard policy.expire(now: date ?? now()) else { return }
        publish()
    }

    /// Debug/probe hook to inject an activity without a source.
    func ingestForDebug(_ signal: HandoffActivitySignal) {
        ingest(signal)
    }

    func activity(forTileID tileID: String) -> HandoffActivity? {
        activities.first { $0.tileID == tileID }
    }

    /// Opens/continues the app owning a Handoff tile. Returns false when the
    /// activity is unknown or its app is not installed; callers leave the
    /// tile in place so the next advertisement can retry.
    @discardableResult
    func open(tileID: String) -> Bool {
        guard let activity = activity(forTileID: tileID) else { return false }
        return open(activity: activity)
    }

    @discardableResult
    func open(activity: HandoffActivity) -> Bool {
        guard let bundleIdentifier = activity.bundleIdentifier,
              !bundleIdentifier.isEmpty else {
            DockyLog.write(.info, "handoff", "activity \(activity.id) has no bundle identifier; cannot continue")
            return false
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            running.unhide()
            running.activateTransferringFrontmost(options: [.activateAllWindows])
            DockyLog.write(.info, "handoff", "continue \(activity.id) via running \(bundleIdentifier)")
            return true
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            DockyLog.write(.info, "handoff", "app \(bundleIdentifier) not installed; ignoring activity \(activity.id)")
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration, completionHandler: nil)
        DockyLog.write(.info, "handoff", "continue \(activity.id) by launching \(bundleIdentifier)")
        return true
    }

    private func publish() {
        activities = policy.activities
    }
}
