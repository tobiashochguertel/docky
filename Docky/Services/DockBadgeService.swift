//
//  DockBadgeService.swift
//  Docky
//
//  Reads notification badges (the red number on Mail, Messages, etc.) for
//  running apps and republishes them keyed by bundle identifier so tiles can
//  draw their own badge.
//
//  Primary source: LaunchServices application information (`StatusLabel`),
//  the same data `lsappinfo` exposes. It survives a Dock restart, unlike the
//  Dock's accessibility tree: Docky restarts the Dock to hide it, and the new
//  Dock shows no badge until each app sets it again (upstream #97 / 9b792ba).
//
//  Fallback: the Dock's accessibility tree, used only on macOS builds where
//  the LaunchServices symbols cannot be resolved. That path needs
//  Accessibility permission and loses badges after a Dock restart, which is
//  why it is no longer the primary source.
//

import AppKit
import ApplicationServices
import Combine

@MainActor
final class DockBadgeService: ObservableObject {
    static let shared = DockBadgeService()

    /// Badge text per bundle identifier, e.g. ["com.apple.mail": "5"].
    /// Apps with no badge are absent from the map.
    @Published private(set) var badgesByBundleID: [String: String] = [:]

    /// Nothing notifies us of badge changes, so we poll. Each LaunchServices
    /// read is one lookup per running app; the read runs off the main thread
    /// (see `refresh()`).
    private let pollInterval: TimeInterval = 2

    private var timer: Timer?
    /// Non-nil while a read is in flight, so a timer tick cannot start a
    /// second, overlapping read.
    private var readTask: Task<Void, Never>?
    /// Bumped by `stop()` so a cancelled read cannot publish into a later
    /// `start()` generation.
    private var readGeneration: UInt64 = 0
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func badge(forBundleIdentifier bundleIdentifier: String) -> String? {
        if let exact = badgesByBundleID[bundleIdentifier] {
            return exact
        }
        // Bundle ids are case-insensitive in practice (some apps ship a
        // different capitalization than the Dock reports); fall back to a
        // case-insensitive match so a variant never silently loses its badge.
        let lowered = bundleIdentifier.lowercased()
        return badgesByBundleID.first { $0.key.lowercased() == lowered }?.value
    }

