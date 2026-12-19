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

    /// This week's Nightmare sits under the three dailies, opens as a weekly game, and Continue names it.
    func testWeeklyOpensFromHome() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-killer", "-dailyDay", "3"]
        app.launch()
        let weekly = app.buttons["weekly"]
        XCTAssertTrue(weekly.waitForExistence(timeout: 10))
        XCTAssertTrue(weekly.label.hasPrefix("Weekly Killer Nightmare"), weekly.label)
        weekly.tap()
        XCTAssertTrue(app.navigationBars["Weekly · Killer · Nightmare"].waitForExistence(timeout: 10))
        app.buttons["backButton"].tap()
        XCTAssertTrue(app.buttons["weekly"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["weekly"].label.contains("in progress"), app.buttons["weekly"].label)
        XCTAssertTrue(app.buttons["continueCard"].label.contains("Weekly Killer Nightmare"), app.buttons["continueCard"].label)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home-weekly"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The calendar opens from Home; a missed day can be played and solved, it shows as late, and it
    /// doesn't start a streak.
    func testCalendarCatchesUpOnAMissedDay() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-classic", "-dailyDay", "10", "-nearlysolved"]
        app.launch()
        XCTAssertTrue(app.buttons["dailyCalendar"].waitForExistence(timeout: 10))
        app.buttons["dailyCalendar"].tap()
        let day = app.buttons["calendarDay-3"]
        XCTAssertTrue(day.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["calendarDay-11"].isEnabled, "tomorrow isn't out yet")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "daily-calendar"
        shot.lifetime = .keepAlways
        add(shot)
        day.tap()
        app.swipeUp()
        let rows = XCTAttachment(screenshot: app.screenshot())
        rows.name = "daily-calendar-day"
        rows.lifetime = .keepAlways
        add(rows)
        app.buttons["calendarPlay-easy"].tap()
        XCTAssertTrue(app.navigationBars["Daily · Classic · Easy"].waitForExistence(timeout: 10))
        for d in 1...9 where !app.buttons["completionDone"].exists && app.buttons["digit-\(d)"].exists {
            app.buttons["digit-\(d)"].tap()
            if !app.buttons["completionDone"].exists { app.buttons["erase"].tap() }
        }
        XCTAssertTrue(app.buttons["completionDone"].waitForExistence(timeout: 10))
        app.buttons["completionDone"].tap()
        if app.buttons["backButton"].waitForExistence(timeout: 3) { app.buttons["backButton"].tap() }
        let row = app.descendants(matching: .any)["calendarRow-easy"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["late"].exists, "a catch-up solve is marked late")
        XCTAssertFalse(app.buttons["calendarPlay-easy"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["calendarStreak"].label.hasPrefix("0"),
                      app.descendants(matching: .any)["calendarStreak"].label)
        XCTAssertTrue(app.descendants(matching: .any)["calendarDailies"].label.hasPrefix("1"),
                      app.descendants(matching: .any)["calendarDailies"].label)
        app.terminate()

        // After a restart it's still solved, still late, and still no streak.
        let again = XCUIApplication()
        again.launchArguments = ["-uitest", "-keepState", "-classic", "-dailyDay", "10", "-dailyCalendar"]
        again.launch()
        XCTAssertTrue(again.buttons["calendarDay-3"].waitForExistence(timeout: 10))
        again.buttons["calendarDay-3"].tap()
        XCTAssertTrue(again.staticTexts["late"].waitForExistence(timeout: 5))
        XCTAssertTrue(again.descendants(matching: .any)["calendarStreak"].label.hasPrefix("0"))
        again.terminate()
    }
}
