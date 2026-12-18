import SudokuCore

public enum MathHintDiagnosis: Equatable, Sendable {
    case solved
    /// Something Check would flag.
    case mistake(cell: Int, kind: MistakeKind)
    /// The next step needs pencil marks the player hasn't made yet.
    case incomplete(MathRegion)
    /// `then`: the digit the step unlocks straight away, when one follows.
    case step(MathStep, then: MathStep? = nil)
    /// Nothing in the catalogue applies.
    case beyond

    public var isMistake: Bool {
        if case .mistake = self { return true }
        return false
    }
}

public enum MathdokuHintEngine {
    /// Techniques a player can use without pencil marks.
    static let noNotesNeeded: Set<MathTechnique> = [.nakedSingle, .hiddenSingle, .cageArithmetic]

    static let singles: [MathTechnique] = [.nakedSingle, .hiddenSingle]

    public static func diagnose(_ session: MathdokuSession) -> MathHintDiagnosis {
        if session.isComplete { return .solved }
        for c in 0..<session.cellCount where session.isWrong(c) { return .mistake(cell: c, kind: .wrongDigit) }
        for c in 0..<session.cellCount where session.ruledOutAnswer(c) { return .mistake(cell: c, kind: .removedAnswer) }
        let shown = usableNotes(session)
        let board = playerBoard(session)
        let solution = session.puzzle.solution
        guard let step = MathdokuSolver.nextStep(on: board) else { return .beyond }
        func bareCell(of s: MathStep) -> Int? {
            guard !noNotesNeeded.contains(s.technique) else { return nil }
            return s.cells.first { session.entries[$0] == 0 && shown[$0].isEmpty }
        }
        guard let bare = bareCell(of: step) else {
            // As a person would: of the steps this easy, take one that gives a digit to place.
            guard step.placements.isEmpty else { return .step(step) }
            let options = alternatives(to: step, on: board).filter { bareCell(of: $0) == nil }
            for s in options {
                if let next = unlocked(by: s, on: board, solution: solution) { return .step(s, then: next) }
            }
            // None gives a digit at once: skip tidying the next digit doesn't need, else take the step
            // that reaches a digit soonest.
            if let toward = firstStepTowardDigit(on: board), bareCell(of: toward) == nil { return .step(toward) }
            return .step(soonestToDigit(options, on: board) ?? step)
        }
        // The easiest step runs through cells the player hasn't pencilled: look for one of the same
        // difficulty in the part they have pencilled before asking for marks.
        if let visible = visibleStep(board: board, bare: Set((0..<session.cellCount).filter { session.entries[$0] == 0 && shown[$0].isEmpty }),
                                     solution: solution, upTo: step.technique.level),
           bareCell(of: visible) == nil {
            return .step(visible, then: unlocked(by: visible, on: board, solution: solution))
        }
        return .incomplete(step.regions.first { region(region: $0, contains: bare, in: session) } ?? .row(bare / session.n))
    }

    /// Steps no harder than `first` found on `board` as it stands: `first`, the first instance of each
    /// later technique of the same level, and Cage Arithmetic in every cage.
    static func alternatives(to first: MathStep, on board: MathdokuBoard) -> [MathStep] {
        // Contradiction (level 4) is trial and error: nothing to weigh it against.
        guard first.technique.level <= 3, let start = MathdokuSolver.order.firstIndex(of: first.technique) else { return [first] }
        var out = [first]
        for t in MathdokuSolver.order[start...] where t.level <= first.technique.level {
            if t == .cageArithmetic {
                out += MathdokuSolver.cageArithmeticSteps(on: board).filter { $0 != first }
            } else if t != first.technique, let s = MathdokuSolver.step(t, on: board) {
                out.append(s)
            }
        }
        return out
    }