    func start() {
        guard timer == nil else { return }
        if !LaunchServicesPrivate.isAvailable {
            DockyLog.write(.info, "badges", "LaunchServices SPI unavailable; using the Dock accessibility fallback")
        }
        refresh()
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        installWorkspaceObserversIfNeeded()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        readGeneration &+= 1
        readTask?.cancel()
        readTask = nil
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    /// Public immediate refresh for probes/tests and Dock restarts.
    func refreshNow() {
        refresh()
    }

    /// Focus switches are the usual moment an app sets or clears its badge
    /// (opening WhatsApp/Signal marks the conversation read). Also refresh
    /// when the system Dock restarts so a recreated Dock cannot leave a stale
    /// map around.
    private func installWorkspaceObserversIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            observers.append(token)
        }
    }

    // MARK: - Polling

    private func refresh() {
        guard readTask == nil else {
            DockyLog.write(.trace, "badges", "poll skipped: previous read still running")
            return
        }

        readGeneration &+= 1
        let generation = readGeneration
        let source = LaunchServicesPrivate.isAvailable ? "launchservices" : "accessibility"
        let targets = WorkspaceService.shared.runningApps
            .filter { $0.processKind == .regular }
            .map {
                ReadTarget(
                    bundleIdentifier: $0.bundleIdentifier,
                    processIdentifier: $0.processIdentifier
                )
            }

        readTask = Task { [weak self] in
            let badges = await Task.detached(priority: .utility) {
                assert(!Thread.isMainThread, "badge read must run off the main thread")
                // Both sources are synchronous IPC (LaunchServices XPC round
                // trips, or Dock AX copies), so the whole read stays off the
                // main thread; only the published map returns to it.
                return DockyLog.time("badges", "read source=\(source) apps=\(targets.count)") {
                    Self.readBadgeMap(targets: targets)
                }
            }.value

            guard let self, !Task.isCancelled, generation == self.readGeneration else { return }
            self.readTask = nil
            if self.badgesByBundleID != badges {
                self.badgesByBundleID = badges
            }
            if DockyLog.isEnabled(.trace, category: "badges") {
                let summary = badges
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key)=\($0.value)" }
                    .joined(separator: ", ")
                DockyLog.write(.trace, "badges", "poll source=\(source) count=\(badges.count) [\(summary)]")
            }
        }
    }

    /// Reads the badge map without touching main-actor state. Called from the
    /// detached task in `refresh()`; `internal` so integration probes and
    /// tests can exercise the real data path.
    /// A running app the badge read should query. Built on the main actor
    /// from the workspace snapshot so the 2 s poll never pays for another
    /// `NSWorkspace.runningApplications` scan off-main.
    nonisolated struct ReadTarget: Sendable {
        let bundleIdentifier: String
        let processIdentifier: pid_t
    }

    nonisolated static func readBadgeMap() -> [String: String] {
        let targets = NSWorkspace.shared.runningApplications.compactMap { app -> ReadTarget? in
            guard app.activationPolicy == .regular,
                  let bundleIdentifier = app.bundleIdentifier else { return nil }
            return ReadTarget(bundleIdentifier: bundleIdentifier, processIdentifier: app.processIdentifier)
        }
        return readBadgeMap(targets: targets)
    }

    nonisolated static func readBadgeMap(targets: [ReadTarget]) -> [String: String] {
        let accessibility = AXIsProcessTrusted()
            ? DockyLog.time("badges", "read accessibility", level: .trace) {
                readBadgesViaAccessibility()
            }
            : [:]
        if let functions = LaunchServicesPrivate.functions {
            let launchServices = DockyLog.time("badges", "read launchservices", level: .trace) {
                readBadgesViaLaunchServices(functions, targets: targets)
            }
            return mergeBadgeMaps(primary: launchServices, fallback: accessibility)
        }
        return normalizeBadgeMap(accessibility)
    }

    /// Merges the primary (LaunchServices) map with a secondary (Dock AX)
    /// map. Primary wins when both know a bundle; the fallback fills apps the
    /// primary missed (WhatsApp/Signal in the reported badge loss). Keys are
    /// matched case-insensitively, values trimmed, empty values dropped.
    nonisolated static func mergeBadgeMaps(
        primary: [String: String],
        fallback: [String: String]
    ) -> [String: String] {
        var result = normalizeBadgeMap(primary)
        var seen = Set(result.keys.map { $0.lowercased() })
        for (bundleID, rawValue) in fallback {
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lowered = bundleID.lowercased()
            guard !seen.contains(lowered) else { continue }
            result[bundleID] = trimmed
            seen.insert(lowered)
        }
        return result
    }

    /// Canonicalizes one source map: trims values, drops empty entries and
    /// collapses case-only duplicate bundle keys (first wins).
    nonisolated static func normalizeBadgeMap(_ map: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        var seen = Set<String>()
        for (bundleID, rawValue) in map.sorted(by: { $0.key < $1.key }) {
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let lowered = bundleID.lowercased()
            guard !seen.contains(lowered) else { continue }
            result[bundleID] = trimmed
            seen.insert(lowered)
        }
        return result
    }

    // MARK: - LaunchServices

    nonisolated private static func readBadgesViaLaunchServices(
        _ functions: LaunchServicesPrivate.Functions,
        targets: [ReadTarget]
    ) -> [String: String] {
        var badges: [String: String] = [:]
        for app in targets {
            guard let badge = badgeLabel(forProcessIdentifier: app.processIdentifier, functions: functions)
            else { continue }
            badges[app.bundleIdentifier] = badge
        }
        return badges
    }

    /// The badge string the app set (e.g. "5", "•"). Empty / whitespace
    /// means no badge.
    nonisolated private static func badgeLabel(
        forProcessIdentifier pid: pid_t,
        functions: LaunchServicesPrivate.Functions
    ) -> String? {
        guard
            let asn = functions.asnCreateWithPid(nil, pid)?.takeRetainedValue(),
            let payload = functions.copyApplicationInformationItem(
                LaunchServicesPrivate.defaultSessionID,
                asn,
                "StatusLabel" as CFString
            )?.takeRetainedValue()
        else { return nil }
        return dockBadgeLabel(fromStatusLabelPayload: payload)
    }

    // MARK: - Accessibility fallback

    nonisolated private static func readBadgesViaAccessibility() -> [String: String] {
        guard AXIsProcessTrusted(), let dock = dockApplicationElement() else { return [:] }

        var badges: [String: String] = [:]
        for item in dockItems(in: dock) {
            guard let badge = trimmedBadge(from: item),
                  let bundleID = bundleIdentifier(for: item)
            else { continue }
            badges[bundleID] = badge
        }
        return badges
    }

    nonisolated private static func dockApplicationElement() -> AXUIElement? {
        guard let dock = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock")
            .first else { return nil }
        return AXUIElementCreateApplication(dock.processIdentifier)
    }

    /// The dock's items live inside its first `AXList` child. Returns that
    /// list's children (the individual app / folder / minimized-window items).
    nonisolated private static func dockItems(in dock: AXUIElement) -> [AXUIElement] {
        for child in children(of: dock) where role(of: child) == (kAXListRole as String) {
            return children(of: child)
        }
        return []
    }

    /// The fallback rebuilds the `Bundle` per item per poll. It only runs when
    /// the LaunchServices symbols are missing, so the cost is not on the
    /// normal path; keeping it stateless keeps the detached read thread-safe.
    nonisolated private static func bundleIdentifier(for item: AXUIElement) -> String? {
        guard let url = copyAttribute(item, kAXURLAttribute) as? URL else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }

    /// `AXStatusLabel` holds the badge string the Dock paints (e.g. "5",
    /// "99+"). Empty / whitespace means no badge.
    nonisolated private static func trimmedBadge(from item: AXUIElement) -> String? {
        guard let label = copyAttribute(item, "AXStatusLabel" as CFString) as? String else { return nil }
        return dockBadgeLabel(fromStatusLabelPayload: ["label": label])
    }

    nonisolated private static func children(of element: AXUIElement) -> [AXUIElement] {
        copyAttribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] ?? []
    }

    nonisolated private static func role(of element: AXUIElement) -> String? {
        copyAttribute(element, kAXRoleAttribute as CFString) as? String
    }

    nonisolated private static func copyAttribute(_ element: AXUIElement, _ attribute: CFString) -> Any? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value
    }

    nonisolated private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> Any? {
        copyAttribute(element, attribute as CFString)
    }
}
