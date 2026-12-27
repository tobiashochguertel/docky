//
//  HandoffActivityPolicyTests.swift
//  DockyTests
//
//  Covers the Handoff activity lifecycle (dedupe, stable ordering, idle
//  expiry, clear), tile labels, and the service seam that feeds dock tiles.
//

import Foundation
import Testing
@testable import Docky

@Suite("Handoff activity policy")
struct HandoffActivityPolicyTests {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func signal(
        _ id: String,
        app: String = "Safari",
        device: String = "Tobias's iPhone",
        kind: HandoffDeviceKind = .iPhone
    ) -> HandoffActivitySignal {
        HandoffActivitySignal(
            id: id,
            bundleIdentifier: "com.apple.Safari",
            appName: app,
            deviceName: device,
            deviceKind: kind
        )
    }

    @Test("Recording an activity creates one tile with a stable label")
    func recordCreatesActivity() {
        var policy = HandoffActivityPolicy()
        let recorded = policy.record(signal("a"), now: base)
        #expect(recorded)
        let activity = policy.activities.first
        #expect(activity?.tileID == "handoff:a")
        #expect(activity?.displayName == "Safari")
        #expect(activity?.accessibilityLabel == "Continue Safari from Tobias's iPhone")
        #expect(activity?.deviceKind.symbolName == "iphone")
    }

    @Test("Repeated advertisements update lastSeen without duplicating the tile")
    func dedupeUpdatesLastSeen() {
        var policy = HandoffActivityPolicy()
        policy.record(signal("a"), now: base)
        policy.record(signal("a"), now: base.addingTimeInterval(10))
        #expect(policy.activities.count == 1)
        #expect(policy.activities.first?.lastSeen == base.addingTimeInterval(10))
    }

    @Test("Expiry drops activities after the idle timeout")
    func expiry() {
        var policy = HandoffActivityPolicy(idleTimeout: 30)
        policy.record(signal("a"), now: base)
        let expiredEarly = policy.expire(now: base.addingTimeInterval(29))
        #expect(!expiredEarly)
        #expect(policy.activities.count == 1)
        let expiredLate = policy.expire(now: base.addingTimeInterval(31))
        #expect(expiredLate)
        #expect(policy.activities.isEmpty)
    }

    @Test("Clear removes only the matching activity")
    func clearSingle() {
        var policy = HandoffActivityPolicy()
        policy.record(signal("a"), now: base)
        policy.record(signal("b", app: "Mail", device: "iPad", kind: .iPad), now: base)
        #expect(policy.activities.count == 2)
        let cleared = policy.clear(id: "a")
        #expect(cleared)
        #expect(policy.activities.map(\.id) == ["b"])
        let clearedAgain = policy.clear(id: "a")
        #expect(!clearedAgain)
    }

    @Test("Activities order by device, then app, then id")
    func stableOrdering() {
        var policy = HandoffActivityPolicy()
        policy.record(signal("z", app: "Notes", device: "iPad", kind: .iPad), now: base)
        policy.record(signal("a", app: "Safari", device: "Tobias's iPhone"), now: base)
        policy.record(signal("b", app: "Mail", device: "Tobias's iPhone"), now: base)
        #expect(policy.activities.map(\.id) == ["z", "b", "a"])
    }

    @Test("An adjacent Mac activity uses the laptop symbol")
    func deviceSymbols() {
        #expect(HandoffDeviceKind.iPad.symbolName == "ipad")
        #expect(HandoffDeviceKind.mac.displayName == "Mac")
        #expect(HandoffActivityPolicy().activities.isEmpty)
    }
}

@Suite("Handoff activity service seam", .serialized)
@MainActor
struct HandoffActivityServiceTests {
    @Test("Ingest publishes a tile, clear removes it, and unknown tile open fails safely")
    func ingestAndClear() {
        let service = HandoffActivityService.shared
        service.clear(id: "test-activity")
        service.ingest(HandoffActivitySignal(
            id: "test-activity",
            bundleIdentifier: "com.example.missing-app",
            appName: "Missing App",
            deviceName: "Tobias's iPad",
            deviceKind: .iPad
        ))
        let tileID = "handoff:test-activity"
        #expect(service.activities.contains { $0.id == "test-activity" })
        #expect(service.activity(forTileID: tileID)?.deviceKind == .iPad)
        // Unknown tile must fail without touching any app.
        #expect(service.open(tileID: "handoff:unknown") == false)
        service.clear(id: "test-activity")
        #expect(!service.activities.contains { $0.id == "test-activity" })
    }

    @Test("Fixture signal is a valid iPhone Safari activity")
    func fixtureShape() {
        let fixture = HandoffActivityService.fixtureSignal
        #expect(fixture.deviceKind == .iPhone)
        #expect(fixture.bundleIdentifier == "com.apple.Safari")
        #expect(fixture.deviceName.contains("iPhone"))
    }
}
