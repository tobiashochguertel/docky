//
//  AppIconsFilterTests.swift
//  DockyTests
//

import Testing
@testable import Docky

@Suite("App Icons filter")
struct AppIconsFilterTests {
    private let entries = [
        AppIconSettingsEntry(
            bundleIdentifier: "com.apple.Calculator",
            displayName: "Calculator",
            subtitle: "com.apple.Calculator"
        ),
        AppIconSettingsEntry(
            bundleIdentifier: "com.apple.Preview",
            displayName: "Preview",
            subtitle: "com.apple.Preview"
        ),
        AppIconSettingsEntry(
            bundleIdentifier: "com.sergey-gerasimenko.Command-Tab-Plus-2",
            displayName: "Command-Tab Plus 2",
            subtitle: "com.sergey-gerasimenko.Command-Tab-Plus-2"
        ),
    ]

    @Test("Empty and whitespace queries keep every row")
    func emptyQuery() {
        #expect(AppIconsFilter.filtered(entries, query: "").count == entries.count)
        #expect(AppIconsFilter.filtered(entries, query: "   ").count == entries.count)
    }

    @Test("Display names match case-insensitively and trim whitespace")
    func displayNameMatch() {
        let matches = AppIconsFilter.filtered(entries, query: "  CALCULATOR ")
        #expect(matches.map(\.displayName) == ["Calculator"])
    }

    @Test("Bundle identifiers match")
    func bundleIdentifierMatch() {
        let matches = AppIconsFilter.filtered(entries, query: "com.apple.prev")
        #expect(matches.map(\.displayName) == ["Preview"])
    }

    @Test("A query with no matches returns no rows")
    func noMatches() {
        #expect(AppIconsFilter.filtered(entries, query: "definitely-not-installed").isEmpty)
    }

    @Test("Paging limits visible rows without dropping the matches")
    func paging() {
        #expect(AppIconsFilter.visible(entries, limit: 2).map(\.displayName) == ["Calculator", "Preview"])
        #expect(AppIconsFilter.visible(entries, limit: 0).isEmpty)
        #expect(AppIconsFilter.visible(entries, limit: 10).count == entries.count)
    }
}
