//
//  AppIconsFilter.swift
//  Docky
//
//  Pure search and paging for the App Icons "Other Apps" list. Keeping it out
//  of the view lets the filtering contract run headlessly.
//

import Foundation

enum AppIconsFilter {
    static func filtered(
        _ entries: [AppIconSettingsEntry],
        query: String
    ) -> [AppIconSettingsEntry] {
        let normalized = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedLowercase
        guard !normalized.isEmpty else { return entries }
        return entries.filter {
            $0.displayName.localizedLowercase.contains(normalized)
                || $0.bundleIdentifier.localizedLowercase.contains(normalized)
        }
    }

    static func visible(
        _ entries: [AppIconSettingsEntry],
        limit: Int
    ) -> [AppIconSettingsEntry] {
        guard limit > 0 else { return [] }
        return Array(entries.prefix(limit))
    }
}
