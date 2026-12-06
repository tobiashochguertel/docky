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

    private struct CachedSnapshot {
        let snapshot: AppCatalogSnapshot
        let date: Date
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
    }

    /// Starts the Spotlight query and warms the standard-root snapshot.
    func start() {
        DockyLog.write(.debug, "discovery", "start standard-root discovery")
        scanner.start(searchScopes: scopes(for: .standard))
        Task { _ = await snapshot(for: .standard) }
    }

    /// Returns a cached or freshly normalized catalog for the policy.
    ///
    /// Concurrent callers for the same policy share one in-flight task, so
    /// the launch prefetch and the Settings pane cannot normalize the same
    /// candidate set twice.
    func snapshot(for policy: AppDiscoveryPolicy) async -> AppCatalogSnapshot {
        if let cached = cachedSnapshot(for: policy) {
            DockyLog.write(.debug, "discovery", "snapshot cache hit \(policy.scope) \(cached.apps.count) apps")
            return cached
        }

        if let inFlight = inFlight[policy] {
            DockyLog.write(.debug, "discovery", "snapshot awaits in-flight \(policy.scope)")
            return await inFlight.value
        }

        let startedAt = ContinuousClock.now
        let task = Task { @MainActor [weak self] in
            guard let self else {
                return AppCatalogSnapshot(apps: [], generatedAt: Date())
            }
            let candidates = await self.scanner.currentCandidates(searchScopes: self.scopes(for: policy))
            let configuration = self.configuration
            let normalizer = self.normalizer
            let variant = AppBuildVariant.current
            return await Task.detached(priority: .utility) {
                await normalizer.normalize(
                    candidates: candidates,
                    policy: policy,
                    configuration: configuration,
                    variant: variant
                )
            }.value
        }
        inFlight[policy] = task
        let snapshot = await task.value
        inFlight.removeValue(forKey: policy)
        cache[policy] = CachedSnapshot(snapshot: snapshot, date: Date())

        let elapsed = startedAt.duration(to: .now)
        let message = "snapshot \(policy.scope) \(snapshot.apps.count) apps "
            + String(format: "%.2f ms", elapsed.milliseconds)
        DockyLog.write(elapsed >= DockyLog.slowThreshold ? .info : .debug, "discovery", message)
        return snapshot
    }

    /// Synchronous cache access for callers that cannot await.
    func cachedSnapshot(for policy: AppDiscoveryPolicy) -> AppCatalogSnapshot? {
        guard let entry = cache[policy] else { return nil }
        guard Date().timeIntervalSince(entry.date) < Self.cacheTTL else {
            cache.removeValue(forKey: policy)
            return nil
        }
        return entry.snapshot
    }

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
        cache.removeAll()
        DockyLog.write(.debug, "discovery", "scanner candidates changed")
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
