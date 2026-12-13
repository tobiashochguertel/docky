//
//  AppFolderReorderTests.swift
//  DockyTests
//

import CoreGraphics
import Testing
@testable import Docky

@Suite("App folder order")
struct AppFolderOrderTests {
    private let ids = ["a", "b", "c", "d"]

    @Test("Moving forward removes first, then inserts at the target")
    func moveForward() {
        #expect(AppFolderOrder.moving(ids, moving: "a", toIndex: 2) == ["b", "c", "a", "d"])
    }

    @Test("Moving backward inserts at the absolute index")
    func moveBackward() {
        #expect(AppFolderOrder.moving(ids, moving: "d", toIndex: 1) == ["a", "d", "b", "c"])
    }

    @Test("The target index is clamped to the post-removal bounds")
    func clamps() {
        #expect(AppFolderOrder.moving(ids, moving: "a", toIndex: 99) == ["b", "c", "d", "a"])
        #expect(AppFolderOrder.moving(ids, moving: "d", toIndex: -3) == ["d", "a", "b", "c"])
    }

    @Test("An unknown item yields no change")
    func unknown() {
        #expect(AppFolderOrder.moving(ids, moving: "z", toIndex: 1) == nil)
    }

    @Test("A move that keeps the order is a no-op result")
    func unchanged() {
        #expect(AppFolderOrder.moving(ids, moving: "b", toIndex: 1) == ids)
    }
}

@Suite("App folder reorder insertion")
struct AppFolderReorderTests {
    private let apps = ["a", "b", "c"]
    private let frames: [String: CGRect] = [
        "a": CGRect(x: 0, y: 0, width: 100, height: 100),
        "b": CGRect(x: 100, y: 0, width: 100, height: 100),
        "c": CGRect(x: 0, y: 100, width: 100, height: 100),
    ]

    @Test("The leading half inserts before the hit cell")
    func leadingHalf() {
        #expect(
            AppFolderReorder.insertionIndex(
                apps: apps,
                cellFrames: frames,
                location: CGPoint(x: 110, y: 50),
                dragged: "c"
            ) == 1
        )
    }

    @Test("The trailing half inserts after the hit cell")
    func trailingHalf() {
        #expect(
            AppFolderReorder.insertionIndex(
                apps: apps,
                cellFrames: frames,
                location: CGPoint(x: 190, y: 50),
                dragged: "c"
            ) == 2
        )
    }

    @Test("A location outside the cells snaps to the nearest cell")
    func nearestCell() {
        #expect(
            AppFolderReorder.insertionIndex(
                apps: apps,
                cellFrames: frames,
                location: CGPoint(x: 1000, y: -200),
                dragged: "c"
            ) == 2
        )
    }

    @Test("A drag below every row lands at the end")
    func belowRows() {
        #expect(
            AppFolderReorder.insertionIndex(
                apps: apps,
                cellFrames: frames,
                location: CGPoint(x: 50, y: 900),
                dragged: "a"
            ) == 2
        )
    }

    @Test("An empty folder uses index zero")
    func empty() {
        #expect(
            AppFolderReorder.insertionIndex(
                apps: [],
                cellFrames: [:],
                location: .zero,
                dragged: "a"
            ) == 0
        )
    }
}
