import Foundation
import Testing
import SudokuCore
@testable import SudokuGame

/// Hints that follow how a person solves: read cage clues without pencil marks, lead to a digit to
/// place, try the 45 Rule early, and say what a step proves.
@Suite struct HumanHintTests {
    let settings = GameSettings()

    /// A player who never pencils anything: places every digit a hint gives, directly or as its payoff.
    /// Returns how many digits they placed and the diagnosis they stopped at.
    func followWithoutMarks(_ g: inout GameSession) -> (placed: Int, end: HintDiagnosis) {
        var placed = 0
        for _ in 0..<81 {
            let d = HintEngine.diagnose(g)
            guard case .step(let s, let then) = d, let p = s.placements.first ?? then?.placements.first else { return (placed, d) }
            #expect(g.puzzle.solution[p.cell] == p.digit)
            g.selected = p.cell
            g.input(p.digit, settings: settings)
            placed += 1
        }
        return (placed, HintEngine.diagnose(g))
    }

    @Test(arguments: [1, 2, 3])
    func anEasyKillerCanBeFinishedFromHintsWithoutPencilMarks(seed: Int) throws {
        var rng = SplitMix64(seed: UInt64(seed))
        let puzzle = try #require(KillerGenerator().generate(tier: .easy, using: &rng))
        var g = GameSession(puzzle: puzzle)
        let (_, end) = followWithoutMarks(&g)
        #expect(end == .solved)
    }

    @Test(arguments: [1, 2, 3])
    func anEasyMathdokuCanBeFinishedFromHintsWithoutPencilMarks(seed: Int) throws {
        var rng = SplitMix64(seed: UInt64(seed))
        let puzzle = try #require(MathdokuGenerator().generate(tier: .easy, using: &rng, deadline: .now + .seconds(60)))
        var g = MathdokuSession(puzzle: puzzle)
        for _ in 0..<puzzle.n * puzzle.n {
            guard case .step(let s, let then) = MathdokuHintEngine.diagnose(g), let p = s.placements.first ?? then?.placements.first else { break }
            #expect(puzzle.solution[p.cell] == p.digit)
            g.selected = p.cell
            g.input(p.digit, settings: settings)
        }
        #expect(MathdokuHintEngine.diagnose(g) == .solved)
    }

    @Test func aCageReadOffItsClueIsNeverSentForPencilMarks() throws {
        // A 3 in two cells is 1+2: nobody pencils that. Hints may still ask for marks, but not on a
        // cage whose step only needs its clue.
        for seed in 1...3 {
            var rng = SplitMix64(seed: UInt64(seed * 11))
            let puzzle = try #require(KillerGenerator().generate(tier: .hard, using: &rng))
            let g = GameSession(puzzle: puzzle)
            if case .incompleteCage(let cage) = HintEngine.diagnose(g) {
                let step = HintEngine.solver(for: .killer).nextStep(on: HintEngine.playerBoard(g))
                #expect(step.map { !HintEngine.clueTechniques.contains($0.technique) } ?? true, "asked to pencil the \(cage.sum) cage")
            }
        }
    }

    @Test func withoutMarksTheBoardKnowsWhatTheCageClueAllows() throws {
        var rng = SplitMix64(seed: 5)
        let puzzle = try #require(KillerGenerator().generate(tier: .hard, using: &rng))
        let board = HintEngine.playerBoard(GameSession(puzzle: puzzle))
        for cage in puzzle.cages {
            for c in cage.cells where puzzle.givens[c] == 0 {
                #expect(board.candidates[c].subtracting(cage.possibleDigits).isEmpty)
                #expect(board.candidates[c].contains(puzzle.solution[c]))
            }
        }
    }

