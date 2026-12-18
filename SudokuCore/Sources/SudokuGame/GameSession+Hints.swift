import SudokuCore

extension GameSession {
    /// Records a hint level for stats: "nudge", "spotlight", "lesson" or "showMe".
    public mutating func useHint(_ level: String) {
        log.hints[level, default: 0] += 1
    }

    /// Applies a hint's step to the board (undoable). Logged as a reveal when it places a digit; a step
    /// that only pencils in what's left (the hint's "Pencil in" button) is just a hint.
    public mutating func showMe(_ step: Step) {
        record()
        let board = HintEngine.playerBoard(self)
        var e = entries
        var n = notes
        for cd in step.eliminations where e[cd.cell] == 0 && !autoCandidateMode {
            if n[cd.cell].isEmpty {
                // Fill a bare cell the way Auto Pencil would, cage arithmetic included.
                let cage = puzzle.cages.first { $0.cells.contains(cd.cell) }
                n[cd.cell] = board.candidates[cd.cell].intersection(cage?.possibleDigits ?? .all)
            }
            n[cd.cell].remove(cd.digit)
        }
        for cd in step.placements {
            e[cd.cell] = cd.digit
            n[cd.cell] = .empty
        }
        restore(Snapshot(entries: e, notes: n))
        if autoCandidateMode { removeShown(step.eliminations) }
        // Always tidy peers (unlike Reveal, which follows the auto-remove setting): a hint step should
        // leave the board consistent for the next hint.
        for cd in step.placements { removeNote(cd.digit, around: cd.cell) }
        log.hints["showMe", default: 0] += 1
        if !step.placements.isEmpty { log.reveals += 1 }
    }

    /// The hint's step only narrows cells the player hasn't pencilled and unlocks no digit: nothing on
    /// the board shows its result, so the hint offers to pencil those cells in.
    public func offersPencil(_ d: HintDiagnosis) -> Bool {
        guard !autoCandidateMode, case .step(let s, let then) = d, then == nil, s.placements.isEmpty else { return false }
        return s.eliminations.contains { entries[$0.cell] == 0 && notes[$0.cell].isEmpty }
    }
}

extension GameSession {
    /// A display-only session for lesson boards, with the example's candidates as notes.
    public init(lessonPuzzle: Puzzle, notes: [CandidateSet]) {
        self.init(puzzle: lessonPuzzle)
        restore(Snapshot(entries: lessonPuzzle.givens, notes: notes))
    }
}

extension GameSession {
    /// A mistake hint's last level shows the exact cell — the same information as Check, so it counts as one.
    public mutating func pointOutMistake(_ cell: Int) {
        log.checks += 1
        flag([cell])
    }

    /// A missing-mark hint's last level names the answer itself, so it counts as a reveal.
    public mutating func revealMissingAnswer(_ cell: Int) {
        log.reveals += 1
    }

    /// Erases a wrong digit the hint pointed out (undoable).
    public mutating func eraseMistake(_ cell: Int) {
        guard isWrong(cell) else { return }
        selected = cell
        erase()
    }
}
