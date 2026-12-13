//
//  AppIconsOtherAppsModelTests.swift
//  DockyTests
//

import Testing
@testable import Docky

@Suite("App Icons Other Apps model")
struct AppIconsOtherAppsModelTests {
    private func entry(_ index: Int) -> AppIconSettingsEntry {
        AppIconSettingsEntry(
            bundleIdentifier: "com.example.app\(index)",
            displayName: "App \(index)",
            subtitle: "com.example.app\(index)"
        )
    }

    @Test("A fresh model is loading")
    func loading() {
        #expect(AppIconsOtherAppsModel().state == .loading)
    }

    @Test("No entries after a load is empty")
    func empty() {
        var model = AppIconsOtherAppsModel()
        model.update(entries: [])
        #expect(model.state == .empty)
    }

    @Test("Entries with no query are rows")
    func rows() {
        var model = AppIconsOtherAppsModel()
        model.update(entries: [entry(1), entry(2)])
        #expect(model.state == .rows)
        #expect(model.visible.count == 2)
    }

    @Test("A non-matching query is noMatches and still keeps entries")
    func noMatches() {
        var model = AppIconsOtherAppsModel()
        model.update(entries: [entry(1)])
        model.query = "Calculator"
        #expect(model.state == .noMatches)
        #expect(model.entries.count == 1)
    }

    @Test("Paging shows more and resets the limit")
    func paging() {
        var model = AppIconsOtherAppsModel()
        model.update(entries: (0..<120).map(entry))
        #expect(model.visible.count == AppIconsOtherAppsModel.initialVisibleCount)
        #expect(model.hasMore)
        #expect(model.remaining == 120 - AppIconsOtherAppsModel.initialVisibleCount)

        model.showMore()
        #expect(
            model.visible.count
                == AppIconsOtherAppsModel.initialVisibleCount + AppIconsOtherAppsModel.pageSize
        )

        model.resetPaging()
        #expect(model.visible.count == AppIconsOtherAppsModel.initialVisibleCount)
    }
}
