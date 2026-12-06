//
//  AppMetadataStrategies.swift
//  Docky
//
//  Per-property metadata strategies for Spotlight candidates. Spotlight is
//  the only source of application candidates; these strategies only read
//  properties from the candidate URL.
//

import AppKit
import Foundation

/// Canonicalizes Spotlight paths that point through macOS firmlinks or the
/// Cryptex overlay back to the logical application roots.
enum AppPathCanonicalizer {
    static func canonicalURL(for url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if let mapped = replace(prefix: "/System/Volumes/Data", in: path, with: "") {
            return URL(fileURLWithPath: mapped, isDirectory: url.hasDirectoryPath).standardizedFileURL
        }
        if let mapped = replace(
            prefix: "/System/Volumes/Preboot/Cryptexes/App/System/Applications",
            in: path,
            with: "/System/Applications"
        ) {
            return URL(fileURLWithPath: mapped, isDirectory: url.hasDirectoryPath).standardizedFileURL
        }
        if let mapped = replace(
            prefix: "/System/Volumes/Preboot/Cryptexes/OS/System/Applications",
            in: path,
            with: "/System/Applications"
        ) {
            return URL(fileURLWithPath: mapped, isDirectory: url.hasDirectoryPath).standardizedFileURL
        }
        return url.standardizedFileURL
    }

    private static func replace(prefix: String, in path: String, with replacement: String) -> String? {
        guard path == prefix || path.hasPrefix(prefix + "/") else { return nil }
        let remainder = path.dropFirst(prefix.count)
        let result = replacement + remainder
        return result.isEmpty ? "/" : result
    }
}

/// Reads a property from the Spotlight metadata item captured by the scanner.
struct SpotlightMetadataStrategy: AppMetadataStrategy {
    let property: AppMetadataProperty
    var supportedVariants: Set<AppBuildVariant> { Set(AppBuildVariant.allCases) }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue? {
        switch property {
        case .bundleIdentifier:
            return candidate.bundleIdentifier.map(AppMetadataValue.string)
        case .displayName:
            return candidate.displayName.map(AppMetadataValue.string)
        case .path:
            return .url(URL(fileURLWithPath: candidate.path))
        case .createdAt:
            return candidate.createdAt.map(AppMetadataValue.date)
        case .modifiedAt:
            return candidate.modifiedAt.map(AppMetadataValue.date)
        case .lastUsedAt:
            return candidate.lastUsedAt.map(AppMetadataValue.date)
        case .containingDirectory, .isUserFacing:
            return nil
        }
    }
}

/// Reads fallback properties from the candidate's Info.plist.
///
/// This is the only strategy that opens a bundle, and it runs off the main
/// actor. It does not discover apps; it only enriches a candidate returned by
/// Spotlight.
struct BundleMetadataStrategy: AppMetadataStrategy {
    let property: AppMetadataProperty
    var supportedVariants: Set<AppBuildVariant> { Set(AppBuildVariant.allCases) }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue? {
        let url = AppPathCanonicalizer.canonicalURL(for: URL(fileURLWithPath: candidate.path))
        guard let bundle = Bundle(url: url) else { return nil }

        switch property {
        case .bundleIdentifier:
            return bundle.bundleIdentifier.map(AppMetadataValue.string)
        case .displayName:
            let localized = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            let display = bundle.infoDictionary?["CFBundleDisplayName"] as? String
            let name = bundle.infoDictionary?["CFBundleName"] as? String
            return (localized ?? display ?? name).map(AppMetadataValue.string)
        case .isUserFacing:
            let uiElement = Self.boolValue(bundle.infoDictionary?["LSUIElement"]) ?? false
            let backgroundOnly = Self.boolValue(bundle.infoDictionary?["LSBackgroundOnly"]) ?? false
            return .bool(!(uiElement || backgroundOnly))
        case .path, .containingDirectory, .createdAt, .modifiedAt, .lastUsedAt:
            return nil
        }
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return nil
    }
}