    @Test func killerHintsTryTheFortyFiveRuleBeforeTriplesAndQuads() {
        let ids = HintEngine.solver(for: .killer).techniques.map(\.id)
        let rule = ids.firstIndex(of: .innieOutie1)!
        for t in [TechniqueID.nakedTriple, .hiddenTriple, .nakedQuad, .hiddenQuad] { #expect(rule < ids.firstIndex(of: t)!) }
        #expect(rule > ids.firstIndex(of: .hiddenPair)!)
        // Grading keeps its own order.
        #expect(LogicalSolver.killer.techniques.map(\.id).firstIndex(of: .innieOutie1)! > LogicalSolver.killer.techniques.map(\.id).firstIndex(of: .nakedTriple)!)
    }

    @Test(arguments: [Tier.medium, .hard], [1, 2])
    func aStepThatUnlocksADigitSaysWhichOne(tier: Tier, seed: Int) throws {
        var rng = SplitMix64(seed: UInt64(seed * 7 + tier.rawValue))
        let puzzle = try #require(KillerGenerator().generate(tier: tier, using: &rng))
        var g = GameSession(puzzle: puzzle)
        g.setAutoCandidates(true)
        var unlocks = 0
        for _ in 0..<300 {
            let d = HintEngine.diagnose(g)
            guard case .step(let s, let then) = d else { break }
            if let then, let p = then.placements.first {
                unlocks += 1
                #expect(s.placements.isEmpty)
                #expect(puzzle.solution[p.cell] == p.digit)
                let last = HintText.message(d, level: HintText.levels(for: d), cages: puzzle.cages)
                if HintText.saysAlready(s, then) {
                    // The conclusion already names it ("r7c6 can only be 6"): no level just to repeat it.
                    #expect(HintText.levels(for: d) == HintText.nudgeLevels(s))
                    #expect(last.contains("\(HintText.cell(p.cell)) can only be \(p.digit)"))
                } else {
                    #expect(HintText.levels(for: d) == HintText.nudgeLevels(s) + 1)
                    #expect(last.hasSuffix(HintText.payoff(then)))
                }
                // The payoff is real: once the step is made, that digit is a single.
                var b = HintEngine.playerBoard(g)
                b.apply(s)
                #expect(HintEngine.singlesSolver.nextStep(on: b) != nil)
            }
            g.showMe(s)
        }
        #expect(unlocks > 0)
    }

    @Test func conclusionsSayWhatTheStepProves() {
        let unique = Step(technique: .uniqueCageCombination, patternCells: [0, 1], eliminations: [CellDigit(cell: 0, digit: 9)], digits: [1, 2])
        #expect(HintText.conclusion(unique) == "Its empty cells must be 1 and 2.")
        let combo = Step(technique: .cageCombination, patternCells: [0, 1],
                         patternCandidates: [0, 1].flatMap { c in [1, 2, 3, 4, 5, 6, 7, 8, 9].map { CellDigit(cell: c, digit: $0) } },
                         eliminations: [0, 1].flatMap { c in [8, 9].map { CellDigit(cell: c, digit: $0) } })
        #expect(HintText.conclusion(combo) == "So 8 and 9 are out of r1c1 and r1c2.")
        let narrow = Step(technique: .cageCombination, patternCells: [0, 1],
                          patternCandidates: [0, 1].flatMap { c in (1...9).map { CellDigit(cell: c, digit: $0) } },
                          eliminations: [0, 1].flatMap { c in (5...9).map { CellDigit(cell: c, digit: $0) } })
        #expect(HintText.conclusion(narrow) == "So r1c1 and r1c2 can only be 1–4.")
        let pointing = Step(technique: .pointing, patternCells: [0, 1], eliminations: [CellDigit(cell: 5, digit: 6), CellDigit(cell: 7, digit: 6)], digits: [6])
        #expect(HintText.conclusion(pointing) == "So 6 is out of r1c6 and r1c8.")
        #expect(HintText.message(.step(pointing), level: 3).hasSuffix("So 6 is out of r1c6 and r1c8."))
        #expect(!HintText.message(.step(pointing), level: 2).contains("So "))
    }

    @Test func showMeThatOnlyPencilsIsNotAReveal() throws {
        var rng = SplitMix64(seed: 3)
        let puzzle = try #require(KillerGenerator().generate(tier: .hard, using: &rng))
        var g = GameSession(puzzle: puzzle)
        let cage = try #require(puzzle.cages.first { $0.cells.allSatisfy { puzzle.givens[$0] == 0 } })
        let cell = cage.cells[0]
        let step = Step(technique: .cageCombination, patternCells: cage.cells,
                        eliminations: [CellDigit(cell: cell, digit: puzzle.solution[cell] % 9 + 1)])
        #expect(g.offersPencil(.step(step)))
        g.showMe(step)
        #expect(g.log.reveals == 0)
        #expect(!g.notes[cell].isEmpty)
        #expect(!g.offersPencil(.step(step)))
    }
}

@Suite struct HumanMathdokuHintTests {
    let p = MathdokuPuzzle.sample4

