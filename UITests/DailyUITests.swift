import XCTest

final class DailyUITests: XCTestCase {
    /// Home shows today's three puzzles; opening one starts a daily game, and leaving keeps it in progress.
    func testDailyOpensAndResumes() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-killer", "-dailyDay", "3"]
        app.launch()
        for tier in ["easy", "hard", "fiendish"] {
            XCTAssertTrue(app.buttons["daily-\(tier)"].waitForExistence(timeout: 10), "missing daily \(tier)")
        }
        XCTAssertFalse(app.descendants(matching: .any)["dailyStreak"].exists)
        app.buttons["daily-hard"].tap()
        XCTAssertTrue(app.navigationBars["Daily · Killer · Hard"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["digit-1"].exists)
        app.buttons["backButton"].tap()
        let tile = app.buttons["daily-hard"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertTrue(tile.label.contains("in progress"), tile.label)
        // It's also what Continue offers (a game left at midnight stays reachable there).
        XCTAssertTrue(app.buttons["continueCard"].label.contains("Daily Killer Hard"), app.buttons["continueCard"].label)
        // The ladder's Hard game is separate: nothing in progress there.
        XCTAssertFalse(app.buttons["tier-hard"].label.contains("In progress"))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home-daily"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Solving a daily ticks it off, starts the streak, and can't be replayed.
    func testSolvingADailyMarksTheDay() {
        let day = 5
        for (game, flag) in [("classic", "-classic"), ("mathdoku", "-mathdoku")] {
            let app = XCUIApplication()
            app.launchArguments = ["-uitest", flag, "-dailyDay", "\(day)", "-openDaily", "\(game)-easy", "-nearlysolved"]
            app.launch()
            XCTAssertTrue(app.buttons["digit-1"].waitForExistence(timeout: 15))
            for d in 1...9 where !app.buttons["completionDone"].exists && app.buttons["digit-\(d)"].exists {
                app.buttons["digit-\(d)"].tap()
                if !app.buttons["completionDone"].exists { app.buttons["erase"].tap() }
            }
            XCTAssertTrue(app.buttons["completionDone"].waitForExistence(timeout: 10), game)
            app.buttons["completionDone"].tap()
            if app.buttons["backButton"].waitForExistence(timeout: 3) { app.buttons["backButton"].tap() }
            let tile = app.buttons["daily-easy"]
            XCTAssertTrue(tile.waitForExistence(timeout: 5), game)
            XCTAssertTrue(tile.label.contains("solved"), tile.label)
            XCTAssertFalse(tile.isEnabled)
            XCTAssertTrue(app.descendants(matching: .any)["dailyStreak"].exists, game)
            app.terminate()

            // Still solved after the app restarts.
            let again = XCUIApplication()
            again.launchArguments = ["-uitest", "-keepState", flag, "-dailyDay", "\(day)"]
            again.launch()
            let saved = again.buttons["daily-easy"]
            XCTAssertTrue(saved.waitForExistence(timeout: 15), game)
            XCTAssertTrue(saved.label.contains("solved"), "\(game) after relaunch: \(saved.label)")
            XCTAssertFalse(saved.isEnabled)
            again.terminate()
        }
    }
}
