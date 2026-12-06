//
//  DockyUITests.swift
//  DockyUITests
//
//  UI coverage for the Settings window. The app opens the App Icons pane
//  directly when DOCKY_UI_TEST_SETTINGS_PANE=appIcons is present.
//

import XCTest

final class DockyUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testTargetAppIsReachable() throws {
        let app = XCUIApplication()
        if app.state == .notRunning {
            app.launch()
        }
        // Docky is a dock replacement running as an accessory app, so
        // background is the expected steady state, not foreground.
        let running = app.wait(for: .runningForeground, timeout: 20)
            || app.wait(for: .runningBackground, timeout: 5)
        XCTAssertTrue(running, "Docky process not reachable from UI tests (state: \(app.state.rawValue))")
    }

    func testAppIconsPaneOpensFiltersAndScrolls() throws {
        let (app, search, scroll) = try launchAppIcons()

        XCTAssertTrue(
            app.buttons["Choose Image..."].firstMatch.waitForExistence(timeout: 20),
            "App Icons rows did not render"
        )

        search.click()
        search.typeText("Calculator")
        XCTAssertTrue(
            app.staticTexts["Calculator"].firstMatch.waitForExistence(timeout: 10),
            "Search did not surface Calculator"
        )

        search.typeKey("a", modifierFlags: .command)
        search.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])

        scroll.swipeUp()
        scroll.swipeDown()
        XCTAssertTrue(search.exists, "App Icons search field disappeared after scrolling")

        app.terminate()
    }

    func testAppIconsScrollingPerformance() throws {
        let (app, _, scroll) = try launchAppIcons()

        measure(metrics: [XCTClockMetric()]) {
            scroll.swipeUp()
            scroll.swipeDown()
        }

        app.terminate()
    }

    /// Launches Docky with the App Icons pane selected and returns the
    /// search field plus the scroll view that contains it.
    private func launchAppIcons() throws -> (XCUIApplication, XCUIElement, XCUIElement) {
        let app = XCUIApplication()
        app.launchEnvironment["DOCKY_UI_TEST_SETTINGS_PANE"] = "appIcons"
        app.launch()

        let search = app.textFields["appIcons.search"]
        XCTAssertTrue(
            search.waitForExistence(timeout: 30),
            "App Icons search field not found (app state: \(app.state.rawValue))"
        )

        let scrollViews = app.scrollViews.allElementsBoundByIndex
        let containingSearch = scrollViews.first { $0.frame.contains(search.frame) }
        let scroll = containingSearch ?? scrollViews.last
        XCTAssertNotNil(scroll, "No scrollable App Icons pane found")

        return (app, search, scroll!)
    }
}