    /// The first step the next digit depends on: runs the solver ahead (below Contradiction) to the first
    /// placement, then works back from it. A step counts if it removes a candidate that a later counted
    /// step, or the placement, looks at: its cells, the cages they're in, and its rows, columns and
    /// cages for its digits. Steps before that one are tidying a person would skip. Nil if the run is
    /// short anyway, reaches no digit, or the first step already counts.
    static func firstStepTowardDigit(on board: MathdokuBoard, budget: Int = 30) -> MathStep? {
        var b = board
        var run: [MathStep] = []
        var goal: MathStep?
        for _ in 0..<budget {
            guard let s = MathdokuSolver.nextStep(on: b, maxLevel: 3) else { return nil }
            if !s.placements.isEmpty { goal = s; break }
            run.append(s)
            b.apply(s)
        }
        guard let goal, run.count > 1 else { return nil }
        let n = board.n
        func cells(of region: MathRegion) -> [Int] {
            switch region {
            case .row(let r): (0..<n).map { r * n + $0 }
            case .column(let c): (0..<n).map { $0 * n + c }
            case .cage(let i): board.cages[i].cells
            }
        }
        var watched = Set<Int>()   // cell * 16 + digit
        func watch(_ s: MathStep) {
            var own = Set(s.cells + s.placements.map(\.cell))
            for cage in board.cages where cage.cells.contains(where: own.contains) { own.formUnion(cage.cells) }
            for c in own { for d in 1...n { watched.insert(c * 16 + d) } }
            let digits = s.digits.isEmpty ? Array(1...n) : s.digits
            for c in s.regions.flatMap(cells(of:)) { for d in digits { watched.insert(c * 16 + d) } }
        }
        watch(goal)
        var first: Int?
        for i in run.indices.reversed() where run[i].eliminations.contains(where: { watched.contains($0.cell * 16 + $0.digit) }) {
            first = i
            watch(run[i])
        }
        guard let first, first > 0 else { return nil }
        return run[first]
    }

    /// Of `options` (easiest first), the one after which a digit can be placed in the fewest further
    /// steps no harder than it; ties go to the easier. Nil when none reaches a digit within a few steps.
    static func soonestToDigit(_ options: [MathStep], on board: MathdokuBoard, depth: Int = 4) -> MathStep? {
        guard options.count > 1, let level = options.map(\.technique.level).max() else { return nil }
        var best: (step: MathStep, steps: Int)?
        for option in options.prefix(24) {
            var b = board
            b.apply(option)
            for n in 1...((best?.steps ?? depth + 1) - 1) {
                guard let next = MathdokuSolver.nextStep(on: b, maxLevel: level) else { break }
                if !next.placements.isEmpty { best = (option, n); break }
                b.apply(next)
            }
            if best?.steps == 1 { break }
        }
        return best?.step
    }

    /// The single `step` makes available straight away, if any (checked against the answer).
    static func unlocked(by step: MathStep, on board: MathdokuBoard, solution: [Int]) -> MathStep? {
        guard step.placements.isEmpty, !step.eliminations.isEmpty else { return nil }
        var b = board
        b.apply(step)
        for t in singles {
            if let next = MathdokuSolver.step(t, on: b), let p = next.placements.first {
                return solution[p.cell] == p.digit ? next : nil
            }
        }
        return nil
    }

    /// The first step whose pattern avoids un-pencilled cells, no harder than `level`. Steps through
    /// those cells are skipped by applying their (answer-checked) effects to those cells only, so the
    /// search moves on while pencilled cells keep exactly what the player sees. The step returned is
    /// trimmed to eliminations that are real on the player's board.
    static func visibleStep(board: MathdokuBoard, bare: Set<Int>, solution: [Int], upTo level: Int) -> MathStep? {
        var masked = board
        for _ in 0..<60 {
            guard let s = MathdokuSolver.nextStep(on: masked, maxLevel: level) else { return nil }
            let touched = s.cells + s.placements.map(\.cell)
            let sound = s.placements.allSatisfy { solution[$0.cell] == $0.digit } && s.eliminations.allSatisfy { solution[$0.cell] != $0.digit }
            if sound && (noNotesNeeded.contains(s.technique) || !touched.contains(where: bare.contains)) {
                let eliminations = s.eliminations.filter { board.candidates[$0.cell].contains($0.digit) }
                if !eliminations.isEmpty || !s.placements.isEmpty {
                    return MathStep(technique: s.technique, placements: s.placements, eliminations: eliminations,
                                    cells: s.cells, digits: s.digits, regions: s.regions, options: s.options)
                }
            }
            var progressed = false
            for e in s.eliminations where bare.contains(e.cell) && solution[e.cell] != e.digit && masked.candidates[e.cell].contains(e.digit) {
                masked.candidates[e.cell].remove(e.digit)
                progressed = true
            }
            for p in s.placements where bare.contains(p.cell) && solution[p.cell] == p.digit && masked.values[p.cell] == 0 {
                masked.candidates[p.cell] = CandidateSet([p.digit])
                progressed = true
            }
            if !progressed { return nil }
        }
        return nil
    }

