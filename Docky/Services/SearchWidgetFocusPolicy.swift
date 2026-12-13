//
//  SearchWidgetFocusPolicy.swift
//  Docky
//
//  The key-window contract for the inline search field: while the field is
//  focused the dock panel may become key so SwiftUI receives keystrokes; when
//  it loses focus the same panel resigns, even if the pointer moved to another
//  display in between. Extracted from the view so it can be tested headlessly.
//

import AppKit

@MainActor
struct SearchWidgetFocusPolicy {
    enum Action: Equatable {
        case makeKey(MainWindow)
        case resignKey(MainWindow)
        case none

        static func == (lhs: Action, rhs: Action) -> Bool {
            switch (lhs, rhs) {
            case (.none, .none):
                true
            case let (.makeKey(lhs), .makeKey(rhs)):
                lhs === rhs
            case let (.resignKey(lhs), .resignKey(rhs)):
                lhs === rhs
            default:
                false
            }
        }
    }

    private(set) var focusedPanel: MainWindow?

    mutating func handle(focused: Bool, interaction: MainWindow?) -> Action {
        MainWindow.allowsKeyWindow = focused
        if focused {
            focusedPanel = interaction
            return interaction.map(Action.makeKey) ?? .none
        }
        guard let panel = focusedPanel else { return .none }
        focusedPanel = nil
        return .resignKey(panel)
    }
}
