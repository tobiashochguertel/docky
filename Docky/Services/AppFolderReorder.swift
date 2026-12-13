//
//  AppFolderReorder.swift
//  Docky
//
//  Pure ordering rules for the app-folder popover: where a dragged cell will
//  land, and how the stored order changes. Kept out of the view and TileStore
//  so the drag contract can be tested without gestures or a real popover.
//

import CoreGraphics

enum AppFolderOrder {
    /// Moves `moving` to `targetIndex` in the post-removal coordinate space.
    /// Returns nil when the item is not in the list.
    static func moving(
        _ identifiers: [String],
        moving: String,
        toIndex targetIndex: Int
    ) -> [String]? {
        guard let currentIndex = identifiers.firstIndex(of: moving) else { return nil }
        var result = identifiers
        result.remove(at: currentIndex)
        let clamped = max(0, min(targetIndex, result.count))
        result.insert(moving, at: clamped)
        return result
    }
}

enum AppFolderReorder {
    /// Maps a cursor location to the post-removal insertion index. Excludes
    /// the dragged cell, prefers a direct hit, falls back to the nearest cell,
    /// and uses the leading/trailing half to insert before/after it.
    static func insertionIndex(
        apps: [String],
        cellFrames: [String: CGRect],
        location: CGPoint,
        dragged: String
    ) -> Int {
        guard !apps.isEmpty else { return 0 }

        var directHit: (index: Int, frame: CGRect)?
        var nearestHit: (index: Int, frame: CGRect, distance: CGFloat)?

        for (index, app) in apps.enumerated() {
            guard app != dragged, let frame = cellFrames[app] else { continue }
            if frame.contains(location) {
                directHit = (index, frame)
                break
            }
            let distance = hypot(location.x - frame.midX, location.y - frame.midY)
            if nearestHit == nil || distance < nearestHit!.distance {
                nearestHit = (index, frame, distance)
            }
        }

        let hit = directHit ?? nearestHit.map { (index: $0.index, frame: $0.frame) }
        guard let hit else { return max(0, apps.count - 1) }
        let insertion = location.x < hit.frame.midX ? hit.index : hit.index + 1
        return max(0, min(insertion, apps.count - 1))
    }
}