    static func region(region: MathRegion, contains cell: Int, in s: MathdokuSession) -> Bool {
        switch region {
        case .row(let r): cell / s.n == r
        case .column(let c): cell % s.n == c
        case .cage(let i): s.puzzle.cages[i].cells.contains(cell)
        }
    }

    /// What the player knows: their digits, their notes where they made any, and elsewhere what the
    /// row, column and cage clue allow (what Auto Pencil would show), since that's read off the clue.
    public static func playerBoard(_ session: MathdokuSession) -> MathdokuBoard {
        var board = MathdokuBoard(n: session.n, cages: session.puzzle.cages, values: session.entries)
        let shown = usableNotes(session)
        for cage in session.puzzle.cages {
            let possible = cage.possibleDigits(n: session.n)
            for c in cage.cells where session.entries[c] == 0 && shown[c].isEmpty {
                board.candidates[c] = board.candidates[c].intersection(possible)
            }
        }
        for c in 0..<session.cellCount where session.entries[c] == 0 && !shown[c].isEmpty {
            board.candidates[c] = shown[c].intersection(board.candidates[c])
        }
        return board
    }

    /// Notes the hint may build on; the player's own marks that leave out the answer are set aside.
    static func usableNotes(_ session: MathdokuSession) -> [CandidateSet] {
        let shown = session.displayedNotes()
        guard !session.autoCandidateMode else { return shown }
        return (0..<session.cellCount).map { c in shown[c].contains(session.puzzle.solution[c]) ? shown[c] : .empty }
    }
}

/// Graduated hint wording: technique, then digit, then where.
public enum MathHintText {
    public static func levels(for diagnosis: MathHintDiagnosis) -> Int {
        switch diagnosis {
        case .step(let step, let then): then.map { saysAlready(step, $0) } == false ? 4 : 3
        case .mistake: 3
        default: 1
        }
    }

    public static func message(_ d: MathHintDiagnosis, level: Int, puzzle: MathdokuPuzzle) -> String {
        switch d {
        case .solved:
            return "Solved."
        case .beyond:
            return "No technique in the app finds the next step from here. Check your digits, or try Reveal."
        case .incomplete(let region):
            return "This hint needs pencil marks in \(name(region, puzzle)). Fill them in, or turn on Auto Pencil."
        case .mistake(let cell, let kind):
            let first = kind == .wrongDigit ? "One of the digits on the board is wrong." : "One of your crossed-out candidates was the right digit."
            switch level {
            case ...1: return first
            case 2: return "\(first) It's in row \(cell / puzzle.n + 1)."
            default: return "\(first) It's r\(cell / puzzle.n + 1)c\(cell % puzzle.n + 1)."
            }
        case .step(let step, let then):
            let t = step.technique
            let n = puzzle.n
            // Cage steps are about the cage, so they name it rather than a list of digits.
            let cageStep = t == .cageArithmetic || t == .cagePair
            var places = step.regions.prefix(cageStep ? 2 : 1).map { name($0, puzzle) }
            if t == .nakedSingle, let c = step.cells.first { places = [cell(c, n)] }
            let place = places.isEmpty ? "" : " in " + places.joined(separator: " and ")
            switch level {
            case ...1:
                return "Try \(t.name)."
            case 2:
                if cageStep { return "Try \(t.name)\(place)." }
                return step.digits.isEmpty ? "Try \(t.name)." : "Try \(t.name) with \(digitList(step.digits))."
            default:
                var text = cageStep || step.digits.isEmpty ? "Try \(t.name)\(place)." : "Try \(t.name) with \(digitList(step.digits))\(place)."
                if let so = conclusion(step, puzzle) { text += " " + so }
                if level >= 4, let then, !saysAlready(step, then) { text += " " + payoff(then, puzzle) }
                return text
            }
        }
    }

