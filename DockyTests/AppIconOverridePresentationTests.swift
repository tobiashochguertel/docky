//
//  AppIconOverridePresentationTests.swift
//  DockyTests
//

import Testing
@testable import Docky

@Suite("App Icon override row presentation")
struct AppIconOverridePresentationTests {
    @Test("No override hides the label, Clear button and padding control")
    func noOverride() {
        let presentation = AppIconOverridePresentation(override: nil)
        #expect(presentation.hasOverride == false)
        #expect(presentation.overrideName == nil)
        #expect(presentation.paddingPercent == 0)
    }

    @Test("An override shows the recorded file name")
    func overrideName() {
        let presentation = AppIconOverridePresentation(
            override: AppIconOverride(
                bundleIdentifier: "com.apple.Safari",
                iconPath: "/Users/me/Icons/Safari Round.png"
            )
        )
        #expect(presentation.hasOverride)
        #expect(presentation.overrideName == "Safari Round.png")
        #expect(presentation.paddingPercent == 0)
    }

    @Test("An override without an image path keeps the controls but has no name")
    func emptyPath() {
        let presentation = AppIconOverridePresentation(
            override: AppIconOverride(bundleIdentifier: "com.apple.Safari", iconPath: "")
        )
        #expect(presentation.hasOverride)
        #expect(presentation.overrideName == nil)
    }

    @Test("Padding renders as a whole percentage")
    func paddingPercent() {
        let presentation = AppIconOverridePresentation(
            override: AppIconOverride(
                bundleIdentifier: "com.apple.Safari",
                iconPath: "/tmp/a.png",
                paddingFraction: 0.29
            )
        )
        #expect(presentation.paddingPercent == 29)
    }

    @Test("Padding is clamped to the 0–50 % range")
    func paddingClamped() {
        let high = AppIconOverridePresentation(
            override: AppIconOverride(
                bundleIdentifier: "com.apple.Safari",
                iconPath: "/tmp/a.png",
                paddingFraction: 0.9
            )
        )
        let low = AppIconOverridePresentation(
            override: AppIconOverride(
                bundleIdentifier: "com.apple.Safari",
                iconPath: "/tmp/a.png",
                paddingFraction: -0.2
            )
        )
        #expect(high.paddingPercent == 50)
        #expect(low.paddingPercent == 0)
    }
}
