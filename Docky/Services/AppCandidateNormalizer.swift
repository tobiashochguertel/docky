//
//  AppCandidateNormalizer.swift
//  Docky
//
//  Turns Spotlight candidates into normalized DiscoveredApp values. All
//  filesystem/Info.plist reads happen here (or in the strategies) and off the
//  main actor. This type never discovers candidates itself.
//

import Foundation

struct AppCandidateNormalizer: Sendable {
    private static let chunkSize = 8

    func normalize(
        candidates: [SpotlightAppCandidate],
        policy: AppDiscoveryPolicy,
        configuration: AppDiscoveryConfiguration,
        variant: AppBuildVariant,
        resolver: AppMetadataResolver = AppMetadataResolver()
    ) async -> AppCatalogSnapshot {
        let startedAt = ContinuousClock.now
        let context = AppMetadataContext(
            buildVariant: variant,
            policy: policy,
            configuration: configuration
        )

        var apps: [DiscoveredApp] = []
        var index = 0
        while index < candidates.count {
            let end = min(index + Self.chunkSize, candidates.count)
            let chunk = Array(candidates[index..<end])
            let chunkApps = await withTaskGroup(of: DiscoveredApp?.self) { group in
                for candidate in chunk {
                    group.addTask {
                        await Self.normalizeCandidate(
                            candidate,
                            policy: policy,
                            configuration: configuration,
                            context: context,
                            resolver: resolver
                        )
                    }
                }
                var result: [DiscoveredApp] = []
                for await app in group {
                    if let app {
                        result.append(app)
                    }
                }
                return result
            }
            apps.append(contentsOf: chunkApps)
            index = end
        }

        let deduped = Self.deduplicate(apps)
        let elapsed = startedAt.duration(to: .now)
        let message = "normalize \(candidates.count) -> \(deduped.count) apps "
            + String(format: "%.2f ms", elapsed.milliseconds)
        DockyLog.write(elapsed >= DockyLog.slowThreshold ? .info : .debug, "discovery", message)
        return AppCatalogSnapshot(apps: deduped, generatedAt: Date())
    }

    private static func normalizeCandidate(
        _ candidate: SpotlightAppCandidate,
        policy: AppDiscoveryPolicy,
        configuration: AppDiscoveryConfiguration,
        context: AppMetadataContext,
        resolver: AppMetadataResolver
    ) async -> DiscoveredApp? {
        let canonicalURL = AppPathCanonicalizer.canonicalURL(
            for: URL(fileURLWithPath: candidate.path)
        )
        guard isInScope(canonicalURL, policy: policy, configuration: configuration) else {
            return nil
        }

        let resolved = await resolver.resolve(candidate: candidate, context: context)
        guard let bundleIdentifier = resolved.bundleIdentifier ?? candidate.bundleIdentifier,
              !bundleIdentifier.isEmpty else {
            return nil
        }
        guard !policy.excludedBundleIdentifiers.contains(bundleIdentifier) else {
            return nil
        }

        let url = resolved.url ?? canonicalURL
        let displayName = resolved.displayName
            ?? candidate.displayName
            ?? url.deletingPathExtension().lastPathComponent
        let isUserFacing = resolved.isUserFacing ?? true
        let allowsBackgroundApps = policy.includeBackgroundApps || configuration.includeBackgroundApps
        if policy.userFacingOnly, !allowsBackgroundApps, !isUserFacing {
            return nil
        }

        return DiscoveredApp(
            bundleIdentifier: bundleIdentifier,
            displayName: displayName,
            url: url,
            containingDirectory: resolved.containingDirectory ?? url.deletingLastPathComponent(),
            createdAt: resolved.createdAt ?? candidate.createdAt,
            modifiedAt: resolved.modifiedAt ?? candidate.modifiedAt,
            lastUsedAt: resolved.lastUsedAt ?? candidate.lastUsedAt,
            isUserFacing: isUserFacing
        )
    }

    private static func isInScope(
        _ url: URL,
        policy: AppDiscoveryPolicy,
        configuration: AppDiscoveryConfiguration
    ) -> Bool {
        let path = url.standardizedFileURL.path
        let lower = path.lowercased()

        if lower.contains("/contents/")
            || lower.contains("/services/")
            || lower.contains("/droplets/") {
            return false
        }

        switch policy.scope {
        case .standardRoots:
            let scopedRoots = standardizedRoots(configuration.standardRoots)
            return scopedRoots.contains { isDescendant(url, of: $0) }
                && relativeDepth(url, roots: scopedRoots) <= policy.maxDepth
        case .custom(let roots):
            let scopedRoots = standardizedRoots(roots)
            return scopedRoots.contains { isDescendant(url, of: $0) }
                && relativeDepth(url, roots: scopedRoots) <= policy.maxDepth
        case .allIndexed:
            if lower.hasPrefix("/system/library/") || lower.hasPrefix("/library/") {
                return false
            }
            return true
        }
    }

    private static func standardizedRoots(_ roots: [URL]) -> [URL] {
        roots.map { $0.standardizedFileURL }
    }

    private static func isDescendant(_ url: URL, of root: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        if path == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return path.hasPrefix(prefix)
    }

    private static func relativeDepth(_ url: URL, roots: [URL]) -> Int {
        for root in roots where isDescendant(url, of: root) {
            let appComponents = url.standardizedFileURL.pathComponents.count
            let rootComponents = root.standardizedFileURL.pathComponents.count
            return max(0, appComponents - rootComponents)
        }
        return Int.max
    }

    private static func deduplicate(_ apps: [DiscoveredApp]) -> [DiscoveredApp] {
        var byBundleIdentifier: [String: DiscoveredApp] = [:]
        for app in apps {
            if let existing = byBundleIdentifier[app.bundleIdentifier] {
                if app.url.pathComponents.count < existing.url.pathComponents.count {
                    byBundleIdentifier[app.bundleIdentifier] = app
                }
            } else {
                byBundleIdentifier[app.bundleIdentifier] = app
            }
        }
        return byBundleIdentifier.values.sorted { lhs, rhs in
            let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if comparison == .orderedSame {
                return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
            }
            return comparison == .orderedAscending
        }
    }
}
