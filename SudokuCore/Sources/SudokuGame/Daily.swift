import Foundation
import SudokuCore

/// The three games that have a daily puzzle.
public enum DailyGame: String, CaseIterable, Codable, Sendable {
    case classic, killer, mathdoku

    public var title: String { rawValue.capitalized }
    /// The Sudoku mode, for Classic and Killer.
    public var mode: Mode? { self == .classic ? .classic : self == .killer ? .killer : nil }
}

/// One day's puzzle for one game and difficulty. `day` counts days since `DailySchedule.start`.
/// A weekly puzzle is keyed by its week's Monday, at the weekly tier.
public struct DailyKey: Hashable, Codable, Sendable, Identifiable {
    public let game: DailyGame
    public let tier: Tier
    public let day: Int

    public init(game: DailyGame, tier: Tier, day: Int) {
        self.game = game
        self.tier = tier
        self.day = day
    }

    /// Reads back an `id` or `slot`.
    public init?(_ text: String) {
        // "d12-killer-hard"; a day before the start reads "d-3-…", so take game and tier from the end.
        let parts = (text.hasPrefix("daily-") ? String(text.dropFirst(6)) : text).split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts[0].hasPrefix("d"), let day = Int(parts.dropLast(2).joined(separator: "-").dropFirst()),
              let game = DailyGame(rawValue: parts[parts.count - 2]),
              let tier = Tier.allCases.first(where: { $0.name == parts[parts.count - 1] }) else { return nil }
        self.init(game: game, tier: tier, day: day)
    }

    /// The weekly puzzle for the week holding `day`.
    public static func weekly(_ game: DailyGame, day: Int) -> DailyKey {
        DailyKey(game: game, tier: DailySchedule.weeklyTier, day: DailySchedule.firstDay(ofWeek: DailySchedule.week(of: day)))
    }

    public var id: String { "d\(day)-\(game.rawValue)-\(tier.name)" }
    /// Where its game in progress is saved: never the same as a ladder game's.
    public var slot: String { "daily-" + id }
    /// "Daily" or "Weekly", for titles.
    public var kind: String { isWeekly ? "Weekly" : "Daily" }
    /// A week's puzzle rather than a day's.
    public var isWeekly: Bool { tier == DailySchedule.weeklyTier }
    /// The bundled file it comes from, e.g. "daily-killer-hard" or "weekly-killer-nightmare".
    public var file: String { "\(isWeekly ? "weekly" : "daily")-\(game.rawValue)-\(tier.name)" }
    /// Its place in that file's list: the day, or for a weekly the week.
    public var index: Int { isWeekly ? DailySchedule.week(of: day) : day }
    /// The last day it can be played on time: its own day, or a weekly's Sunday.
    public var lastDay: Int { isWeekly ? day + 6 : day }
}

/// Which bundled puzzle is today's. Everything is local: the date comes from the phone's calendar,
/// so everyone on the same date gets the same puzzle, with no network.
public enum DailySchedule {
    public static let tiers: [Tier] = [.easy, .hard, .fiendish]
    /// One puzzle a week at the top tier.
    public static let weeklyTier: Tier = .nightmare
    /// Day 0 of the bundled lists.
    public static let start = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 15)

    /// Days from `start` to `date`'s calendar day (negative before it).
    public static func day(of date: Date, calendar: Calendar = .current) -> Int {
        let first = calendar.date(from: DateComponents(year: start.year, month: start.month, day: start.day))!
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// The calendar date of a day number.
    public static func date(of day: Int, calendar: Calendar = .current) -> Date {
        let first = calendar.date(from: DateComponents(year: start.year, month: start.month, day: start.day))!
        return calendar.date(byAdding: .day, value: day, to: first)!
    }

    /// Weeks start on Monday; week 0 starts Monday 14 December 2026, the day before `start`.
    public static func week(of day: Int) -> Int {
        let shifted = day + 1
        return shifted >= 0 ? shifted / 7 : -((6 - shifted) / 7)
    }

    /// The Monday of a week, as a day number.
    public static func firstDay(ofWeek week: Int) -> Int { week * 7 - 1 }

    /// Where a day falls in a list of `count` puzzles, and how many times the list has wrapped.
    /// Past the end (or before the start) the list repeats, each time in a new orientation.
    public static func position(day: Int, count: Int) -> (index: Int, cycle: Int) {
        precondition(count > 0)
        let index = ((day % count) + count) % count
        return (index, (day - index) / count)
    }

    public static func puzzle(_ list: [Puzzle], day: Int) -> Puzzle? {
        guard !list.isEmpty else { return nil }
        let (index, cycle) = position(day: day, count: list.count)
        guard cycle != 0 else { return list[index] }
        // Deterministic, so a repeat is still the same puzzle for everyone that day.
        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(cycle)) &* 1_000_003 &+ UInt64(index))
        var t = GridTransform.random(for: list[index], using: &rng)
        if t == .identity { t = GridTransform(digitMap: Array(0...9), rowOrder: Array((0..<9).reversed()), colOrder: Array(0..<9), transpose: false) }
        return t.apply(to: list[index])
    }

    public static func puzzle(_ list: [MathdokuPuzzle], day: Int) -> MathdokuPuzzle? {
        guard !list.isEmpty else { return nil }
        let (index, cycle) = position(day: day, count: list.count)
        // Orientations 1…7, never 0, for every wrap.
        return cycle == 0 ? list[index] : list[index].transformed(1 + ((cycle % 7) + 7) % 7)
    }

    /// Days with a daily solved on time: on its own day, or the next (a late night). Weekly puzzles
    /// and catch-up from the calendar don't count. `solvedOn` is the day each was solved, where known.
    public static func streakDays(solved: [String: Double], solvedOn: [String: Int]) -> Set<Int> {
        Set(solved.keys.compactMap { id -> Int? in
            guard let key = DailyKey(id), !key.isWeekly else { return nil }
            if let on = solvedOn[id], on > key.day + 1 { return nil }
            return key.day
        })
    }

    /// The longest run of days in a row.
    public static func bestStreak(solvedDays: Set<Int>) -> Int {
        var best = 0
        for day in solvedDays where !solvedDays.contains(day - 1) {
            var n = 1
            while solvedDays.contains(day + n) { n += 1 }
            best = max(best, n)
        }
        return best
    }

    /// Days in a row with at least one daily solved, ending today, or yesterday while today is still open.
    public static func streak(solvedDays: Set<Int>, today: Int) -> Int {
        var day = solvedDays.contains(today) ? today : today - 1
        var count = 0
        while solvedDays.contains(day) {
            count += 1
            day -= 1
        }
        return count
    }
}
