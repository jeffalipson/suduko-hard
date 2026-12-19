import SudokuCore

public enum MistakeKind: Equatable, Sendable {
    /// A placed digit that isn't the cell's answer.
    case wrongDigit
    /// In auto candidate mode, the player crossed out the cell's answer.
    case removedAnswer
}

public enum HintDiagnosis: Equatable, Sendable {
    case solved
    /// Something Check would flag: the first such cell and what's wrong with it.
    case mistake(cell: Int, kind: MistakeKind)
    /// The next step needs pencil marks the player hasn't made yet, in this house.
    case incomplete(Region)
    /// The next step needs pencil marks the player hasn't made yet, in this cage.
    case incompleteCage(Cage)
    /// The next step. `then` is the digit it unlocks straight away, when one follows (a single that
    /// only appears once the step is made): the hint's payoff, so a player who keeps no pencil marks
    /// still gets a digit to write down.
    case step(Step, then: Step? = nil)
    /// Nothing in the catalog applies (beyond Nightmare).
    case beyond

    public var isMistake: Bool {
        if case .mistake = self { return true }
        return false
    }
}

public enum HintEngine {
    static let singles: Set<TechniqueID> = [.fullHouse, .nakedSingle, .hiddenSingle, .cageCompletion]

    /// What a player can see without pencil marks: the clue of the cage a step is about. These count as
    /// visible on cells the player hasn't pencilled (a 3 cage in two cells is 1+2; the 45 Rule needs
    /// only the cage totals).
    static let clueTechniques: Set<TechniqueID> = singles.union([.uniqueCageCombination, .cageCombination, .innieOutie1])
    /// Techniques whose eliminations stay inside their own cage, so every cage's instance can be
    /// looked at on its own.
    static let cageLocal: Set<TechniqueID> = [.uniqueCageCombination, .cageCombination]
    static let singlesSolver = LogicalSolver(techniques: [FullHouse(), CageCompletion(), NakedSingle(), HiddenSingle()])

    /// The order hints look for steps in: the grading order, except that a Killer player reaches for
    /// the one-house 45 Rule before hunting triples and quads.
    static let hintKiller: LogicalSolver = {
        var list = TechniqueCatalog.killer
        if let i = list.firstIndex(where: { $0.id == .innieOutie1 }),
           let j = list.firstIndex(where: { $0.id.tier == .hard }), j < i {
            let rule = list.remove(at: i)
            list.insert(rule, at: j)
        }
        return LogicalSolver(techniques: list)
    }()

    static func solver(for mode: Mode) -> LogicalSolver { mode == .classic ? .classic : hintKiller }

    public static func diagnose(_ session: GameSession) -> HintDiagnosis {
        if session.isComplete { return .solved }
        for c in 0..<81 where session.entries[c] != 0 && session.isWrong(c) { return .mistake(cell: c, kind: .wrongDigit) }
        // Only what Check can find counts as a mistake: wrong digits, and answers crossed out in Auto Pencil.
        for c in 0..<81 where session.ruledOutAnswer(c) { return .mistake(cell: c, kind: .removedAnswer) }
        let shown = usableNotes(session)
        let board = playerBoard(session)
        let solver = solver(for: session.puzzle.mode)
        guard let step = solver.nextStep(on: board) else { return .beyond }
        func bareCell(of s: Step) -> Int? {
            guard !clueTechniques.contains(s.technique) else { return nil }
            // The pattern must be visible in the player's notes; eliminations can land on bare cells
            // (Show me fills them in), so they don't need notes.
            let pattern = s.patternCells + s.patternCandidates.map(\.cell)
            return pattern.first { session.entries[$0] == 0 && shown[$0].isEmpty }
        }
        // A step whose only effect lands on cells the player hasn't pencilled shows them nothing to do;
        // prefer one of the same difficulty they can act on, if there is one.
        func visibleEffect(_ s: Step) -> Bool {
            !s.placements.isEmpty || s.eliminations.contains { session.entries[$0.cell] == 0 && !shown[$0.cell].isEmpty }
        }
        guard let bare = bareCell(of: step) else {
            // As a person would: of the steps this easy, take one that gives a digit to place.
            let options = (step.placements.isEmpty ? alternatives(to: step, on: board, solver: solver) : []).filter { bareCell(of: $0) == nil }
            for s in options {
                if let next = unlocked(by: s, on: board, solution: session.puzzle.solution) { return .step(s, then: next) }
            }
            // None gives a digit at once: skip tidying the next digit doesn't need, else take the step
            // that reaches a digit soonest.
            let toward = step.placements.isEmpty ? firstStepTowardDigit(on: board, solver: solver) : nil
            let chosen = toward.flatMap { bareCell(of: $0) == nil ? $0 : nil } ?? soonestToDigit(options, on: board, solver: solver) ?? step
            if !visibleEffect(chosen),
               let better = visibleStep(session, board: board, shown: shown, solver: solver, upTo: step.technique.tier, needsVisibleEffect: true) {
                return .step(better)
            }
            return .step(chosen)
        }

        // The easiest step runs through cells the player hasn't pencilled. Before asking for more
        // marks, look for a step of the same difficulty in the part they have pencilled.
        if let visible = visibleStep(session, board: board, shown: shown, solver: solver, upTo: step.technique.tier),
           bareCell(of: visible) == nil {
            return .step(visible, then: unlocked(by: visible, on: board, solution: session.puzzle.solution))
        }
        // Name the cage when the step is about one, else a house that contains the bare cell.
        if let cage = session.puzzle.cages.first(where: { Set($0.cells) == Set(step.patternCells) }) {
            return .incompleteCage(cage)
        }
        return .incomplete(step.regions.first { $0.cells.contains(bare) } ?? .box(Geometry.box(bare)))
    }

