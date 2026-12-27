//
//  AppFolderPreviewLabels.swift
//  Docky
//
//  Pure text formatting for the tiny app-name labels in the dock folder
//  preview grid. Kept separate so truncation is unit-testable without SwiftUI.
//

import Foundation

enum AppFolderPreviewLabels {
    /// Trims whitespace and truncates to `maxCharacters` with an ellipsis so a
    /// long app name stays legible inside a folder preview cell.
    static func formatted(_ name: String, maxCharacters: Int = 14) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxCharacters > 0 else { return "" }
        guard trimmed.count > maxCharacters else { return trimmed }
        return String(trimmed.prefix(maxCharacters)) + "…"
    }
}
