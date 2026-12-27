//
//  AppFolderPreviewLabelTests.swift
//  DockyTests
//
//  Covers the folder preview label formatter and the render-level contract
//  that turning labels on changes what the dock folder tile paints.
//

import AppKit
import SwiftUI
import Testing
@testable import Docky

@Suite("App folder preview labels")
@MainActor
struct AppFolderPreviewLabelTests {
    @Test("Short names pass through trimmed")
    func shortNames() {
        #expect(AppFolderPreviewLabels.formatted("  Mail  ") == "Mail")
        #expect(AppFolderPreviewLabels.formatted("Notes") == "Notes")
    }

    @Test("Long names truncate with an ellipsis inside the limit")
    func longNamesTruncate() {
        let name = "Visual Studio Code"
        let formatted = AppFolderPreviewLabels.formatted(name, maxCharacters: 10)
        #expect(formatted == "Visual Stu…")
        #expect(formatted.count == 11)
        #expect(AppFolderPreviewLabels.formatted(name, maxCharacters: 0) == "")
    }

    @Test("Labeling changes the rendered dock folder tile")
    func labelsChangeRenderedFolderTile() async throws {
        let preferences = DockyPreferences.shared
        let original = preferences.showsAppFolderLabels
        defer { preferences.showsAppFolderLabels = original }

        let folder = AppFolderTile(
            identifier: "preview-label-test",
            displayName: "Work",
            apps: [
                AppTile(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
                AppTile(bundleIdentifier: "com.apple.mail", displayName: "Mail"),
                AppTile(bundleIdentifier: "com.apple.Notes", displayName: "Notes"),
                AppTile(bundleIdentifier: "com.apple.Preview", displayName: "Preview"),
            ]
        )

        func render(labels: Bool) async -> Data? {
            preferences.showsAppFolderLabels = labels
            let view = AppFolderTileView(
                tile: folder,
                cornerRadius: 16,
                suppressesGroupedOpenedBackdrop: true
            )
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(x: 0, y: 0, width: 96, height: 96)
            hosting.appearance = NSAppearance(named: .darkAqua)
            hosting.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            hosting.layoutSubtreeIfNeeded()
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            return rep.representation(using: .png, properties: [:])
        }

        let plain = try #require(await render(labels: false))
        let labeled = try #require(await render(labels: true))
        #expect(!plain.isEmpty)
        #expect(!labeled.isEmpty)
        #expect(plain != labeled, "labels on should paint a different folder preview")
    }
}
