//
//  AppDiscoveryService.swift
//  Docky
//
//  Single entry point for installed-app discovery. Spotlight is the only
//  candidate source; this service owns the scanner, normalization, policy
//  cache and configuration.
//

import Combine
import Foundation

@MainActor
final class AppDiscoveryService: ObservableObject {
    static let shared = AppDiscoveryService()

    private static let configurationKey = "docky.appDiscovery.configuration"
    private static let cacheTTL: TimeInterval = 60
    private static let persistedCatalogVersion = 1
    private static let persistedCatalogMaxAge: TimeInterval = 7 * 24 * 60 * 60
    private static let persistedCatalogURL: URL = FileManager.default
        .homeDirectoryForCurrentUser
        .appending(path: "Library/Application Support/Docky", directoryHint: .isDirectory)
        .appending(path: "app-catalog-standard.json", directoryHint: .notDirectory)

    private struct CachedSnapshot {
        let snapshot: AppCatalogSnapshot
        let date: Date
    }

    private struct PersistedCatalog: Codable, Sendable {
        let version: Int
        let generatedAt: Date
        let apps: [DiscoveredApp]
    }

    private struct Subscriber {
        let policy: AppDiscoveryPolicy
        let continuation: AsyncStream<AppCatalogSnapshot>.Continuation
    }

    private let scanner = SpotlightAppScanner()
    private let normalizer = AppCandidateNormalizer()
    private let defaults = UserDefaults.standard
    private var configuration: AppDiscoveryConfiguration
    private var cache: [AppDiscoveryPolicy: CachedSnapshot] = [:]
    private var inFlight: [AppDiscoveryPolicy: Task<AppCatalogSnapshot, Never>] = [:]
    private var subscribers: [UUID: Subscriber] = [:]

    private init() {
        if let data = defaults.data(forKey: Self.configurationKey),
           let decoded = try? JSONDecoder().decode(AppDiscoveryConfiguration.self, from: data) {
            configuration = decoded
        } else {
            configuration = .default
        }
        scanner.onCandidatesChanged = { [weak self] in
            self?.scannerDidChange()
        }

        if let persisted = Self.loadPersistedCatalog() {
            cache[.standard] = CachedSnapshot(
                snapshot: AppCatalogSnapshot(
                    apps: persisted.apps,
                    generatedAt: persisted.generatedAt
                ),
                date: persisted.generatedAt
            )
            DockyLog.write(
                .debug,
                "discovery",
                "loaded persisted catalog \(persisted.apps.count) apps"
            )
        }
    }

    /// Starts the Spotlight query and warms the standard-root snapshot.
    func start() {
        DockyLog.write(.debug, "discovery", "start standard-root discovery")
        scanner.start(searchScopes: scopes(for: .standard))
        Task { _ = await snapshot(for: .standard) }
    }

    /// Returns a cached or freshly normalized catalog for the policy.
    ///
    /// Stale-while-revalidate: an existing entry is returned immediately even
    /// when it is older than `cacheTTL`; the refresh runs in the background and
    /// notifies live subscribers. Only a policy with no entry at all waits for
    /// normalization.
    func snapshot(for policy: AppDiscoveryPolicy) async -> AppCatalogSnapshot {
        if let entry = cache[policy] {
            let age = Date().timeIntervalSince(entry.date)
            if age >= Self.cacheTTL {
                DockyLog.write(
                    .debug,
                    "discovery",
                    "snapshot stale \(policy.scope) age=\(Int(age))s, refreshing"
                )
                refreshInBackground(for: policy)
            } else {
                DockyLog.write(
                    .debug,
                    "discovery",
                    "snapshot cache hit \(policy.scope) \(entry.snapshot.apps.count) apps"
                )
            }
            return entry.snapshot
        }

        if let inFlight = inFlight[policy] {
            DockyLog.write(.debug, "discovery", "snapshot awaits in-flight \(policy.scope)")
            return await inFlight.value
        }

        let startedAt = ContinuousClock.now
        let task = makeSnapshotTask(for: policy)
        inFlight[policy] = task
        let snapshot = await task.value
        inFlight.removeValue(forKey: policy)
        cache[policy] = CachedSnapshot(snapshot: snapshot, date: Date())
        persistIfStandard(policy, snapshot: snapshot)

        let elapsed = startedAt.duration(to: .now)
        DockyLog.timing(
            "discovery",
            "snapshot \(policy.scope) props=\(policy.requestedProperties.count) \(snapshot.apps.count) apps",
            elapsed
        )
        return snapshot
    }

    /// Synchronous cache access for callers that cannot await.
    ///
    /// Returns the entry regardless of age: callers render immediately, and
    /// `snapshot(for:)` triggers a background refresh when it is stale.
    func cachedSnapshot(for policy: AppDiscoveryPolicy) -> AppCatalogSnapshot? {
        cache[policy]?.snapshot
    }

    private func makeSnapshotTask(
        for policy: AppDiscoveryPolicy
    ) -> Task<AppCatalogSnapshot, Never> {
        Task { @MainActor [weak self] in
            guard let self else {
                return AppCatalogSnapshot(apps: [], generatedAt: Date())
            }
            let queryStart = ContinuousClock.now
            let candidates = await self.scanner.currentCandidates(searchScopes: self.scopes(for: policy))
            DockyLog.timing(
                "discovery",
                "snapshot Spotlight query \(policy.scope) \(candidates.count) candidates",
                queryStart.duration(to: .now)
            )

            let configuration = self.configuration
            let normalizer = self.normalizer
            let variant = AppBuildVariant.current
            let normalizeStart = ContinuousClock.now
            let normalized = await Task.detached(priority: .utility) {
                await normalizer.normalize(
                    candidates: candidates,
                    policy: policy,
                    configuration: configuration,
                    variant: variant
                )
            }.value
            DockyLog.timing(
                "discovery",
                "snapshot normalize \(policy.scope) \(normalized.apps.count) apps",
                normalizeStart.duration(to: .now)
            )
            return normalized
        }
    }

