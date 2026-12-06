//
//  AppIconInvalidationService.swift
//  Docky
//
//  Watches the apps Docky draws icons for and drops a cached icon when the
//  bundle it came from changed on disk. The cache itself (`IconCacheService`)
//  cannot notice this: `NSCache` has no change feed, and an app rewriting its
//  `Icon\r` resource or replacing its `.icns` produces no notification from
//  NSWorkspace. Activation, launch, and display-parameter changes are the
//  cheap moments to re-stat the handful of files an icon is drawn from.
//
//  The check is throttled globally to `throttle` (one second by default) so a
//  burst of activation notifications performs one scan, and only bundles the
//  icon cache already knows about are fingerprinted.
//

import AppKit
import Foundation

@MainActor
final class AppIconInvalidationService {
    static let shared = AppIconInvalidationService()

    struct Dependencies {
        var bundleURL: (String) -> URL? = {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
        var fingerprint: (URL) -> AppIconFingerprint = {
            AppIconFingerprint.make(forBundleURL: $0)
        }
        /// Bundle ids whose icons are currently cached or displayed. The scan
        /// is limited to these so a workspace notification never walks every
        /// installed app.
        var knownBundleIdentifiers: () -> Set<String> = {
            IconCacheService.shared.cachedBundleIdentifiers
        }
        var hasCachedIcon: (String) -> Bool = {
            IconCacheService.shared.cachedIcon(forBundleIdentifier: $0) != nil
        }
        var invalidate: (String) -> Void = {
            IconCacheService.shared.invalidate(bundleIdentifier: $0)
        }
        var now: () -> ContinuousClock.Instant = { .now }
        var throttle: Duration = .seconds(1)
    }

    private var dependencies: Dependencies
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultCenterObservers: [NSObjectProtocol] = []
    /// Last fingerprint seen per bundle. A bundle with no entry is being seen
    /// for the first time in this process.
    private var fingerprints: [String: AppIconFingerprint] = [:]
    private var lastScan: ContinuousClock.Instant?
    private var isStarted = false

    init(dependencies: Dependencies = Dependencies()) {
        self.dependencies = dependencies
    }

    /// Starts observing workspace changes. Safe to call more than once.
    /// Priming the fingerprints of already-running apps first means their
    /// first activation compares against the bundle as it was at launch
    /// instead of treating every app as newly seen.
    func start() {
        guard !isStarted else { return }
        isStarted = true

        var primed = dependencies.knownBundleIdentifiers()
        primed.formUnion(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        prime(primed)

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let workspaceNotifications: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
        ]
        for name in workspaceNotifications {
            let observer = workspaceCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bundleIdentifier = app?.bundleIdentifier
                Task { @MainActor [weak self] in
                    self?.handleWorkspaceChange(bundleIdentifier: bundleIdentifier)
                }
            }
            workspaceObservers.append(observer)
        }

        // A display change is also a cheap moment to re-check: icons are
        // resolved again at the new backing scale, and apps may have been
        // updated while Docky sat idle.
        let screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWorkspaceChange(bundleIdentifier: nil)
            }
        }
        defaultCenterObservers.append(screenObserver)
    }

    func stop() {
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceObservers.removeAll()
        defaultCenterObservers.forEach { NotificationCenter.default.removeObserver($0) }
        defaultCenterObservers.removeAll()
        isStarted = false
    }

    /// Re-checks the activated/launched app plus every bundle whose icon is
    /// cached, at most once per `throttle`.
    func handleWorkspaceChange(bundleIdentifier: String?) {
        guard shouldScan() else { return }
        lastScan = dependencies.now()

        var bundleIdentifiers = dependencies.knownBundleIdentifiers()
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            bundleIdentifiers.insert(bundleIdentifier)
        }

        DockyLog.time("icons", "icon fingerprint scan bundles=\(bundleIdentifiers.count)") {
            for bundleIdentifier in bundleIdentifiers.sorted() {
                validate(bundleIdentifier)
            }
        }
    }

    /// Records the current fingerprint for each bundle without invalidating.
    /// Used when the cache is empty or the service starts, where there is no
    /// earlier state to compare against.
    func prime(_ bundleIdentifiers: Set<String>) {
        for bundleIdentifier in bundleIdentifiers {
            guard let url = dependencies.bundleURL(bundleIdentifier) else { continue }
            fingerprints[bundleIdentifier] = dependencies.fingerprint(url)
        }
    }

    /// Exposed for tests: the fingerprint currently remembered for a bundle.
    func fingerprint(forBundleIdentifier bundleIdentifier: String) -> AppIconFingerprint? {
        fingerprints[bundleIdentifier]
    }

    private func shouldScan() -> Bool {
        guard let lastScan else { return true }
        return dependencies.now() - lastScan >= dependencies.throttle
    }

    private func validate(_ bundleIdentifier: String) {
        guard !bundleIdentifier.isEmpty,
              let url = dependencies.bundleURL(bundleIdentifier) else { return }

        let fingerprint = dependencies.fingerprint(url)

        guard let previous = fingerprints[bundleIdentifier] else {
            fingerprints[bundleIdentifier] = fingerprint
            // The first sighting has nothing to compare against. If an icon is
            // already cached it may predate the change that made this bundle
            // interesting, so drop it once; the next render refetches.
            if dependencies.hasCachedIcon(bundleIdentifier) {
                dependencies.invalidate(bundleIdentifier)
                DockyLog.write(.debug, "icons", "first fingerprint for \(bundleIdentifier); cached icon dropped")
            }
            return
        }

        guard previous != fingerprint else { return }
        fingerprints[bundleIdentifier] = fingerprint
        let changed = fingerprint.changedPaths(since: previous).joined(separator: ", ")
        DockyLog.write(.debug, "icons", "icon fingerprint changed \(bundleIdentifier) [\(changed)]; dropping cached icon")
        dependencies.invalidate(bundleIdentifier)
    }
}
