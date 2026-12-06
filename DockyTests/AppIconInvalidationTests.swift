//
//  AppIconInvalidationTests.swift
//  DockyTests
//
//  Covers the stale-bundle-icon fix: fingerprint construction (Icon\r,
//  declared .icns, Assets.car, missing bundles), change detection, the
//  per-scan throttle, first-sighting behavior, log coverage, and the
//  IconCacheService registry/eviction/observation path that makes a drop
//  actually republish the icon.
//

import Foundation
import Observation
import Testing
@testable import Docky

private struct TestBundle {
    let root: URL
    let app: URL
    let infoPlist: URL
    let icns: URL
    let assets: URL

    var customIcon: URL {
        app.appendingPathComponent("Icon\r")
    }
}

@MainActor
private func makeTestBundle(iconName: String = "AppIcon") throws -> TestBundle {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("DockyIconFingerprintTests-\(UUID().uuidString)", isDirectory: true)
    let app = root.appendingPathComponent("Test.app", isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    let resources = contents.appendingPathComponent("Resources", isDirectory: true)
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

    let infoPlist = contents.appendingPathComponent("Info.plist")
    let plist: [String: Any] = [
        "CFBundleIdentifier": "com.example.dockytest",
        "CFBundleName": "Test",
        "CFBundleIconFile": iconName,
        "CFBundleIconName": iconName,
    ]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: infoPlist)

    let icns = resources.appendingPathComponent("\(iconName).icns")
    try Data([0x69, 0x63, 0x6E, 0x73]).write(to: icns)
    let assets = resources.appendingPathComponent("Assets.car")
    try Data([0x61, 0x73, 0x73, 0x65, 0x74]).write(to: assets)

    return TestBundle(root: root, app: app, infoPlist: infoPlist, icns: icns, assets: assets)
}

private func removeTestBundle(_ bundle: TestBundle) {
    try? FileManager.default.removeItem(at: bundle.root)
}

@Suite("AppIconFingerprint", .serialized)
struct AppIconFingerprintTests {
    @Test("Declared icon, assets, Info.plist and the bundle itself are fingerprinted")
    func includesDeclaredResources() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }

        let fingerprint = AppIconFingerprint.make(forBundleURL: bundle.app)
        let paths = Set(fingerprint.entries.map(\.path))

        #expect(paths.contains(bundle.app.path))
        #expect(paths.contains(bundle.infoPlist.path))
        #expect(paths.contains(bundle.icns.path))
        #expect(paths.contains(bundle.assets.path))
        #expect(paths.contains(bundle.customIcon.path))

        let customIcon = fingerprint.entries.first { $0.path == bundle.customIcon.path }
        #expect(customIcon?.exists == false)
    }

    @Test("Adding the Finder custom-icon file changes the fingerprint")
    func customIconChangesFingerprint() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }

        let before = AppIconFingerprint.make(forBundleURL: bundle.app)
        try Data().write(to: bundle.customIcon)
        let after = AppIconFingerprint.make(forBundleURL: bundle.app)

        #expect(before != after)
        #expect(after.changedPaths(since: before).contains(bundle.customIcon.path))
    }

    @Test("Replacing the declared icns changes only that entry")
    func icnsChangeIsDetected() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }

        let before = AppIconFingerprint.make(forBundleURL: bundle.app)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000)],
            ofItemAtPath: bundle.icns.path
        )
        let after = AppIconFingerprint.make(forBundleURL: bundle.app)

        #expect(before != after)
        #expect(after.changedPaths(since: before) == [bundle.icns.path])
    }

    @Test("A bundle that does not exist still produces a stable fingerprint")
    func missingBundleIsStable() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DockyMissing-\(UUID().uuidString).app")

        let first = AppIconFingerprint.make(forBundleURL: url)
        let second = AppIconFingerprint.make(forBundleURL: url)

        #expect(first == second)
        #expect(first.entries.isEmpty == false)
        #expect(first.entries.allSatisfy { !$0.exists })
    }
}

@Suite("AppIconInvalidationService", .serialized)
@MainActor
struct AppIconInvalidationServiceTests {
    private final class Harness {
        var bundleURL: URL
        var fingerprint: AppIconFingerprint
        var knownBundles: Set<String>
        var hasCachedIcon = false
        var invalidated: [String] = []
        var now = ContinuousClock.now

        init(bundleURL: URL) {
            self.bundleURL = bundleURL
            self.fingerprint = AppIconFingerprint.make(forBundleURL: bundleURL)
            self.knownBundles = ["com.example.dockytest"]
        }

        var dependencies: AppIconInvalidationService.Dependencies {
            AppIconInvalidationService.Dependencies(
                bundleURL: { [unowned self] _ in self.bundleURL },
                fingerprint: { [unowned self] _ in self.fingerprint },
                knownBundleIdentifiers: { [unowned self] in self.knownBundles },
                hasCachedIcon: { [unowned self] _ in self.hasCachedIcon },
                invalidate: { [unowned self] in self.invalidated.append($0) },
                now: { [unowned self] in self.now },
                throttle: .seconds(1)
            )
        }

        func advance(by duration: Duration) {
            now = now.advanced(by: duration)
        }
    }

    @Test("A changed fingerprint drops the cached icon once")
    func changedFingerprintInvalidates() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let harness = Harness(bundleURL: bundle.app)
        let service = AppIconInvalidationService(dependencies: harness.dependencies)

        service.handleWorkspaceChange(bundleIdentifier: nil)
        #expect(harness.invalidated.isEmpty, "first sighting only records the fingerprint")

        try Data().write(to: bundle.customIcon)
        harness.fingerprint = AppIconFingerprint.make(forBundleURL: bundle.app)
        harness.advance(by: .seconds(2))
        service.handleWorkspaceChange(bundleIdentifier: nil)

