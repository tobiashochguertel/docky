//
//  MainWindowFactoryTests.swift
//  DockyTests
//

import AppKit
import Testing
@testable import Docky

@Suite("Main window factory")
@MainActor
struct MainWindowFactoryTests {
    @Test("An owner panel is a nonactivating panel with a container content view")
    func ownerPanel() {
        let window = MainWindowFactory.make(ownsOverlays: true)
        defer { window.close() }

        #expect(window.ownsOverlays)
        #expect(window.styleMask.contains(.nonactivatingPanel))
        #expect(window.contentView is MainWindowContainerView)
        #expect(window.tabbingMode == .disallowed)
        #expect(window.isRestorable == false)
        #expect(window.isReleasedWhenClosed == false)
        #expect(window.backgroundColor == .clear)
        #expect(window.isOpaque == false)
    }

    @Test("An extra panel does not own overlays")
    func extraPanel() {
        let window = MainWindowFactory.make(ownsOverlays: false)
        defer { window.close() }

        #expect(window.ownsOverlays == false)
        #expect(window.contentView is MainWindowContainerView)
    }

    @Test("Every call builds a distinct window")
    func distinctWindows() {
        let first = MainWindowFactory.make(ownsOverlays: false)
        let second = MainWindowFactory.make(ownsOverlays: false)
        defer {
            first.close()
            second.close()
        }
        #expect(first !== second)
    }

    @Test("Panels no longer come from a nib")
    func noNib() {
        #expect(Bundle.main.path(forResource: "MainWindow", ofType: "nib") == nil)
    }
}
