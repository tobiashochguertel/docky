//
//  AppDiscoveryTests.swift
//  DockyTests
//

import Foundation
import Testing
@testable import Docky

@Suite("App discovery")
struct AppDiscoveryTests {
    @Test("Canonicalizes firmlink and Cryptex paths")
    func canonicalizesPaths() {
        let firmlink = URL(fileURLWithPath: "/System/Volumes/Data/Applications/Docky.app")
        #expect(AppPathCanonicalizer.canonicalURL(for: firmlink).path == "/Applications/Docky.app")

        let cryptex = URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app")
        #expect(AppPathCanonicalizer.canonicalURL(for: cryptex).path == "/System/Applications/Safari.app")

        let plain = URL(fileURLWithPath: "/Applications/Example.app")
        #expect(AppPathCanonicalizer.canonicalURL(for: plain).path == "/Applications/Example.app")
    }

    @Test("Resolver takes the first non-nil strategy")
    func resolverUsesFirstNonNilStrategy() async {
        let registry = MetadataStrategyRegistry(overrides: [
            .bundleIdentifier: [
                MockStrategy(property: .bundleIdentifier, value: nil),
                MockStrategy(property: .bundleIdentifier, value: .string("com.example.app")),
            ],
            .displayName: [
                MockStrategy(property: .displayName, value: .string("Example")),
            ],
            .path: [
                MockStrategy(property: .path, value: .url(URL(fileURLWithPath: "/Applications/Example.app"))),
            ],
            .containingDirectory: [
                MockStrategy(property: .containingDirectory, value: .url(URL(fileURLWithPath: "/Applications"))),
            ],
            .isUserFacing: [
                MockStrategy(property: .isUserFacing, value: .bool(true)),
            ],
        ])

        var policy = AppDiscoveryPolicy.standard
        policy.requestedProperties = [
            .bundleIdentifier, .displayName, .path, .containingDirectory, .isUserFacing,
        ]
        let context = AppMetadataContext(
            buildVariant: .developerID,
            policy: policy,
            configuration: .default
        )
        let candidate = SpotlightAppCandidate(
            path: "/Applications/Example.app",
            displayName: nil,
            bundleIdentifier: nil,
            kind: nil,
            createdAt: nil,
            modifiedAt: nil,
            lastUsedAt: nil
        )

        let resolved = await AppMetadataResolver(registry: registry)
            .resolve(candidate: candidate, context: context)

        #expect(resolved.bundleIdentifier == "com.example.app")
        #expect(resolved.displayName == "Example")
        #expect(resolved.url?.path == "/Applications/Example.app")
        #expect(resolved.containingDirectory?.path == "/Applications")
        #expect(resolved.isUserFacing == true)
    }

    @Test("Normalizer filters nested and background bundles")
    func normalizerFiltersBundles() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockyAppDiscovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let visible = root.appendingPathComponent("Visible.app", isDirectory: true)
        let agent = root.appendingPathComponent("Agent.app", isDirectory: true)
        let nested = root.appendingPathComponent("Utilities/Nested.app", isDirectory: true)
        let helper = visible.appendingPathComponent("Contents/Helpers/Helper.app", isDirectory: true)

        try makeApp(at: visible, bundleIdentifier: "com.example.visible", name: "Visible", uiElement: false)
        try makeApp(at: agent, bundleIdentifier: "com.example.agent", name: "Agent", uiElement: true)
        try makeApp(at: nested, bundleIdentifier: "com.example.nested", name: "Nested", uiElement: false)
        try makeApp(at: helper, bundleIdentifier: "com.example.helper", name: "Helper", uiElement: false)

        let configuration = AppDiscoveryConfiguration(
            standardRoots: [root],
            additionalLocations: [],
            includeBackgroundApps: false
        )
        var policy = AppDiscoveryPolicy.standard
        policy.scope = .standardRoots
        policy.maxDepth = 2
        policy.userFacingOnly = true

        let candidates = [visible, agent, nested, helper].map { url in
            SpotlightAppCandidate(
                path: url.path,
                displayName: nil,
                bundleIdentifier: nil,
                kind: nil,
                createdAt: nil,
                modifiedAt: nil,
                lastUsedAt: nil
            )
        }

        let snapshot = await AppCandidateNormalizer().normalize(
            candidates: candidates,
            policy: policy,
            configuration: configuration,
            variant: .developerID
        )

        let identifiers = Set(snapshot.apps.map(\.bundleIdentifier))
        #expect(identifiers == ["com.example.visible", "com.example.nested"])
    }

    @Test("Spotlight standard discovery returns installed apps")
    @MainActor
    func spotlightDiscovery() async {
        AppDiscoveryService.shared.start()
        let snapshot = await AppDiscoveryService.shared.snapshot(for: .standard)

        #expect(!snapshot.apps.isEmpty)
        #expect(snapshot.apps.allSatisfy { !$0.bundleIdentifier.isEmpty })
        #expect(snapshot.apps.allSatisfy { !$0.url.path.contains("/Contents/") })
    }

    @Test("Read cache resolves bundle info and dates once per app")
    func readCacheMemoizes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockyAppDiscoveryCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let app = root.appendingPathComponent("Cached.app", isDirectory: true)
        try makeApp(at: app, bundleIdentifier: "com.example.cached", name: "Cached", uiElement: false)

        let cache = AppMetadataReadCache()
        let first = cache.bundleInfo(for: app)
        let second = cache.bundleInfo(for: app)

        #expect(first.bundleIdentifier == "com.example.cached")
        #expect(second.bundleIdentifier == "com.example.cached")
        #expect(first.displayName == "Cached")
        #expect(first.isUserFacing == true)
        #expect(cache.dates(for: app).createdAt != nil)
        #expect(cache.dates(for: app).createdAt == cache.dates(for: app).createdAt)
    }

    private func makeApp(
        at url: URL,
        bundleIdentifier: String,
        name: String,
        uiElement: Bool
    ) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleName": name,
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": name,
            "LSUIElement": uiElement,
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        )
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }
}

private struct MockStrategy: AppMetadataStrategy {
    let property: AppMetadataProperty
    let value: AppMetadataValue?
    var supportedVariants: Set<AppBuildVariant> = Set(AppBuildVariant.allCases)

    func resolve(
        for candidate: SpotlightAppCandidate,
        context: AppMetadataContext
    ) async -> AppMetadataValue? {
        value
    }
}