    /// Steps no harder than `first` that are found on `board` as it stands: `first`, the first instance
    /// of each later technique of the same difficulty, and every cage's instance of a cage-local one.
    static func alternatives(to first: Step, on board: Board, solver: LogicalSolver) -> [Step] {
        // Past Expert the steps are chains and forcing chains: slow to search, and not where a person
        // weighs one step against another.
        guard first.technique.tier <= .expert,
              let start = solver.techniques.firstIndex(where: { $0.id == first.technique }) else { return [first] }
        var out = [first]
        for t in solver.techniques[start...] where t.id.tier <= first.technique.tier {
            if cageLocal.contains(t.id) {
                for cage in board.cages {
                    var one = Board(values: board.values, cages: [cage])
                    one.candidates = board.candidates
                    if let s = t.find(in: one), s != first { out.append(s) }
                }
            } else if t.id != first.technique, let s = t.find(in: board) {
                out.append(s)
            }
        }
        return out
    }

    /// The first step the next digit depends on. Runs the solver ahead to the first placement, then
    /// works back from it: a step counts if it removes a candidate that a later counted step, or the
    /// placement, looks at (its cells, its houses for its digits, the cages it touches). Every technique
    /// up to Expert reports all the houses it reads (a fish its base and cover sets, a kite its links).
    /// Harder steps (wings, colouring, chains) list every cell they use, and link them only through
    /// houses those cells share, so for them every house holding two of their cells counts as read.
    /// Forcing chains can read anything, so one that counts makes every step before it count too. Steps before the
    /// first that counts are tidying a person would skip. Nil if the run is short anyway, reaches no
    /// digit, or the first step already counts.
    static func firstStepTowardDigit(on board: Board, solver: LogicalSolver, budget: Int = 30) -> Step? {
        var b = board
        var run: [Step] = []
        var goal: Step?
        for _ in 0..<budget {
            guard let s = solver.nextStep(on: b) else { return nil }
            if !s.placements.isEmpty { goal = s; break }
            run.append(s)
            b.apply(s)
        }
        guard let goal, run.count > 1 else { return nil }
        var watched = Set<Int>()   // cell * 10 + digit
        var everything = false
        func watch(_ s: Step) {
            if s.technique.tier >= .nightmare { everything = true; return }
            var cells = Set(s.patternCells + s.placements.map(\.cell))
            if s.technique.tier > .expert {
                // Wings, colouring and chains link their cells through the houses they share: a strong
                // link needs both ends in one house. Watch every house holding two of the cells.
                for house in Geometry.houses where house.filter(cells.contains).count >= 2 { cells.formUnion(house) }
            }
            for cage in board.cages where cage.cells.contains(where: cells.contains) { cells.formUnion(cage.cells) }
            for c in cells { for d in 1...9 { watched.insert(c * 10 + d) } }
            for p in s.patternCandidates { watched.insert(p.cell * 10 + p.digit) }
            let digits = s.digits.isEmpty || s.technique.tier > .expert ? Array(1...9) : s.digits
            for c in s.regions.flatMap(\.cells) { for d in digits { watched.insert(c * 10 + d) } }
        }
        watch(goal)
        var first: Int?
        for i in run.indices.reversed()
        where everything || run[i].eliminations.contains(where: { watched.contains($0.cell * 10 + $0.digit) }) {
            first = i
            watch(run[i])
        }
        guard let first, first > 0 else { return nil }
        return run[first]
    }

