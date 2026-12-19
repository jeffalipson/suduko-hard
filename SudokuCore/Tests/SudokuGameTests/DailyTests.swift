import Foundation
import Testing
@testable import SudokuGame
import SudokuCore

@Suite struct DailyTests {
    private func cal(_ tz: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: tz)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, in c: Calendar) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    @Test func dayNumbersFollowTheLocalCalendar() {
        for tz in ["America/New_York", "Asia/Tokyo", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            let c = cal(tz)
            #expect(DailySchedule.day(of: date(2026, 12, 15, 0, in: c), calendar: c) == 0)
            #expect(DailySchedule.day(of: date(2026, 12, 15, 23, in: c), calendar: c) == 0)
            #expect(DailySchedule.day(of: date(2026, 12, 16, 0, in: c), calendar: c) == 1)
            #expect(DailySchedule.day(of: date(2027, 1, 1, in: c), calendar: c) == 17)
            // Across a daylight-saving change.
            #expect(DailySchedule.day(of: date(2027, 3, 15, in: c), calendar: c) == 90)
            #expect(DailySchedule.day(of: date(2026, 12, 14, in: c), calendar: c) == -1)
            #expect(c.isDate(DailySchedule.date(of: 17, calendar: c), inSameDayAs: date(2027, 1, 1, in: c)))
        }
    }

    @Test func positionWrapsInBothDirections() {
        #expect(DailySchedule.position(day: 0, count: 10) == (0, 0))
        #expect(DailySchedule.position(day: 9, count: 10) == (9, 0))
        #expect(DailySchedule.position(day: 10, count: 10) == (0, 1))
        #expect(DailySchedule.position(day: 25, count: 10) == (5, 2))
        #expect(DailySchedule.position(day: -1, count: 10) == (9, -1))
    }

    @Test func aRepeatIsTheSamePuzzleTurnedAround() throws {
        let lib = PuzzleLibrary.load(from: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Library"))
        for mode in Mode.allCases {
            let list = Array(try #require(lib.puzzles[QueueKey(mode: mode, tier: .hard)]).prefix(5))
            let first = try #require(DailySchedule.puzzle(list, day: 2))
            #expect(first == list[2])
            for cycle in [1, 2, 3, -1] {
                let again = try #require(DailySchedule.puzzle(list, day: 2 + cycle * 5))
                #expect(again != list[2])
                #expect(again.givens.filter { $0 != 0 }.count == list[2].givens.filter { $0 != 0 }.count)
                #expect(again.cages.map(\.sum).sorted() == list[2].cages.map(\.sum).sorted())
                #expect(again.cages.allSatisfy { $0.isConnected })
                // Same for everyone: computing it twice gives the same grid.
                #expect(DailySchedule.puzzle(list, day: 2 + cycle * 5) == again)
            }
        }
    }

    @Test func mathdokuRepeatsAreTurnedToo() throws {
        var rng = SplitMix64(seed: 3)
        let p = try #require(MathdokuGenerator().generate(tier: .easy, using: &rng, deadline: .now + .seconds(30)))
        #expect(DailySchedule.puzzle([p], day: 0) == p)
        for day in [1, 2, 7, 8, -1] {
            let q = try #require(DailySchedule.puzzle([p], day: day))
            #expect(q.solution != p.solution || q.cages.map(\.cells) != p.cages.map(\.cells))
        }
    }

    @Test func streakCountsDaysInARow() {
        #expect(DailySchedule.streak(solvedDays: [], today: 10) == 0)
        #expect(DailySchedule.streak(solvedDays: [10], today: 10) == 1)
        #expect(DailySchedule.streak(solvedDays: [8, 9, 10], today: 10) == 3)
        // Today not played yet: yesterday's run still counts.
        #expect(DailySchedule.streak(solvedDays: [8, 9], today: 10) == 2)
        #expect(DailySchedule.streak(solvedDays: [7, 8], today: 10) == 0)
        #expect(DailySchedule.streak(solvedDays: [5, 7, 8, 9, 10], today: 10) == 4)
    }

    private var appDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
    }

    /// Every bundled daily list covers at least six months from the start, at its own difficulty,
    /// with no repeats and nothing shared with the ladder's library.
    @Test func bundledDailiesCoverSixMonths() throws {
        let library = PuzzleLibrary.load(from: appDir.appendingPathComponent("Library"))
        let libraryIDs = Set(library.puzzles.values.flatMap { $0.map(\.id) })
        let sixMonths = DailySchedule.day(of: Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 6, day: 15))!)
        for game in DailyGame.allCases {
            for tier in DailySchedule.tiers {
                let key = DailyKey(game: game, tier: tier, day: 0)
                let data = try Data(contentsOf: appDir.appendingPathComponent("Daily/\(key.file).json"))
                if game == .mathdoku {
                    let list = try JSONDecoder().decode([MathdokuPuzzle].self, from: data)
                    #expect(list.count > sixMonths, "\(key.file)")
                    #expect(Set(list.map(\.id)).count == list.count)
                    #expect(list.allSatisfy { $0.tier == tier })
                } else {
                    let list = try JSONDecoder().decode([Puzzle].self, from: data)
                    #expect(list.count > sixMonths, "\(key.file)")
                    #expect(Set(list.map(\.id)).count == list.count)
                    #expect(list.allSatisfy { $0.grade.tier == tier && $0.mode == game.mode })
                    #expect(list.allSatisfy { $0.cages.allSatisfy { c in c.isConnected } })
                    #expect(libraryIDs.isDisjoint(with: list.map(\.id)))
                }
            }
        }
    }

    /// One weekly Nightmare per game for every week to mid-July 2027, none shared with the library
    /// or the dailies.
    @Test func bundledWeekliesCoverTheSameStretch() throws {
        let library = PuzzleLibrary.load(from: appDir.appendingPathComponent("Library"))
        let libraryIDs = Set(library.puzzles.values.flatMap { $0.map(\.id) })
        let lastWeek = DailySchedule.week(of: 212)
        for game in DailyGame.allCases {
            let key = DailyKey.weekly(game, day: 0)
            #expect(key.file == "weekly-\(game.rawValue)-nightmare")
            let data = try Data(contentsOf: appDir.appendingPathComponent("Daily/\(key.file).json"))
            if game == .mathdoku {
                let list = try JSONDecoder().decode([MathdokuPuzzle].self, from: data)
                #expect(list.count > lastWeek)
                #expect(Set(list.map(\.id)).count == list.count)
                #expect(list.allSatisfy { $0.tier == .nightmare })
            } else {
                let list = try JSONDecoder().decode([Puzzle].self, from: data)
                #expect(list.count > lastWeek)
                #expect(Set(list.map(\.id)).count == list.count)
                #expect(list.allSatisfy { $0.grade.tier == .nightmare && $0.mode == game.mode })
                #expect(list.allSatisfy { $0.cages.allSatisfy { c in c.isConnected } })
                #expect(libraryIDs.isDisjoint(with: list.map(\.id)))
            }
        }
    }

    /// Weeks run Monday to Sunday; week 0 starts Monday 14 December 2026, the day before day 0.
    @Test func weeksStartOnMonday() {
        let c = cal("Europe/London")
        #expect(c.component(.weekday, from: DailySchedule.date(of: DailySchedule.firstDay(ofWeek: 0), calendar: c)) == 2)
        #expect(DailySchedule.week(of: -1) == 0)
        #expect(DailySchedule.week(of: 5) == 0)      // Sunday 20 December
        #expect(DailySchedule.week(of: 6) == 1)      // Monday 21 December
        #expect(DailySchedule.week(of: -2) == -1)
        #expect(DailySchedule.week(of: -8) == -1)
        #expect(DailySchedule.week(of: -9) == -2)
        for day in -30...300 {
            let w = DailySchedule.week(of: day)
            #expect((DailySchedule.firstDay(ofWeek: w)...(DailySchedule.firstDay(ofWeek: w) + 6)).contains(day))
        }
        let k = DailyKey.weekly(.killer, day: 10)
        #expect(k.isWeekly && k.day == 6 && k.lastDay == 12 && k.index == 1)
        #expect(k.slot == "daily-d6-killer-nightmare" && DailyKey(k.slot) == k)
        #expect(!DailyKey(game: .killer, tier: .hard, day: 10).isWeekly)
        #expect(DailyKey(game: .killer, tier: .hard, day: 10).index == 10)
    }

    /// The streak counts dailies solved on their day or the next; catching up later and weekly
    /// puzzles don't count. Older saves without a solve day still count.
    @Test func streakCountsOnlyDailiesSolvedOnTime() {
        let solved: [String: Double] = [
            "d1-killer-easy": 60, "d2-classic-hard": 60, "d3-mathdoku-fiendish": 60,
            "d4-killer-easy": 60, "d6-killer-nightmare": 60, "d0-classic-easy": 60,
        ]
        let on = ["d1-killer-easy": 1, "d2-classic-hard": 3, "d3-mathdoku-fiendish": 9, "d4-killer-easy": 4, "d6-killer-nightmare": 6]
        let days = DailySchedule.streakDays(solved: solved, solvedOn: on)
        #expect(days == [0, 1, 2, 4])
        #expect(DailySchedule.bestStreak(solvedDays: days) == 3)
        #expect(DailySchedule.bestStreak(solvedDays: []) == 0)
        #expect(DailySchedule.streak(solvedDays: days, today: 5) == 1)
    }

    @Test func keysNeverShareALadderSlot() {
        let k = DailyKey(game: .killer, tier: .hard, day: 4)
        #expect(k.slot == "daily-d4-killer-hard")
        #expect(k.file == "daily-killer-hard")
        #expect(!QueueKey.all.map(\.name).contains(k.slot))
        #expect(DailyKey(k.slot) == k)
        #expect(DailyKey(k.id) == k)
        #expect(DailyKey(DailyKey(game: .mathdoku, tier: .fiendish, day: -3).slot)?.day == -3)
        #expect(DailyKey("killer-hard") == nil)
        #expect(DailyKey("daily-d4-killer-impossible") == nil)
    }
}
