//
//  AppIconsOtherAppsModel.swift
//  Docky
//
//  State for the App Icons "Other Apps" section: loading, empty, no match,
//  rows, filtering and paging. Kept independent of the view so all states
//  can be exercised headlessly.
//

import Foundation

struct AppIconsOtherAppsModel {
    static let initialVisibleCount = 25
    static let pageSize = 25

    private(set) var entries: [AppIconSettingsEntry] = []
    private(set) var isLoaded = false
    private(set) var visibleLimit = initialVisibleCount
    var query = ""

    enum State: Equatable {
        case loading
        case empty
        case noMatches
        case rows
    }

    var state: State {
        guard isLoaded else { return .loading }
        guard !entries.isEmpty else { return .empty }
        return filtered.isEmpty ? .noMatches : .rows
    }

    var filtered: [AppIconSettingsEntry] {
        AppIconsFilter.filtered(entries, query: query)
    }

    var visible: [AppIconSettingsEntry] {
        AppIconsFilter.visible(filtered, limit: visibleLimit)
    }

    var hasMore: Bool {
        filtered.count > visible.count
    }

    var remaining: Int {
        max(0, filtered.count - visible.count)
    }

    mutating func update(entries: [AppIconSettingsEntry]) {
        self.entries = entries
        isLoaded = true
        visibleLimit = Self.initialVisibleCount
    }

    mutating func showMore() {
        visibleLimit += Self.pageSize
    }

    mutating func resetPaging() {
        visibleLimit = Self.initialVisibleCount
    }
}
