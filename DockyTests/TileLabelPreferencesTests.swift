//
//  TileLabelPreferencesTests.swift
//  DockyTests
//
//  Covers the tile/folder label typography and light/dark color preferences,
//  plus the shared font and color resolvers used by every label surface.
//

import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Docky

@Suite("Tile label preferences", .serialized)
@MainActor
struct TileLabelPreferencesTests {
    private func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "DockyTests.TileLabelPreferences.\(UUID().uuidString)")!
    }

    @Test("Typography preferences default to the previous label look")
    func typographyDefaults() {
        let preferences = DockyPreferences(defaults: scratchDefaults())
        #expect(preferences.tileLabelFontFamily == "")
        #expect(preferences.tileLabelFontWeight == .medium)
        #expect(preferences.tileLabelItalic == false)
        #expect(preferences.tileLabelFontSize == 11)
        #expect(preferences.tileLabelLightColor == nil)
        #expect(preferences.tileLabelDarkColor == nil)
        #expect(preferences.usesSharedTileLabelStyle == true)
        #expect(preferences.folderTileLabelFontFamily == "")
        #expect(preferences.folderTileLabelFontWeight == .medium)
        #expect(preferences.folderTileLabelItalic == false)
        #expect(preferences.folderTileLabelFontSize == 11)
        #expect(preferences.folderTileLabelLightColor == nil)
        #expect(preferences.folderTileLabelDarkColor == nil)
    }

    @Test("Folders can inherit the dock label style or keep an independent style")
    func sharedAndSeparateFolderStyles() {
        let defaults = scratchDefaults()
        let preferences = DockyPreferences(defaults: defaults)
        preferences.tileLabelPlacement = .above
        preferences.tileLabelFontFamily = "Helvetica Neue"
        preferences.tileLabelFontWeight = .bold
        preferences.tileLabelItalic = true
        preferences.tileLabelFontSize = 18
        preferences.tileLabelLightColor = DockColor(red: 0.2, green: 0.3, blue: 0.4)
        preferences.tileLabelDarkColor = DockColor(red: 0.8, green: 0.7, blue: 0.6)

        let dockStyle = preferences.dockTileLabelStyle
        #expect(preferences.tileLabelStyle(for: .folder) == dockStyle)

        preferences.usesSharedTileLabelStyle = false
        preferences.copyDockTileLabelStyleToFolder()
        #expect(preferences.tileLabelStyle(for: .folder) == dockStyle)

        preferences.folderTileLabelPlacement = .trailing
        preferences.folderTileLabelFontFamily = ""
        preferences.folderTileLabelFontWeight = .regular
        preferences.folderTileLabelItalic = false
        preferences.folderTileLabelFontSize = 9
        preferences.folderTileLabelLightColor = DockColor(red: 0.1, green: 0.1, blue: 0.1)
        preferences.folderTileLabelDarkColor = DockColor(red: 0.9, green: 0.9, blue: 0.9)

        let folderStyle = preferences.tileLabelStyle(for: .folder)
        #expect(folderStyle != dockStyle)
        #expect(preferences.tileLabelStyle(for: .dock) == dockStyle)

        preferences.usesSharedTileLabelStyle = true
        #expect(preferences.tileLabelStyle(for: .folder) == dockStyle)
        preferences.usesSharedTileLabelStyle = false
        #expect(preferences.tileLabelStyle(for: .folder) == folderStyle)

        let reloaded = DockyPreferences(defaults: defaults)
        #expect(reloaded.usesSharedTileLabelStyle == false)
        #expect(reloaded.folderTileLabelPlacement == .trailing)
        #expect(reloaded.folderTileLabelFontSize == 9)
        #expect(reloaded.folderTileLabelFontWeight == .regular)
        #expect(reloaded.folderTileLabelLightColor?.red == 0.1)
        #expect(reloaded.folderTileLabelDarkColor?.red == 0.9)

        preferences.resetAppearanceToDefaults()
        #expect(preferences.usesSharedTileLabelStyle == true)
        #expect(preferences.folderTileLabelPlacement == .below)
        #expect(preferences.folderTileLabelFontSize == 11)
        #expect(preferences.folderTileLabelLightColor == nil)
        #expect(preferences.folderTileLabelDarkColor == nil)
    }

    @Test("Typography preferences persist and reset")
    func typographyPersistsAndResets() {
        let defaults = scratchDefaults()
        let preferences = DockyPreferences(defaults: defaults)
        preferences.tileLabelFontFamily = "Helvetica Neue"
        preferences.tileLabelFontWeight = .bold
        preferences.tileLabelItalic = true
        preferences.tileLabelFontSize = 17.5

        let reloaded = DockyPreferences(defaults: defaults)
        #expect(reloaded.tileLabelFontFamily == "Helvetica Neue")
        #expect(reloaded.tileLabelFontWeight == .bold)
        #expect(reloaded.tileLabelItalic == true)
        #expect(reloaded.tileLabelFontSize == 17.5)

        preferences.resetAppearanceToDefaults()
        #expect(preferences.tileLabelFontFamily == "")
        #expect(preferences.tileLabelFontWeight == .medium)
        #expect(preferences.tileLabelItalic == false)
        #expect(preferences.tileLabelFontSize == 11)

        preferences.tileLabelFontFamily = "Helvetica Neue"
        preferences.resetToDefaults()
        #expect(preferences.tileLabelFontFamily == "")
    }

    @Test("Font size loads clamped to the supported range")
    func fontSizeClampsOnLoad() {
        let highDefaults = scratchDefaults()
        highDefaults.set(100.0, forKey: "docky.tileLabelFontSize")
        #expect(DockyPreferences(defaults: highDefaults).tileLabelFontSize == TileLabelMetrics.maxFontSize)

        let lowDefaults = scratchDefaults()
        lowDefaults.set(1.0, forKey: "docky.tileLabelFontSize")
        #expect(DockyPreferences(defaults: lowDefaults).tileLabelFontSize == TileLabelMetrics.minFontSize)
    }

    @Test("Light and dark label colors persist separately")
    func colorsPersistAndReset() {
        let defaults = scratchDefaults()
        let preferences = DockyPreferences(defaults: defaults)
        preferences.tileLabelLightColor = DockColor(red: 0.25, green: 0.5, blue: 0.75)
        preferences.tileLabelDarkColor = DockColor(red: 0.8, green: 0.7, blue: 0.1)

        let reloaded = DockyPreferences(defaults: defaults)
        #expect(reloaded.tileLabelLightColor?.red == 0.25)
        #expect(reloaded.tileLabelLightColor?.green == 0.5)
        #expect(reloaded.tileLabelDarkColor?.red == 0.8)
        #expect(reloaded.tileLabelDarkColor?.blue == 0.1)

        preferences.resetAppearanceToDefaults()
        #expect(preferences.tileLabelLightColor == nil)
        #expect(preferences.tileLabelDarkColor == nil)
    }

    @Test("Legacy single label color migrates into both appearances")
    func legacyColorMigrates() throws {
        let defaults = scratchDefaults()
        let legacy = DockColor(red: 0.1, green: 0.2, blue: 0.3)
        defaults.set(try JSONEncoder().encode(legacy), forKey: "docky.tileLabelColor")

        let preferences = DockyPreferences(defaults: defaults)
        #expect(preferences.tileLabelLightColor?.red == 0.1)
        #expect(preferences.tileLabelDarkColor?.red == 0.1)

        preferences.tileLabelDarkColor = DockColor(red: 0.9, green: 0.8, blue: 0.7)
        #expect(defaults.data(forKey: "docky.tileLabelColor") == nil)
        let reloaded = DockyPreferences(defaults: defaults)
        #expect(reloaded.tileLabelLightColor?.red == 0.1)
        #expect(reloaded.tileLabelDarkColor?.red == 0.9)
    }

    @Test("Color resolution selects the active appearance")
    func colorResolution() {
        let light = DockColor(red: 0.2, green: 0.3, blue: 0.4)
        let dark = DockColor(red: 0.7, green: 0.6, blue: 0.5)
        #expect(TileLabelColorResolver.resolvedDockColor(light: light, dark: dark, for: .light) == light)
        #expect(TileLabelColorResolver.resolvedDockColor(light: light, dark: dark, for: .dark) == dark)
        #expect(TileLabelColorResolver.resolvedDockColor(light: nil, dark: dark, for: .light) == nil)
        #expect(TileLabelColorResolver.resolvedDockColor(light: nil, dark: nil, for: .dark) == nil)
    }

    @Test("Font resolver applies family, size and italic traits")
    func fontResolution() {
        let font = TileLabelFontResolver.nsFont(
            family: "Helvetica Neue",
            weight: .bold,
            italic: true,
            size: 14
        )
        #expect(font.pointSize == 14)
        #expect(font.fontName.localizedCaseInsensitiveContains("HelveticaNeue"))
        let traits = NSFontManager.shared.traits(of: font)
        #expect(traits.contains(.italicFontMask))

        let fallback = TileLabelFontResolver.nsFont(
            family: "No Such Font Family",
            weight: .regular,
            italic: false,
            size: 12
        )
        #expect(fallback.pointSize == 12)
    }

    @Test("Sideways measurement uses the configured font")
    func sidewaysMeasurementUsesFont() {
        let regular = TileLabelMetrics.sidewaysSlot(
            text: "Visual Studio Code",
            fontSize: 12,
            family: "Helvetica Neue",
            weight: .regular,
            italic: false
        )
        let bold = TileLabelMetrics.sidewaysSlot(
            text: "Visual Studio Code",
            fontSize: 12,
            family: "Helvetica Neue",
            weight: .bold,
            italic: false
        )
        #expect(regular > 0)
        #expect(bold >= regular)
        #expect(TileLabelFontWeight.allCases.allSatisfy { !$0.title.isEmpty })
    }
}
