//
//  IconRepaintTests.swift
//  DockyTests
//
//  Automates the live-repaint contract: an on-disk icon change invalidates the
//  cached image and the reloaded image is visibly different. Combined with the
//  existing revision/observation tests, this covers the dock tile repaint
//  without moving the pointer or touching the real dock.
//

import AppKit
import Testing
@testable import Docky

@Suite("Icon repaint", .serialized)
@MainActor
struct IconRepaintTests {
    @Test("An on-disk icon change invalidates and repaints a different image")
    func repaintsAfterChange() async throws {
        let bundle = try makeTestBundle()
        defer { removeTestBundle(bundle) }
        let bundleIdentifier = "com.example.dockytest.repaint"
        let cache = IconCacheService.shared

        let redSet = NSWorkspace.shared.setIcon(swatch(.systemRed), forFile: bundle.app.path)
        #expect(redSet, "could not write the first custom icon")
        cache.invalidate(bundleIdentifier: bundleIdentifier)
        let first = await cache.loadIconAsync(
            forBundleIdentifier: bundleIdentifier,
            fileURL: bundle.app
        )
        let firstPNG = pngData(first)
        let revisionBefore = cache.revision

        let service = AppIconInvalidationService(
            dependencies: AppIconInvalidationService.Dependencies(
                bundleURL: { _ in bundle.app },
                fingerprint: { AppIconFingerprint.make(forBundleURL: $0) },
                knownBundleIdentifiers: { [bundleIdentifier] },
                hasCachedIcon: { cache.cachedIcon(forBundleIdentifier: $0) != nil },
                invalidate: { cache.invalidate(bundleIdentifier: $0) },
                now: { .now },
                throttle: .zero
            )
        )
        service.prime([bundleIdentifier])

        let blueSet = NSWorkspace.shared.setIcon(swatch(.systemBlue), forFile: bundle.app.path)
        #expect(blueSet, "could not write the second custom icon")
        service.handleWorkspaceChange(bundleIdentifier: bundleIdentifier)

        #expect(cache.revision > revisionBefore, "invalidation did not bump the revision")

        let second = await cache.loadIconAsync(
            forBundleIdentifier: bundleIdentifier,
            fileURL: bundle.app
        )
        let secondPNG = pngData(second)
        #expect(firstPNG != nil)
        #expect(secondPNG != nil)
        #expect(firstPNG != secondPNG, "the repainted icon is pixel-identical")
    }

    private func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
    }

    private func pngData(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .png, properties: [:])
    }
}
