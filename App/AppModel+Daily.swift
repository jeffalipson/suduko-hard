import Foundation
import SudokuCore
import SudokuGame

/// Daily puzzles: one per game and difficulty each day, bundled with the app (no network).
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

    func isSolved(_ key: DailyKey) -> Bool { dailySolved[key.id] != nil }
    func solveTime(_ key: DailyKey) -> Double? { dailySolved[key.id] }

    /// Days with at least one daily solved, in a row up to today (or yesterday, while today is open).
    var dailyStreak: Int {
        let days = Set(dailySolved.keys.compactMap(Self.day(ofID:)))
        return DailySchedule.streak(solvedDays: days, today: today)
    }

    /// The game in progress for a daily, if any.
    func dailyElapsed(_ key: DailyKey) -> Double? {
        key.game == .mathdoku ? mathGames[key.slot]?.elapsed : games[key.slot]?.elapsed
    }

    /// Makes sure a daily has a game to open: the one in progress, or a new one. False if it's solved
    /// or its puzzle is missing.
    func prepareDaily(_ key: DailyKey) -> Bool {
        guard !isSolved(key) else { return false }
        if key.game == .mathdoku {
            if mathGames[key.slot] != nil { return true }
            guard let puzzle = DailySchedule.puzzle(dailyMathList(key.file), day: key.day) else { return false }
            mathGames[key.slot] = MathdokuSession(puzzle: puzzle)
        } else {
            if games[key.slot] != nil { return true }
            guard let puzzle = DailySchedule.puzzle(dailyList(key.file), day: key.day) else { return false }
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

    /// The day in a daily's id or slot ("d12-killer-hard", "daily-d12-killer-hard").
    static func day(ofID id: String) -> Int? {
        let s = id.hasPrefix("daily-") ? id.dropFirst(6) : Substring(id)
        guard s.hasPrefix("d"), let dash = s.firstIndex(of: "-") else { return nil }
        return Int(s[s.index(after: s.startIndex)..<dash])
    }

    /// Unfinished dailies from before yesterday count as abandoned (yesterday's stays, for a late night).
    func dropOldDailies() {
        let today = self.today
        for (slot, session) in games where slot.hasPrefix("daily-") {
            guard let day = Self.day(ofID: slot), day < today - 1 else { continue }
            if !session.isComplete { record(session, won: false) }
            games[slot] = nil
        }
        for (slot, session) in mathGames where slot.hasPrefix("daily-") {
            guard let day = Self.day(ofID: slot), day < today - 1 else { continue }
            if !session.isComplete { recordMath(session, won: false) }
            mathGames[slot] = nil
        }
    }
}