        #expect(harness.invalidated == ["com.example.dockytest"])

        harness.advance(by: .seconds(2))
        service.handleWorkspaceChange(bundleIdentifier: nil)
        #expect(harness.invalidated.count == 1, "an unchanged fingerprint does not invalidate again")
    }

    @Test("The first sighting drops an already-cached icon")
    func firstSightingWithCachedIconInvalidates() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let harness = Harness(bundleURL: bundle.app)
        harness.hasCachedIcon = true
        let service = AppIconInvalidationService(dependencies: harness.dependencies)

        service.handleWorkspaceChange(bundleIdentifier: nil)

        #expect(harness.invalidated == ["com.example.dockytest"])
    }

    @Test("The scan is throttled to one pass per interval")
    func throttleCoalescesScans() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let harness = Harness(bundleURL: bundle.app)
        let service = AppIconInvalidationService(dependencies: harness.dependencies)

        service.handleWorkspaceChange(bundleIdentifier: nil)

        try Data().write(to: bundle.customIcon)
        harness.fingerprint = AppIconFingerprint.make(forBundleURL: bundle.app)

        harness.advance(by: .milliseconds(400))
        service.handleWorkspaceChange(bundleIdentifier: nil)
        #expect(harness.invalidated.isEmpty, "inside the throttle window nothing is re-checked")

        harness.advance(by: .milliseconds(600))
        service.handleWorkspaceChange(bundleIdentifier: nil)
        #expect(harness.invalidated == ["com.example.dockytest"])
    }

    @Test("Every known bundle is scanned, not only the activated one")
    func scansAllKnownBundles() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let harness = Harness(bundleURL: bundle.app)
        harness.knownBundles = ["com.example.one", "com.example.two", "com.example.three"]
        let service = AppIconInvalidationService(dependencies: harness.dependencies)

        service.handleWorkspaceChange(bundleIdentifier: nil)
        #expect(harness.invalidated.isEmpty)

        try Data().write(to: bundle.customIcon)
        harness.fingerprint = AppIconFingerprint.make(forBundleURL: bundle.app)
        harness.advance(by: .seconds(2))
        service.handleWorkspaceChange(bundleIdentifier: nil)

        #expect(harness.invalidated == ["com.example.one", "com.example.three", "com.example.two"])
    }

    @Test("A fingerprint change is logged with its changed paths")
    func logsFingerprintChange() throws {
        let env = LogEnvironment(level: "debug")
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let harness = Harness(bundleURL: bundle.app)
        let service = AppIconInvalidationService(dependencies: harness.dependencies)

        service.handleWorkspaceChange(bundleIdentifier: nil)
        try Data().write(to: bundle.customIcon)
        harness.fingerprint = AppIconFingerprint.make(forBundleURL: bundle.app)
        harness.advance(by: .seconds(2))
        service.handleWorkspaceChange(bundleIdentifier: nil)

        let change = env.captured.first { $0.message.contains("icon fingerprint changed") }
        #expect(change?.category == "icons")
        #expect(change?.type == .debug)
        #expect(change?.message.contains("com.example.dockytest") == true)
        #expect(change?.message.contains("Icon") == true)
        #expect(env.captured.contains { $0.message.hasPrefix("icon fingerprint scan bundles=") })
    }
}

@Suite("IconCacheService invalidation", .serialized)
@MainActor
struct IconCacheServiceInvalidationTests {
    @Test("Invalidating a bundle removes its cached icon and bumps the revision")
    func invalidateEvictsBundleKeys() {
        let cache = IconCacheService()
        let bundleID = "com.example.docky.invalidation-test"

        _ = cache.icon(forBundleIdentifier: bundleID)
        #expect(cache.cachedIcon(forBundleIdentifier: bundleID) != nil)
        #expect(cache.cachedBundleIdentifiers.contains(bundleID))

        let revisionBefore = cache.revision
        cache.invalidate(bundleIdentifier: bundleID)

        #expect(cache.cachedIcon(forBundleIdentifier: bundleID) == nil)
        #expect(cache.revision == revisionBefore + 1)
        #expect(cache.cachedBundleIdentifiers.contains(bundleID), "the registry keeps watching the bundle")
    }

    @Test("Invalidation notifies observation, so a body re-renders and refetches")
    func invalidateNotifiesObservation() {
        let cache = IconCacheService()
        let bundleID = "com.example.docky.observation-test"

        _ = cache.icon(forBundleIdentifier: bundleID)

        var changes = 0
        withObservationTracking {
            _ = cache.icon(forBundleIdentifier: bundleID)
        } onChange: {
            changes += 1
        }

        cache.invalidate(bundleIdentifier: bundleID)
        #expect(changes == 1)
    }

    @Test("Preloaded bundle icons are evicted through the registry")
    func invalidateEvictsPreloadedIcon() throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let cache = IconCacheService()
        let bundleID = "com.example.docky.preload-test"

        cache.preloadIcon(forBundleIdentifier: bundleID, fileURL: bundle.app)
        #expect(cache.cachedIcon(forBundleIdentifier: bundleID) != nil)

        cache.invalidate(bundleIdentifier: bundleID)
        #expect(cache.cachedIcon(forBundleIdentifier: bundleID) == nil)
    }

    @Test("Invalidating an unknown bundle only bumps the revision")
    func invalidateUnknownBundleIsSafe() {
        let cache = IconCacheService()
        let revisionBefore = cache.revision

        cache.invalidate(bundleIdentifier: "com.example.docky.never-cached")

        #expect(cache.revision == revisionBefore + 1)
    }
}
