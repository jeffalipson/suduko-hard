import Foundation
import SudokuCore
import SudokuGame

/// Daily puzzles: one per game and difficulty each day, plus one Nightmare a week, bundled with the
/// app (no network).
extension AppModel {
    /// Today's day number. UI tests can pin it with `-dailyDay N`.
    var today: Int {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-dailyDay"), i + 1 < args.count, let day = Int(args[i + 1]) { return day }
        #endif
        return DailySchedule.day(of: .now)
    }

    func dailyKeys(_ game: DailyGame, day: Int? = nil) -> [DailyKey] {
        DailySchedule.tiers.map { DailyKey(game: game, tier: $0, day: day ?? today) }
    }

    /// This week's puzzle (or the week holding `day`).
    func weeklyKey(_ game: DailyGame, day: Int? = nil) -> DailyKey { .weekly(game, day: day ?? today) }

    func isSolved(_ key: DailyKey) -> Bool { dailySolved[key.id] != nil }
    func solveTime(_ key: DailyKey) -> Double? { dailySolved[key.id] }

    /// Whether a daily can be opened: it's out (not in the future) and in the bundled range.
    func isAvailable(_ key: DailyKey) -> Bool { key.day <= today && key.lastDay >= 0 }

    func markSolved(_ key: DailyKey, in seconds: Double) {
        dailySolved[key.id] = seconds
        dailySolvedOn[key.id] = today
    }

    private var streakDays: Set<Int> { DailySchedule.streakDays(solved: dailySolved, solvedOn: dailySolvedOn) }

    /// Days with a daily solved on time, in a row up to today (or yesterday, while today is still open).
    var dailyStreak: Int { DailySchedule.streak(solvedDays: streakDays, today: today) }
    var bestDailyStreak: Int { DailySchedule.bestStreak(solvedDays: streakDays) }

    /// The game in progress for a daily, if any.
    func dailyElapsed(_ key: DailyKey) -> Double? {
        key.game == .mathdoku ? mathGames[key.slot]?.elapsed : games[key.slot]?.elapsed
    }

    /// Makes sure a daily has a game to open: the one in progress, or a new one. False if it's solved,
    /// not out yet, or its puzzle is missing.
    func prepareDaily(_ key: DailyKey) -> Bool {
        guard !isSolved(key), isAvailable(key) else { return false }
        if key.game == .mathdoku {
            if mathGames[key.slot] != nil { return true }
            guard let puzzle = DailySchedule.puzzle(dailyMathList(key.file), day: key.index) else { return false }
            mathGames[key.slot] = MathdokuSession(puzzle: puzzle)
        } else {
            if games[key.slot] != nil { return true }
            guard let puzzle = DailySchedule.puzzle(dailyList(key.file), day: key.index) else { return false }
            games[key.slot] = GameSession(puzzle: puzzle)
        }
        save()
        return true
    }

    private func dailyList(_ file: String) -> [Puzzle] {
        if let list = dailyPuzzles[file] { return list }
        let list: [Puzzle] = Self.loadBundled(file) ?? []
        dailyPuzzles[file] = list
        return list
    }

    private func dailyMathList(_ file: String) -> [MathdokuPuzzle] {
        if let list = dailyMath[file] { return list }
        let list: [MathdokuPuzzle] = Self.loadBundled(file) ?? []
        dailyMath[file] = list
        return list
    }

    private static func loadBundled<T: Decodable>(_ name: String) -> T? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Dailies in progress.
    var dailiesInProgress: [DailyKey] {
        (Array(games.keys) + Array(mathGames.keys)).compactMap { DailyKey($0) }
    }

    /// A daily left unfinished when its time ran out counts as abandoned, the day after it ends (a day's
    /// puzzle the day after, for a late night; a weekly the Monday after). Ones opened later from the
    /// calendar stay, like any game in progress.
    func dropOldDailies() {
        let today = self.today
        func expired(_ slot: String, startedAt: Date?) -> Bool {
            guard let key = DailyKey(slot), key.lastDay < today - 1 else { return false }
            let started = startedAt.map { DailySchedule.day(of: $0) } ?? key.day
            return started <= key.lastDay + 1
        }
        for (slot, session) in games where slot.hasPrefix("daily-") && expired(slot, startedAt: session.startedAt) {
            if !session.isComplete { record(session, won: false) }
            games[slot] = nil
        }
        for (slot, session) in mathGames where slot.hasPrefix("daily-") && expired(slot, startedAt: session.startedAt) {
            if !session.isComplete { recordMath(session, won: false) }
            mathGames[slot] = nil
        }
    }
}
