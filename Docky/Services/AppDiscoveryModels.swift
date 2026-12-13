//
//  AppDiscoveryModels.swift
//  Docky
//
//  Value types for the unified app discovery service described in
//  docs/adrs/0001-unified-app-discovery-service/README.md.
//

import Foundation

/// A normalized, user-presentable application.
struct DiscoveredApp: Identifiable, Hashable, Codable, Sendable {
    let bundleIdentifier: String
    let displayName: String
    let url: URL
    let containingDirectory: URL?
    let createdAt: Date?
    let modifiedAt: Date?
    let lastUsedAt: Date?
    let isUserFacing: Bool

    var id: String { bundleIdentifier }
}

/// A computed catalog for one policy.
struct AppCatalogSnapshot: Sendable {
    let apps: [DiscoveredApp]
    let generatedAt: Date
}

/// A user-configured additional Spotlight query root.
struct AppDiscoveryLocation: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var displayName: String
    var path: String

    init(id: UUID = UUID(), displayName: String, path: String) {
        self.id = id
        self.displayName = displayName
        self.path = path
    }

    var url: URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// Persisted discovery configuration.
struct AppDiscoveryConfiguration: Codable, Hashable, Sendable {
    var standardRoots: [URL]
    var additionalLocations: [AppDiscoveryLocation]
    var includeBackgroundApps: Bool

    static var `default`: AppDiscoveryConfiguration {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return AppDiscoveryConfiguration(
            standardRoots: [
                URL(fileURLWithPath: "/Applications", isDirectory: true),
                URL(fileURLWithPath: "/System/Applications", isDirectory: true),
                home.appending(path: "Applications", directoryHint: .isDirectory),
            ],
            additionalLocations: [],
            includeBackgroundApps: false
        )
    }
}

/// Which roots a policy queries.
enum AppDiscoveryScope: Hashable, Sendable {
    case standardRoots
    case allIndexed
    case custom([URL])
}

/// A property resolved by one or more metadata strategies.
enum AppMetadataProperty: String, CaseIterable, Hashable, Sendable {
    case bundleIdentifier
    case displayName
    case path
    case containingDirectory
    case createdAt
    case modifiedAt
    case lastUsedAt
    case isUserFacing

    /// Properties every consumer needs; dates are opt-in.
    static let standardSet: Set<AppMetadataProperty> = [
        .bundleIdentifier,
        .displayName,
        .path,
        .containingDirectory,
        .isUserFacing,
    ]
}

/// The distribution build that selects the strategy set.
enum AppBuildVariant: String, Sendable, CaseIterable {
    case developerID
    case appStore

    static var current: AppBuildVariant {
        #if APP_STORE_SANDBOX
        return .appStore
        #else
        return .developerID
        #endif
    }
}

/// Controls what the service collects and returns.
struct AppDiscoveryPolicy: Hashable, Sendable {
    var scope: AppDiscoveryScope = .standardRoots
    var maxDepth: Int = 2
    var userFacingOnly: Bool = true
    var includeBackgroundApps: Bool = false
    var requestedProperties: Set<AppMetadataProperty> = AppDiscoveryPolicy.standardProperties
    var excludedBundleIdentifiers: Set<String> = []

    /// Settings, Tile Store and Launchpad share one catalog, so the standard
    /// policy also resolves the dates Launchpad sorts by. Splitting them made
    /// every launch normalize all candidates twice.
    static let standardProperties: Set<AppMetadataProperty> =
        AppMetadataProperty.standardSet.union([.createdAt, .modifiedAt, .lastUsedAt])

    /// The policy used by Settings, Tile Store and Launchpad.
    static var standard: AppDiscoveryPolicy {
        AppDiscoveryPolicy()
    }
}

/// Raw candidate from the Spotlight scanner. No `Bundle` has been loaded yet.
struct SpotlightAppCandidate: Hashable, Sendable {
    let path: String
    let displayName: String?
    let bundleIdentifier: String?
    let createdAt: Date?
    let modifiedAt: Date?
    let lastUsedAt: Date?
}

/// Typed value returned by a metadata strategy.
enum AppMetadataValue: Hashable, Sendable {
    case string(String)
    case url(URL)
    case date(Date)
    case bool(Bool)
}

/// Inputs available to every strategy.
struct AppMetadataContext: Sendable {
    let buildVariant: AppBuildVariant
    let policy: AppDiscoveryPolicy
    let configuration: AppDiscoveryConfiguration
    /// Shared by every candidate in one normalization run, so an app's
    /// Info.plist and resource values are read once rather than once per
    /// requested property.
    let reads: AppMetadataReadCache = AppMetadataReadCache()
}

/// One strategy that can resolve one property of a candidate.
protocol AppMetadataStrategy: Sendable {
    var property: AppMetadataProperty { get }
    var supportedVariants: Set<AppBuildVariant> { get }

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue?
}

/// Accumulates the values resolved for one candidate.
struct ResolvedAppMetadata: Sendable {
    var bundleIdentifier: String?
    var displayName: String?
    var url: URL?
    var containingDirectory: URL?
    var createdAt: Date?
    var modifiedAt: Date?
    var lastUsedAt: Date?
    var isUserFacing: Bool?

    mutating func apply(_ value: AppMetadataValue, for property: AppMetadataProperty) {
        switch (property, value) {
        case (.bundleIdentifier, .string(let value)):
            bundleIdentifier = value
        case (.displayName, .string(let value)):
            displayName = value
        case (.path, .url(let value)):
            url = value
        case (.containingDirectory, .url(let value)):
            containingDirectory = value
        case (.createdAt, .date(let value)):
            createdAt = value
        case (.modifiedAt, .date(let value)):
            modifiedAt = value
        case (.lastUsedAt, .date(let value)):
            lastUsedAt = value
        case (.isUserFacing, .bool(let value)):
            isUserFacing = value
        default:
            break
        }
    }
}
