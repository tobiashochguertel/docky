//
//  FolderPopoverMatrixTests.swift
//  DockyTests
//
//  Renders the real app-folder popover at 56/96/128 pt with labels above and
//  below into one contact sheet, so the static part of the folder matrix is
//  repeatable without a pointer. Opt-in because it changes the folder icon
//  size and label placement for the duration of the run:
//
//    defaults write gt.quintero.Docky docky.runFolderMatrix -bool YES
//    mise run docky:folder-matrix
//

import AppKit
import SwiftUI
import Testing
@testable import Docky

@Suite(
    "Folder popover matrix",
    .enabled(if: UserDefaults.standard.bool(forKey: "docky.runFolderMatrix"))
)
@MainActor
struct FolderPopoverMatrixTests {
    private static let sizes: [CGFloat] = [56, 96, 128]

    @Test("Every icon size renders with labels above and below")
    func matrix() async throws {
        let preferences = DockyPreferences.shared
        let originalSize = preferences.appFolderIconSize
        let originalLabels = preferences.showsAppFolderLabels
        let originalPlacement = preferences.folderTileLabelPlacement
        let originalShared = preferences.usesSharedTileLabelStyle
        defer {
            preferences.appFolderIconSize = originalSize
            preferences.showsAppFolderLabels = originalLabels
            preferences.folderTileLabelPlacement = originalPlacement
            preferences.usesSharedTileLabelStyle = originalShared
        }
        preferences.showsAppFolderLabels = true
        preferences.usesSharedTileLabelStyle = false

        var rendered: [(label: String, rep: NSBitmapImageRep)] = []
        for placement in [TileLabelPlacement.above, .below] {
            preferences.folderTileLabelPlacement = placement
            for size in Self.sizes {
                preferences.appFolderIconSize = size
                let rep = try #require(
                    await render(size: size, placement: placement),
                    "no bitmap at \(size) \(placement)"
                )
                rendered.append(("\(Int(size)) pt · \(placement)", rep))
            }
        }

        let pngs = try rendered.map { try #require($0.rep.representation(using: .png, properties: [:])) }
        for index in pngs.indices where index > 0 {
            #expect(pngs[index] != pngs[index - 1], "\(rendered[index].label) rendered identically to the previous cell")
        }

        let sheet = try #require(ContactSheet.compose(rendered, columns: 3))
        let url = Self.outputURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try sheet.write(to: url)
        print("folder popover matrix: \(url.path)")
    }

    private static var outputURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Logs/Docky", directoryHint: .isDirectory)
            .appending(path: "folder-popover-matrix.png", directoryHint: .notDirectory)
    }

    private func render(size: CGFloat, placement: TileLabelPlacement) async -> NSBitmapImageRep? {
        let apps = [
            AppTile(bundleIdentifier: "com.apple.Safari", displayName: "Safari"),
            AppTile(bundleIdentifier: "com.apple.mail", displayName: "Mail"),
            AppTile(bundleIdentifier: "com.apple.Notes", displayName: "Notes"),
            AppTile(bundleIdentifier: "com.apple.Preview", displayName: "Preview"),
            AppTile(bundleIdentifier: "com.apple.iCal", displayName: "Calendar"),
            AppTile(bundleIdentifier: "com.apple.systempreferences", displayName: "System Settings"),
            AppTile(bundleIdentifier: "com.apple.finder", displayName: "Finder"),
            AppTile(bundleIdentifier: "com.apple.ActivityMonitor", displayName: "Activity Monitor"),
            AppTile(bundleIdentifier: "com.apple.DiskUtility", displayName: "Disk Utility"),
        ]
        let tile = AppFolderTile(identifier: "matrix", displayName: "Probe Folder", apps: apps)
        let metrics = AppFolderPopoverView.Metrics(
            iconSize: size,
            labelFontSize: DockyPreferences.shared.tileLabelStyle(for: .folder).fontSize,
            showsLabels: true
        )
        let content = metrics.size(forAppCount: apps.count)
        let hosting = NSHostingView(
            rootView: AppFolderPopoverView(
                tile: tile,
                tileID: "matrix",
                isPresented: .constant(true),
                onPopoverSizeChange: { _ in }
            )
        )
        hosting.frame = NSRect(
            x: 0,
            y: 0,
            width: content.width + 24,
            height: content.height + 24
        )
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(350))
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            return nil
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return rep
    }
}
