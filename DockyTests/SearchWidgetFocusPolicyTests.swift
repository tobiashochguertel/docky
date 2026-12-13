//
//  SearchWidgetFocusPolicyTests.swift
//  DockyTests
//

import AppKit
import Testing
@testable import Docky

@Suite("Search widget focus")
@MainActor
struct SearchWidgetFocusPolicyTests {
    @Test("Focusing makes the interaction panel key")
    func focus() {
        let panel = MainWindowFactory.make(ownsOverlays: true)
        defer { panel.close() }
        var policy = SearchWidgetFocusPolicy()
        let action = policy.handle(focused: true, interaction: panel)
        #expect(action == .makeKey(panel))
        #expect(policy.focusedPanel === panel)
        #expect(MainWindow.allowsKeyWindow)
        MainWindow.allowsKeyWindow = false
    }

    @Test("Losing focus resigns the same panel even if the pointer moved")
    func blurResignsOriginalPanel() {
        let focused = MainWindowFactory.make(ownsOverlays: true)
        let other = MainWindowFactory.make(ownsOverlays: false)
        defer {
            focused.close()
            other.close()
        }
        var policy = SearchWidgetFocusPolicy()
        _ = policy.handle(focused: true, interaction: focused)
        let action = policy.handle(focused: false, interaction: other)
        #expect(action == .resignKey(focused))
        #expect(policy.focusedPanel == nil)
        #expect(MainWindow.allowsKeyWindow == false)
    }

    @Test("Losing focus without a focused panel does nothing")
    func blurWithoutFocus() {
        var policy = SearchWidgetFocusPolicy()
        #expect(policy.handle(focused: false, interaction: nil) == .none)
        #expect(MainWindow.allowsKeyWindow == false)
    }

    @Test("Focus without a panel still enables key eligibility")
    func focusWithoutPanel() {
        var policy = SearchWidgetFocusPolicy()
        #expect(policy.handle(focused: true, interaction: nil) == .none)
        #expect(MainWindow.allowsKeyWindow)
        MainWindow.allowsKeyWindow = false
    }
}