    /// Of `options` (easiest first), the one after which a digit can be placed in the fewest further
    /// steps no harder than it; ties go to the easier. Nil when none reaches a digit within a few steps.
    static func soonestToDigit(_ options: [Step], on board: Board, solver: LogicalSolver, depth: Int = 4) -> Step? {
        guard options.count > 1, let tier = options.map(\.technique.tier).max() else { return nil }
        // Only steps this easy: past them the solver would try chains, slowly, to answer a question about easy steps.
        let easy = LogicalSolver(techniques: solver.techniques.filter { $0.id.tier <= tier })
        var best: (step: Step, steps: Int)?
        for option in options.prefix(24) {
            var b = board
            b.apply(option)
            for n in 1...((best?.steps ?? depth + 1) - 1) {
                guard let next = easy.nextStep(on: b) else { break }
                if !next.placements.isEmpty { best = (option, n); break }
                b.apply(next)
            }
            if best?.steps == 1 { break }
        }
        return best?.step
    }

    /// The single that `step` makes available straight away, if any (checked against the answer).
    static func unlocked(by step: Step, on board: Board, solution: [Int]) -> Step? {
        guard step.placements.isEmpty, !step.eliminations.isEmpty else { return nil }
        var b = board
        b.apply(step)
        guard let next = singlesSolver.nextStep(on: b), let p = next.placements.first,
              singlesSolver.nextStep(on: board) == nil, solution[p.cell] == p.digit else { return nil }
        return next
    }

    /// The first step whose pattern lies entirely in pencilled cells, no harder than `tier`. Bare cells
    /// start with every digit, so no pattern forms through them by accident. Steps that do run through
    /// bare cells are skipped by applying their (answer-checked) effects to those bare cells only, so the
    /// search moves on; pencilled cells keep exactly what the player sees. The step returned is checked
    /// against the answer and trimmed to eliminations that are real on the player's board.
    static func visibleStep(_ session: GameSession, board: Board, shown: [CandidateSet], solver: LogicalSolver, upTo tier: Tier,
                             needsVisibleEffect: Bool = false) -> Step? {
        let bare = Set((0..<81).filter { session.entries[$0] == 0 && shown[$0].isEmpty })
        let solution = session.puzzle.solution
        var masked = board
        for c in bare { masked.candidates[c] = .all }
        for _ in 0..<60 {
            guard let s = solver.nextStep(on: masked), s.technique.tier <= tier else { return nil }
            let touched = s.patternCells + s.patternCandidates.map(\.cell) + s.placements.map(\.cell)
            let sound = s.placements.allSatisfy { solution[$0.cell] == $0.digit }
                && s.eliminations.allSatisfy { solution[$0.cell] != $0.digit }
            if sound && !touched.contains(where: bare.contains) {
                let eliminations = s.eliminations.filter { board.candidates[$0.cell].contains($0.digit) }
                let seen = !s.placements.isEmpty || eliminations.contains { !bare.contains($0.cell) }
                if (!eliminations.isEmpty || !s.placements.isEmpty) && (seen || !needsVisibleEffect) {
                    return Step(technique: s.technique, patternCells: s.patternCells, patternCandidates: s.patternCandidates,
                                placements: s.placements, eliminations: eliminations, regions: s.regions, digits: s.digits, groups: s.groups)
                }
            }
            // Skip it: apply what's true of it to bare cells only.
            var progressed = false
            for e in s.eliminations where bare.contains(e.cell) && solution[e.cell] != e.digit && masked.candidates[e.cell].contains(e.digit) {
                masked.candidates[e.cell].remove(e.digit)
                progressed = true
            }
            for p in s.placements where bare.contains(p.cell) && solution[p.cell] == p.digit && masked.candidates[p.cell] != CandidateSet([p.digit]) {
                masked.candidates[p.cell] = CandidateSet([p.digit])
                progressed = true
            }
            if !progressed { return nil }
        }
        return nil
    }

    /// What the player knows: their digits, their notes (minus stale digits) where they made any, and
    /// elsewhere what the digits around a cell and its cage's total allow (what Auto Pencil would show),
    /// since a Killer player reads that straight off the clue.
    public static func playerBoard(_ session: GameSession) -> Board {
        var board = Board(values: session.entries, cages: session.puzzle.cages)
        let shown = usableNotes(session)
        for cage in session.puzzle.cages {
            let possible = cage.possibleDigits
            for c in cage.cells where session.entries[c] == 0 && shown[c].isEmpty {
                board.candidates[c] = board.candidates[c].intersection(possible)
            }
        }
        for c in 0..<81 where session.entries[c] == 0 && !shown[c].isEmpty {
            board.candidates[c] = shown[c].intersection(board.candidates[c])
        }
        return board
    }

    /// The candidates the hint may build on. Hand-made marks are free-form (partial or "Snyder" marks
    /// are common), so marks that leave out a cell's answer are set aside rather than treated as a
    /// mistake; that cell then counts as un-pencilled, and a hint that needs it asks for every candidate.
    static func usableNotes(_ session: GameSession) -> [CandidateSet] {
        let shown = session.displayedNotes()
        guard !session.autoCandidateMode else { return shown }
        return (0..<81).map { c in shown[c].contains(session.puzzle.solution[c]) ? shown[c] : .empty }
    }
}