    private func refreshInBackground(for policy: AppDiscoveryPolicy) {
        guard inFlight[policy] == nil else { return }
        let startedAt = ContinuousClock.now
        let task = makeSnapshotTask(for: policy)
        inFlight[policy] = task

        Task { @MainActor [weak self] in
            let snapshot = await task.value
            guard let self else { return }
            self.inFlight.removeValue(forKey: policy)
            self.cache[policy] = CachedSnapshot(snapshot: snapshot, date: Date())
            self.persistIfStandard(policy, snapshot: snapshot)
            let elapsed = startedAt.duration(to: .now)
            DockyLog.timing(
                "discovery",
                "background refresh \(policy.scope) \(snapshot.apps.count) apps",
                elapsed
            )
            SettingsTrace.recordAppIconsBackgroundRefresh(
                duration: elapsed,
                cause: "catalog stale · \(snapshot.apps.count) apps"
            )
            let notifyStart = ContinuousClock.now
            self.notifySubscribers()
            DockyLog.timing(
                "discovery",
                "refresh notify subscribers",
                notifyStart.duration(to: .now)
            )
        }
    }

    private func persistIfStandard(_ policy: AppDiscoveryPolicy, snapshot: AppCatalogSnapshot) {
        guard policy == .standard else { return }
        let payload = PersistedCatalog(
            version: Self.persistedCatalogVersion,
            generatedAt: snapshot.generatedAt,
            apps: snapshot.apps
        )
        Task.detached(priority: .utility) {
            let encodeStart = ContinuousClock.now
            guard let data = try? JSONEncoder().encode(payload) else { return }
            DockyLog.timing(
                "discovery",
                "persist catalog encode",
                encodeStart.duration(to: .now)
            )
            let writeStart = ContinuousClock.now
            let url = Self.persistedCatalogURL
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
            DockyLog.timing(
                "discovery",
                "persist catalog write",
                writeStart.duration(to: .now)
            )
        }
    }

    private static func loadPersistedCatalog() -> PersistedCatalog? {
        guard let data = try? Data(contentsOf: persistedCatalogURL),
              let decoded = try? JSONDecoder().decode(PersistedCatalog.self, from: data),
              decoded.version == persistedCatalogVersion,
              Date().timeIntervalSince(decoded.generatedAt) < persistedCatalogMaxAge
        else {
            return nil
        }
        return decoded
    }

#if DEBUG
    /// Probe hook: pretend the cache is older than it is, so the idle path
    /// (cache present but past the TTL) is measurable without waiting.
    func debugAgeCache(by seconds: TimeInterval) {
        for (policy, entry) in cache {
            cache[policy] = CachedSnapshot(
                snapshot: entry.snapshot,
                date: entry.date.addingTimeInterval(-seconds)
            )
        }
        DockyLog.write(.debug, "discovery", "debug aged cache by \(Int(seconds))s")
    }
#endif

    /// Live snapshots for a policy. The current snapshot is yielded first.
    func updates(for policy: AppDiscoveryPolicy) -> AsyncStream<AppCatalogSnapshot> {
        AsyncStream { continuation in
            let id = UUID()
            subscribers[id] = Subscriber(policy: policy, continuation: continuation)
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.subscribers.removeValue(forKey: id)
                }
            }
            Task { @MainActor [weak self] in
                guard let self, let cached = self.cachedSnapshot(for: policy) else { return }
                continuation.yield(cached)
            }
        }
    }

    /// Clears all cached snapshots and notifies live subscribers.
    func invalidate() {
        cache.removeAll()
        DockyLog.write(.debug, "discovery", "cache invalidated")
        notifySubscribers()
    }

    /// Adds a Spotlight query root and restarts the scanner.
    @discardableResult
    func addLocation(displayName: String, path: String) -> AppDiscoveryLocation {
        let location = AppDiscoveryLocation(displayName: displayName, path: path)
        configuration.additionalLocations.append(location)
        saveConfiguration()
        restartScanner()
        return location
    }

    func removeLocation(id: UUID) {
        configuration.additionalLocations.removeAll { $0.id == id }
        saveConfiguration()
        restartScanner()
    }

    var currentConfiguration: AppDiscoveryConfiguration {
        configuration
    }

    private func restartScanner() {
        invalidate()
        scanner.start(searchScopes: scopes(for: .standard))
        Task { _ = await snapshot(for: .standard) }
    }

    private func scannerDidChange() {
        // Keep the catalog and mark it stale: subscribers get an immediate
        // answer while a background refresh normalizes the new candidates.
        for (policy, entry) in cache {
            cache[policy] = CachedSnapshot(snapshot: entry.snapshot, date: .distantPast)
        }
        DockyLog.write(.debug, "discovery", "scanner candidates changed; cache marked stale")
        notifySubscribers()
    }

    private func notifySubscribers() {
        guard !subscribers.isEmpty else { return }
        for subscriber in subscribers.values {
            Task { [weak self] in
                guard let self else { return }
                let snapshot = await self.snapshot(for: subscriber.policy)
                subscriber.continuation.yield(snapshot)
            }
        }
    }

    private func scopes(for policy: AppDiscoveryPolicy) -> [Any] {
        switch policy.scope {
        case .standardRoots:
            return configuration.standardRoots
        case .custom(let urls):
            return urls
        case .allIndexed:
            return [NSMetadataQueryLocalComputerScope, NSMetadataQueryUserHomeScope]
        }
    }

    private func saveConfiguration() {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: Self.configurationKey)
    }
}
