//
//  DockBehaviorPreferencesTests.swift
//  DockyTests
//
//  Covers the opt-in background-process preference and the shared folder
//  label preference defaults/persistence/reset. Uses a scratch UserDefaults
//  suite per test so the real Docky preferences are never touched.
//

import Foundation
import Testing
@testable import Docky

@Suite("Dock behavior preferences", .serialized)
@MainActor
struct DockBehaviorPreferencesTests {
    private func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "DockyTests.DockBehaviorPreferences.\(UUID().uuidString)")!
    }

    @Test("Background process opt-in defaults off")
    func backgroundProcessesDefaultOff() {
        let preferences = DockyPreferences(defaults: scratchDefaults())
        #expect(preferences.showsBackgroundProcessApps == false)
    }

    @Test("Background process opt-in persists and resets")
    func backgroundProcessesPersistAndReset() {
        let defaults = scratchDefaults()
        let preferences = DockyPreferences(defaults: defaults)
        preferences.showsBackgroundProcessApps = true
        #expect(defaults.bool(forKey: "docky.showsBackgroundProcessApps") == true)
        #expect(DockyPreferences(defaults: defaults).showsBackgroundProcessApps == true)

        preferences.resetBehaviorToDefaults()
        #expect(preferences.showsBackgroundProcessApps == false)

        preferences.showsBackgroundProcessApps = true
        preferences.resetToDefaults()
        #expect(preferences.showsBackgroundProcessApps == false)
    }

    @Test("Folder app-name labels stay opt-in and reset with appearance")
    func folderLabelsOptIn() {
        let defaults = scratchDefaults()
        let preferences = DockyPreferences(defaults: defaults)
        #expect(preferences.showsAppFolderLabels == false)
        #expect(preferences.showsAppFolderPreviewLabels == false)

        preferences.showsAppFolderLabels = true
        preferences.showsAppFolderPreviewLabels = true
        #expect(DockyPreferences(defaults: defaults).showsAppFolderLabels == true)
        #expect(DockyPreferences(defaults: defaults).showsAppFolderPreviewLabels == true)

        preferences.resetAppearanceToDefaults()
        #expect(preferences.showsAppFolderLabels == false)
        #expect(preferences.showsAppFolderPreviewLabels == false)
    }
}