    static func cell(_ c: Int, _ n: Int) -> String { "r\(c / n + 1)c\(c % n + 1)" }

    /// What an elimination step proves: "The 2× cage must be 1 and 2.", "So r1c1 can only be 3 or 4.",
    /// "So 6 is out of r2c1 and r2c4." Nil for placements.
    public static func conclusion(_ step: MathStep, _ puzzle: MathdokuPuzzle) -> String? {
        guard step.placements.isEmpty, !step.eliminations.isEmpty else { return nil }
        let n = puzzle.n
        if !step.options.isEmpty {
            // One cage whose empty cells share the same digits, exactly as many as cells: it must be those.
            if case .cage(let ci)? = step.regions.first, step.regions.count == 1 {
                let sets = Set(step.options.values)
                // Only when the cells all share a line: elsewhere a Mathdoku cage may repeat a digit.
                let cs = Array(step.options.keys)
                let oneLine = Set(cs.map { $0 / n }).count == 1 || Set(cs.map { $0 % n }).count == 1
                if oneLine, sets.count == 1, let only = sets.first, only.count == step.options.count, only.count > 1 {
                    let all = step.options.count == puzzle.cages[ci].cells.count
                    return "\(all ? "It" : "Its empty cells") must be \(HintText.digits(only.digits, "and"))."
                }
            }
            let touched = Array(Set(step.eliminations.map(\.cell))).sorted()
            var groups: [(cells: [Int], left: CandidateSet)] = []
            for c in touched {
                guard let left = step.options[c] else { groups = []; break }
                if let i = groups.firstIndex(where: { $0.left == left }) { groups[i].cells.append(c) } else { groups.append(([c], left)) }
            }
            if !groups.isEmpty, groups.count <= 3, groups.allSatisfy({ !$0.left.isEmpty && $0.left.count <= 4 }) {
                return "So " + groups.map { "\(cells($0.cells, n)) can only be \(HintText.digits($0.left.digits, "or"))" }
                    .joined(separator: "; ") + "."
            }
        }
        // Digits that leave the same cells go together: "8 and 9 are out of r8c6 and r9c6".
        var byCells: [(cells: [Int], digits: [Int])] = []
        let cellSets = Dictionary(grouping: step.eliminations, by: \.digit).mapValues { Array(Set($0.map(\.cell))).sorted() }
        for d in cellSets.keys.sorted() {
            let cs = cellSets[d]!
            if let i = byCells.firstIndex(where: { $0.cells == cs }) { byCells[i].digits.append(d) } else { byCells.append((cs, [d])) }
        }
        if byCells.count > 3 { return "So \(step.eliminations.count) candidates can go." }
        return "So " + byCells.map { "\(HintText.digits($0.digits, "and")) \($0.digits.count > 1 ? "are" : "is") out of \(cells(Array(Set($0.cells)).sorted(), n))" }
            .joined(separator: "; ") + "."
    }

    /// The step's conclusion already names the digit it unlocks, so the payoff would only repeat it.
    static func saysAlready(_ step: MathStep, _ next: MathStep) -> Bool {
        guard let p = next.placements.first, next.technique == .nakedSingle else { return false }
        return step.options[p.cell] == CandidateSet([p.digit])
    }

    /// The digit a step unlocks: "That leaves r2c4 as the only place for 3 in row 2."
    public static func payoff(_ next: MathStep, _ puzzle: MathdokuPuzzle) -> String {
        guard let p = next.placements.first else { return "" }
        if next.technique == .hiddenSingle, let r = next.regions.first {
            return "That leaves \(cell(p.cell, puzzle.n)) as the only place for \(p.digit) in \(name(r, puzzle))."
        }
        return "That leaves \(cell(p.cell, puzzle.n)) as \(p.digit)."
    }

