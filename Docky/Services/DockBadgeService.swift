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

    private init() {}

    func badge(forBundleIdentifier bundleIdentifier: String) -> String? {
        badgesByBundleID[bundleIdentifier]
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
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        readGeneration &+= 1
        readTask?.cancel()
        readTask = nil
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

        readTask = Task { [weak self] in
            let badges = await Task.detached(priority: .utility) {
                assert(!Thread.isMainThread, "badge read must run off the main thread")
                // Both sources are synchronous IPC (LaunchServices XPC round
                // trips, or Dock AX copies), so the whole read stays off the
                // main thread; only the published map returns to it.
                return DockyLog.time("badges", "read source=\(source)") {
                    Self.readBadgeMap()
                }
            }.value

            guard let self, !Task.isCancelled, generation == self.readGeneration else { return }
            self.readTask = nil
            if self.badgesByBundleID != badges {
                self.badgesByBundleID = badges
            }
            if DockyLog.isEnabled(.trace) {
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
    nonisolated static func readBadgeMap() -> [String: String] {
        if let functions = LaunchServicesPrivate.functions {
            return readBadgesViaLaunchServices(functions)
        }
        return readBadgesViaAccessibility()
    }

    // MARK: - LaunchServices

    nonisolated private static func readBadgesViaLaunchServices(
        _ functions: LaunchServicesPrivate.Functions
    ) -> [String: String] {
        var badges: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier,
                  let badge = badgeLabel(forProcessIdentifier: app.processIdentifier, functions: functions)
            else { continue }
            badges[bundleID] = badge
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