    @Test func nakedSingleNamesItsCell() {
        let step = MathStep(technique: .nakedSingle, placements: [CellDigit(cell: 5, digit: 4)], cells: [5], digits: [4])
        #expect(MathHintText.message(.step(step), level: 3, puzzle: p) == "Try Naked Single with 4 in r2c2.")
    }

    @Test func cageStepsSayWhatTheCageMustBe() {
        // Cells 0 and 1 share row 1, so 1 and 2 must both appear.
        let step = MathStep(technique: .cageArithmetic, eliminations: [CellDigit(cell: 0, digit: 3)], cells: [0, 1],
                            regions: [.cage(0)], options: [0: CandidateSet([1, 2]), 1: CandidateSet([1, 2])])
        #expect(MathHintText.conclusion(step, p) == "Its empty cells must be 1 and 2.")
        let uneven = MathStep(technique: .cageArithmetic, eliminations: [CellDigit(cell: 0, digit: 3)], cells: [0, 1],
                              regions: [.cage(0)], options: [0: CandidateSet([1, 2]), 1: CandidateSet([1, 2, 4])])
        #expect(MathHintText.conclusion(uneven, p) == "So r1c1 can only be 1 or 2.")
    }

    @Test func aStepWithAPayoffGetsAFourthLevel() {
        let step = MathStep(technique: .cageArithmetic, eliminations: [CellDigit(cell: 0, digit: 3)], cells: [0, 1], regions: [.cage(0)])
        let next = MathStep(technique: .hiddenSingle, placements: [CellDigit(cell: 1, digit: 2)], cells: [1], digits: [2], regions: [.row(0)])
        let d = MathHintDiagnosis.step(step, then: next)
        #expect(MathHintText.levels(for: d) == 4)
        #expect(MathHintText.message(d, level: 4, puzzle: p).hasSuffix("That leaves r1c2 as the only place for 2 in row 1."))
        #expect(!MathHintText.message(d, level: 3, puzzle: p).contains("That leaves"))
    }

    @Test(arguments: [Tier.medium, .hard])
    func partialMarksKeepHintsInsideWhatThePlayerPencilled(tier: Tier) throws {
        var rng = SplitMix64(seed: UInt64(tier.rawValue))
        let puzzle = try #require(MathdokuGenerator().generate(tier: tier, using: &rng, deadline: .now + .seconds(60)))
        var g = MathdokuSession(puzzle: puzzle)
        let n = puzzle.n
        let settings = GameSettings()
        for round in 0..<400 {
            // Pencil one more row each round with what the clue allows (a careful player's marks).
            let row = round % n
            let board = MathdokuHintEngine.playerBoard(g)
            g.inputMode = .candidate
            for c in (row * n)..<(row * n + n) where g.entries[c] == 0 && g.notes[c].isEmpty {
                g.selected = c
                for d in board.candidates[c].digits { g.input(d, settings: settings) }
            }
            g.inputMode = .normal
            let d = MathdokuHintEngine.diagnose(g)
            switch d {
            case .step(let s, _):
                #expect(s.placements.allSatisfy { puzzle.solution[$0.cell] == $0.digit })
                #expect(!s.eliminations.contains { puzzle.solution[$0.cell] == $0.digit })
                if !MathdokuHintEngine.noNotesNeeded.contains(s.technique) {
                    let shown = g.displayedNotes()
                    #expect(!s.cells.contains { g.entries[$0] == 0 && shown[$0].isEmpty }, "\(s.technique) uses un-pencilled cells")
                }
                g.showMe(s)
            case .incomplete:
                continue
            case .solved:
                return
            default:
                Issue.record("unexpected \(d)")
                return
            }
        }
        Issue.record("did not finish")
    }
}

/// When no step gives a digit at once, hints skip tidying the next digit doesn't need.
@Suite struct HintsTowardADigitTests {
    let lib = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/Library")

