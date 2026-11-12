//
//  DockyUITests.swift
//  DockyUITests
//
//  Scaffold for click-through UI coverage. Proves the UI-test harness can
//  attach to Docky; tile/menu interactions land here later and will need
//  accessibility identifiers added to the tile views.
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
}