/// Reads date fallbacks from the candidate URL's resource values.
struct ResourceMetadataStrategy: AppMetadataStrategy {
    let property: AppMetadataProperty
    var supportedVariants: Set<AppBuildVariant> { [.developerID] }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue? {
        let url = AppPathCanonicalizer.canonicalURL(for: URL(fileURLWithPath: candidate.path))
        guard let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) else {
            return nil
        }
        switch property {
        case .createdAt:
            return values.creationDate.map(AppMetadataValue.date)
        case .modifiedAt:
            return values.contentModificationDate.map(AppMetadataValue.date)
        default:
            return nil
        }
    }
}

/// Derives properties from the candidate path without touching the filesystem.
struct PathDerivedStrategy: AppMetadataStrategy {
    let property: AppMetadataProperty
    var supportedVariants: Set<AppBuildVariant> { Set(AppBuildVariant.allCases) }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue? {
        let url = AppPathCanonicalizer.canonicalURL(for: URL(fileURLWithPath: candidate.path))
        switch property {
        case .path:
            return .url(url)
        case .containingDirectory:
            return .url(url.deletingLastPathComponent())
        case .isUserFacing:
            let lower = url.path.lowercased()
            let nested = lower.contains("/contents/")
                || lower.contains("/library/")
                || lower.contains("/services/")
                || lower.contains("/droplets/")
            return .bool(!nested)
        case .bundleIdentifier, .displayName, .createdAt, .modifiedAt, .lastUsedAt:
            return nil
        }
    }
}

/// MAS-safe fallback for properties that may not be readable in the sandbox.
///
/// It tries the Info.plist when the bundle is readable, then leaves the value
/// to the path strategy. It never scans a directory.
struct SandboxMetadataStrategy: AppMetadataStrategy {
    let property: AppMetadataProperty
    var supportedVariants: Set<AppBuildVariant> { [.appStore] }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue? {
        guard property == .isUserFacing else { return nil }
        return await BundleMetadataStrategy(property: .isUserFacing)
            .resolve(for: candidate, context: context)
    }
}

/// Selects the ordered strategy list for a property and build variant.
struct MetadataStrategyRegistry: Sendable {
    /// Test seam: when a property has an override, only those strategies run.
    var overrides: [AppMetadataProperty: [any AppMetadataStrategy]] = [:]

    func strategies(
        for property: AppMetadataProperty,
        variant: AppBuildVariant
    ) -> [any AppMetadataStrategy] {
        if let overrides = overrides[property] {
            return overrides.filter { $0.supportedVariants.contains(variant) }
        }
        switch property {
        case .bundleIdentifier:
            return [SpotlightMetadataStrategy(property: property), BundleMetadataStrategy(property: property)]
        case .displayName:
            return [SpotlightMetadataStrategy(property: property), BundleMetadataStrategy(property: property)]
        case .path:
            return [PathDerivedStrategy(property: property), SpotlightMetadataStrategy(property: property)]
        case .containingDirectory:
            return [PathDerivedStrategy(property: property)]
        case .createdAt, .modifiedAt:
            switch variant {
            case .developerID:
                return [SpotlightMetadataStrategy(property: property), ResourceMetadataStrategy(property: property)]
            case .appStore:
                return [SpotlightMetadataStrategy(property: property)]
            }
        case .lastUsedAt:
            return [SpotlightMetadataStrategy(property: property)]
        case .isUserFacing:
            switch variant {
            case .developerID:
                return [BundleMetadataStrategy(property: property), PathDerivedStrategy(property: property)]
            case .appStore:
                return [
                    SandboxMetadataStrategy(property: property),
                    BundleMetadataStrategy(property: property),
                    PathDerivedStrategy(property: property),
                ]
            }
        }
    }
}

/// Resolves all requested properties for one candidate.
struct AppMetadataResolver: Sendable {
    let registry: MetadataStrategyRegistry

    init(registry: MetadataStrategyRegistry = MetadataStrategyRegistry()) {
        self.registry = registry
    }

    func resolve(
        candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> ResolvedAppMetadata {
        var resolved = ResolvedAppMetadata()
        for property in context.policy.requestedProperties {
            for strategy in registry.strategies(for: property, variant: context.buildVariant) {
                guard strategy.supportedVariants.contains(context.buildVariant) else { continue }
                if let value = await strategy.resolve(for: candidate, context: context) {
                    resolved.apply(value, for: property)
                    break
                }
            }
        }
        return resolved
    }
}