    func load<T: Decodable>(_ name: String, _ count: Int = 3) throws -> [T] {
        Array(try JSONDecoder().decode([T].self, from: Data(contentsOf: lib.appendingPathComponent("\(name).json"))).prefix(count))
    }

    /// Following hints with Auto Pencil on: every skip is a real step on the board the player sees
    /// (its eliminations are there to make, and true), never a forcing chain, and the puzzle still
    /// gets solved.
    @Test(arguments: [Tier.medium, .hard, .expert, .fiendish])
    func killerSkipsAreRealStepsAndStillSolve(tier: Tier) throws {
        var skips = 0
        for puzzle: Puzzle in try load("killer-\(tier.name)") {
            var g = GameSession(puzzle: puzzle)
            g.setAutoCandidates(true)
            for _ in 0..<400 {
                let board = HintEngine.playerBoard(g)
                let solver = HintEngine.solver(for: .killer)
                if let toward = HintEngine.firstStepTowardDigit(on: board, solver: solver) {
                    skips += 1
                    #expect(toward != solver.nextStep(on: board))
                    #expect(toward.technique.tier < .nightmare)
                    #expect(!toward.eliminations.isEmpty)
                    #expect(toward.eliminations.allSatisfy { board.candidates[$0.cell].contains($0.digit) && puzzle.solution[$0.cell] != $0.digit })
                }
                guard case .step(let s, _) = HintEngine.diagnose(g) else { break }
                g.showMe(s)
            }
            #expect(g.isComplete, "\(puzzle.id)")
        }
        #expect(skips > 0)
    }

    @Test(arguments: [Tier.medium, .hard, .fiendish])
    func mathdokuSkipsAreRealStepsAndStillSolve(tier: Tier) throws {
        var skips = 0
        for puzzle: MathdokuPuzzle in try load("mathdoku-\(tier.name)") {
            var g = MathdokuSession(puzzle: puzzle)
            g.setAutoCandidates(true)
            for _ in 0..<400 {
                let board = MathdokuHintEngine.playerBoard(g)
                if let toward = MathdokuHintEngine.firstStepTowardDigit(on: board) {
                    skips += 1
                    #expect(toward != MathdokuSolver.nextStep(on: board))
                    #expect(toward.technique.level <= 3)
                    #expect(!toward.eliminations.isEmpty)
                    #expect(toward.eliminations.allSatisfy { board.candidates[$0.cell].contains($0.digit) && puzzle.solution[$0.cell] != $0.digit })
                }
                guard case .step(let s, _) = MathdokuHintEngine.diagnose(g) else { break }
                g.showMe(s)
            }
            #expect(g.isComplete, "\(puzzle.id)")
        }
        #expect(skips > 0)
    }

    /// The step a skip lands on reads only candidates the skipped steps leave alone, so it's there to
    /// be found on the player's board exactly as described.
    @Test(arguments: ["killer-hard", "killer-fiendish"])
    func aSkipLandsOnAStepTheTidyingDoesNotChange(file: String) throws {
        var checked = 0
        for puzzle: Puzzle in try load(file, 4) {
            var g = GameSession(puzzle: puzzle)
            g.setAutoCandidates(true)
            for _ in 0..<400 {
                let board = HintEngine.playerBoard(g)
                let solver = HintEngine.solver(for: .killer)
                if let toward = HintEngine.firstStepTowardDigit(on: board, solver: solver) {
                    // Replay the solver to the chosen step: everything it reads must match the board now.
                    var b = board
                    while let s = solver.nextStep(on: b), s != toward, s.placements.isEmpty { b.apply(s) }
                    for c in toward.patternCells { #expect(b.candidates[c] == board.candidates[c]) }
                    // Harder steps link their cells through shared houses: those must match too.
                    if toward.technique.tier > .expert {
                        for h in Geometry.houses where h.filter(toward.patternCells.contains).count >= 2 {
                            for c in h { #expect(b.candidates[c] == board.candidates[c]) }
                        }
                    }
                    for r in toward.regions { for c in r.cells { for d in toward.digits {
                        #expect(b.candidates[c].contains(d) == board.candidates[c].contains(d))
                    } } }
                    checked += 1
                }
                guard case .step(let s, _) = HintEngine.diagnose(g) else { break }
                g.showMe(s)
            }
        }
        #expect(checked > 10)
    }
}