    static func cells(_ cs: [Int], _ n: Int) -> String {
        let names = cs.map { cell($0, n) }
        if names.count > 4 { return names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more cells" }
        return HintText.list(names, "and")
    }

    /// "4", "3 and 5", "1, 4 and 6"; runs of three or more collapse to a range: "1–9", "2–4 and 7".
    public static func digitList(_ digits: [Int]) -> String {
        var parts: [String] = []
        var run: [Int] = []
        func flush() {
            if run.count >= 3 { parts.append("\(run[0])–\(run[run.count - 1])") } else { parts += run.map(String.init) }
            run = []
        }
        for d in Set(digits).sorted() {
            if let last = run.last, d != last + 1 { flush() }
            run.append(d)
        }
        flush()
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }

    public static func name(_ region: MathRegion, _ puzzle: MathdokuPuzzle) -> String {
        switch region {
        case .row(let r): return "row \(r + 1)"
        case .column(let c): return "column \(c + 1)"
        case .cage(let i):
            let cage = puzzle.cages[i]
            return cage.op == .hidden ? "the \(cage.target) cage" : "the \(cage.label) cage"
        }
    }

    /// Whether the hint should offer to turn on Auto Pencil.
    public static func offersAutoPencil(_ d: MathHintDiagnosis) -> Bool {
        if case .incomplete = d { return true }
        return false
    }
}

/// What each technique is, for the lesson sheet.
public enum MathLessonText {
    public static func summary(_ t: MathTechnique) -> String {
        switch t {
        case .nakedSingle: "A cell with only one possible digit."
        case .hiddenSingle: "A digit with only one possible cell in a row or column."
        case .cageArithmetic: "A cage's clue rules out digits."
        case .cageLineForced: "A cage must put a digit in a row or column."
        case .nakedPair: "Two cells, two digits."
        case .hiddenPair: "Two digits, two cells."
        case .nakedTriple: "Three cells, three digits."
        case .hiddenTriple: "Three digits, three cells."
        case .xWing: "A digit locked into a rectangle."
        case .swordfish: "An X-Wing across three rows."
        case .cagePair: "Two cages that share a line limit each other."
        case .contradiction: "If a digit breaks the puzzle, it can't go there."
        }
    }

    public static func body(_ t: MathTechnique) -> String {
        switch t {
        case .nakedSingle:
            "When a cell's pencil marks are down to one digit, that digit goes there."
        case .hiddenSingle:
            "Every row and column needs each digit once. If a digit fits in only one cell of a row or column, it goes there, even if that cell has other candidates."
        case .cageArithmetic:
            "List what can make the cage's clue. A two-cell 7+ in a 9×9 can be 1+6, 2+5 or 3+4, so 7, 8 and 9 can't go in it. A two-cell 12× can be 2×6, 3×4 or the reverse, never 1 or 5. Cells in the same row or column of a cage can't repeat a digit; cells that share neither can.\n\nFor a × cage, its prime factors tell you which digits it can use: 72× is 2³ · 3², so its digits are made of 2s and 3s (2, 3, 4, 6, 8, 9) and 5 and 7 are out. Touch and hold a × cage to see its prime factors."
        case .cageLineForced:
            "If every way to fill a cage puts a digit in the cage's part of one row or column, that digit can't appear anywhere else in that row or column."
        case .nakedPair:
            "Two cells in a row or column whose candidates are the same two digits must hold those two digits between them. Remove both digits from the rest of the line."
        case .hiddenPair:
            "If two digits can only go in the same two cells of a row or column, those cells hold those digits. Remove every other candidate from the two cells."
        case .nakedTriple:
            "Three cells in a line whose candidates use only three digits between them hold those three digits. Remove them from the rest of the line."
        case .hiddenTriple:
            "If three digits can only go in the same three cells of a line, those cells hold those digits. Remove every other candidate from them."
        case .xWing:
            "If a digit has exactly two spots in each of two rows, and those spots share the same two columns, the digit fills two corners of that rectangle. Remove it from the rest of both columns. It works with rows and columns swapped too."
        case .swordfish:
            "Like an X-Wing with three rows: if a digit's spots in three rows all fall in the same three columns, remove it from the rest of those columns."
        case .cagePair:
            "When two cages share a row or column, a filling of one can rule out fillings of the other. Keep only combinations that work together, and remove digits no surviving combination uses."
        case .contradiction:
            "Pick a cell with two or three candidates and suppose one of them is the answer. Follow the easier techniques. If the board breaks (a cell runs out of candidates, a cage can't be made, or a row needs a digit it can't hold), the supposed digit was wrong, so remove it."
        }
    }
}
