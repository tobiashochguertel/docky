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

    @Test("Folder preview labels are independent from opened-folder labels")
    func labelsChangeRenderedFolderTile() async throws {
        let preferences = DockyPreferences.shared
        let originalFolderLabels = preferences.showsAppFolderLabels
        let originalPreviewLabels = preferences.showsAppFolderPreviewLabels
        defer {
            preferences.showsAppFolderLabels = originalFolderLabels
            preferences.showsAppFolderPreviewLabels = originalPreviewLabels
        }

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

        func render(folderLabels: Bool, previewLabels: Bool) async -> Data? {
            preferences.showsAppFolderLabels = folderLabels
            preferences.showsAppFolderPreviewLabels = previewLabels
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

        let plain = try #require(await render(folderLabels: false, previewLabels: false))
        let openedOnly = try #require(await render(folderLabels: true, previewLabels: false))
        let previewLabeled = try #require(await render(folderLabels: false, previewLabels: true))
        #expect(!plain.isEmpty)
        #expect(!openedOnly.isEmpty)
        #expect(!previewLabeled.isEmpty)
        #expect(plain == openedOnly, "opened-folder labels must not change the dock folder tile preview")
        #expect(plain != previewLabeled, "preview labels on should paint a different folder preview")
    }
}
