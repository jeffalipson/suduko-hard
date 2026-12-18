import SudokuCore

public enum HintText {
    /// "row 4", "column 2", "box 5" (1-based, as players count).
    public static func region(_ r: Region) -> String {
        switch r {
        case .row(let i): return "row \(i + 1)"
        case .column(let i): return "column \(i + 1)"
        case .box(let i): return "box \(i + 1)"
        }
    }

    public static func cell(_ c: Int) -> String { "r\(Geometry.row(c) + 1)c\(Geometry.col(c) + 1)" }

    /// "the 15 cage at r3c4" (its top-left cell, where the total is printed).
    public static func cage(_ cage: Cage) -> String { "the \(cage.sum) cage at \(cell(cage.cells.min() ?? 0))" }

    /// How a nudge opens: "Look for an X-Wing", "Look for Pointing", "Use the 45 Rule (One House)".
    static func opening(_ t: TechniqueID) -> String {
        let name = t.displayName
        switch t {
        case .pointing, .cageCombination: return "Look for \(name)"
        case .innieOutie1, .innieOutie2, .innieOutieMulti: return "Use the \(name)"
        default:
            let an = ["A", "E", "I", "O", "X"].contains { name.hasPrefix($0) }
            return "Look for \(an ? "an" : "a") \(name)"
        }
    }

    /// How many increasingly specific nudges a step has: technique, then digit (if any), then place.
    public static func nudgeLevels(_ step: Step) -> Int { step.digits.isEmpty ? 2 : 3 }

    /// Level 1 names the technique, level 2 adds the digit, level 3 adds where to look. `cages` lets a
    /// cage step name its cage ("in the 15 cage at r3c4") instead of a nearby cell.
    public static func nudge(_ step: Step, level: Int, cages: [Cage] = []) -> String {
        var text = opening(step.technique)
        let digitsGiven = !step.digits.isEmpty
        if level >= 2 && digitsGiven { text += " on \(step.digits.map(String.init).joined(separator: "/"))" }
        if level >= (digitsGiven ? 3 : 2) {
            // Cage techniques name their cage; a cage-locked digit also says which house it clears.
            if step.technique.isKillerOnly, step.patternCells.count > 1,
               let c = cages.first(where: { Set($0.cells) == Set(step.patternCells) }) {
                text += " in \(cage(c))"
                if step.technique == .cageLockedDigit, let house = step.regions.first { text += ", along \(region(house))" }
            } else if !step.regions.isEmpty {
                text += " in " + step.regions.prefix(2).map(region).joined(separator: " and ")
            } else if step.patternCells.count == 1 {
                text += " in \(cell(step.patternCells[0]))"
            } else if let first = step.patternCells.min() {
                text += " around \(cell(first))"
            }
        }
        text += "."
        // The most specific nudge also says what the step proves, so it reads as a reason, not a riddle.
        if level >= nudgeLevels(step), let so = conclusion(step) { text += " " + so }
        return text
    }

    /// What an elimination step proves, in a player's words: "So r7c6 can only be 8 or 9." or
    /// "So 6 is out of r3c4 and r3c7." Nil for placements (the nudge already names the digit).
    public static func conclusion(_ step: Step) -> String? {
        guard step.placements.isEmpty, !step.eliminations.isEmpty else { return nil }
        if step.technique == .uniqueCageCombination {
            return "Its empty cells must be \(digits(step.digits, "and"))."
        }
        if step.technique == .cageCombination || step.technique == .innieOutie1 {
            // What's left in each cell the step touches (the pattern's candidates minus the eliminations).
            var before: [Int: CandidateSet] = [:]
            for cd in step.patternCandidates { before[cd.cell, default: .empty].insert(cd.digit) }
            let touched = orderedCells(step.eliminations.map(\.cell))
            if touched.allSatisfy({ before[$0] != nil }) {
                var groups: [(cells: [Int], left: CandidateSet)] = []
                for c in touched {
                    let left = step.eliminations.filter { $0.cell == c }.reduce(before[c]!) { var s = $0; s.remove($1.digit); return s }
                    if let i = groups.firstIndex(where: { $0.left == left }) { groups[i].cells.append(c) } else { groups.append(([c], left)) }
                }
                if groups.count <= 3, groups.allSatisfy({ !$0.left.isEmpty && $0.left.count <= 4 }) {
                    return "So " + groups.map { "\(cells($0.cells)) can only be \(digits($0.left.digits, "or"))" }
                        .joined(separator: "; ") + "."
                }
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
        return "So " + byCells.map { "\(HintText.digits($0.digits, "and")) \($0.digits.count > 1 ? "are" : "is") out of \(cells(orderedCells($0.cells)))" }
            .joined(separator: "; ") + "."
    }

    /// The step's conclusion already names the digit it unlocks ("r9c3 can only be 8"), so the payoff
    /// would only repeat it.
    static func saysAlready(_ step: Step, _ next: Step) -> Bool {
        guard let p = next.placements.first, let so = conclusion(step) else { return false }
        let phrase = "\(cell(p.cell)) can only be \(p.digit)"
        return so.contains(phrase + ".") || so.contains(phrase + ";")
    }

    /// The digit a step unlocks: "That leaves r2c7 as the only place for 1 in row 2."
    public static func payoff(_ next: Step) -> String {
        guard let p = next.placements.first else { return "" }
        if next.technique == .hiddenSingle, let r = next.regions.first {
            return "That leaves \(cell(p.cell)) as the only place for \(p.digit) in \(region(r))."
        }
        return "That leaves \(cell(p.cell)) as \(p.digit)."
    }

    static func orderedCells(_ cs: [Int]) -> [Int] { Array(Set(cs)).sorted() }

    /// "r1c1", "r1c1 and r1c2", "r1c1, r1c2 and r1c3"; past four, "r1c1, r1c2, r1c3 and 3 more cells".
    static func cells(_ cs: [Int]) -> String {
        let names = cs.map(cell)
        if names.count > 4 { return names.prefix(3).joined(separator: ", ") + " and \(names.count - 3) more cells" }
        return list(names, "and")
    }

    /// Digits with runs of three or more as ranges: "8 or 9", "1–7", "1–4, 6 or 7".
    static func digits(_ ds: [Int], _ word: String) -> String {
        var parts: [String] = []
        var run: [Int] = []
        func flush() {
            if run.count >= 3 { parts.append("\(run[0])–\(run[run.count - 1])") } else { parts += run.map(String.init) }
            run = []
        }
        for d in Set(ds).sorted() {
            if let last = run.last, d != last + 1 { flush() }
            run.append(d)
        }
        flush()
        return list(parts, word)
    }

    /// "a", "a and b", "a, b and c" (or "or").
    static func list(_ items: [String], _ word: String) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " \(word) " + items[items.count - 1]
    }

    /// The most specific nudge.
    public static func nudge(_ step: Step, cages: [Cage] = []) -> String { nudge(step, level: nudgeLevels(step), cages: cages) }

    /// How many increasingly specific messages a diagnosis has. A wrong digit ends at its cell (erase
    /// it); a crossed-out answer goes one further and names the digit.
    public static func levels(for d: HintDiagnosis) -> Int {
        switch d {
        case .step(let step, let then): return nudgeLevels(step) + (then.map { saysAlready(step, $0) } == false ? 1 : 0)
        case .mistake(_, .wrongDigit): return 3
        case .mistake: return 4
        default: return 1
        }
    }

    /// The level at which a mistake hint names the exact cell (and flags it, like Check).
    public static let mistakeCellLevel = 3

    /// The hint text at a given level (clamped to the diagnosis's levels). `answer` is the mistake
    /// cell's answer, shown at the last level of a crossed-out-answer mistake.
    public static func message(_ d: HintDiagnosis, level: Int, cages: [Cage] = [], answer: Int? = nil) -> String {
        let level = max(1, min(level, levels(for: d)))
        switch d {
        case .solved:
            return "The puzzle is solved."
        case .mistake(let c, let kind):
            switch kind {
            case .wrongDigit:
                var text = "One of the digits on the board is wrong."
                if level == 2 { text += " It's in box \(Geometry.box(c) + 1)." }
                if level >= 3 { text += " It's \(cell(c))." }
                return text
            case .removedAnswer:
                var text = "You crossed out a candidate that's the right digit."
                if level == 2 { text += " It's in box \(Geometry.box(c) + 1)." }
                if level == 3 { text += " It's \(cell(c))." }
                if level >= 4 {
                    text = answer.map { "\(cell(c)) can still be \($0)." } ?? text + " It's \(cell(c))."
                }
                return text
            }
        case .incomplete(let r):
            return "The next step needs every candidate pencilled in \(region(r)). Fill them in, or turn on Auto Pencil."
        case .incompleteCage(let c):
            return "The next step needs every candidate pencilled in \(cage(c)). Fill them in, or turn on Auto Pencil."
        case .step(let s, let then):
            // One level past the nudges: the digit the step unlocks.
            if let then, level > nudgeLevels(s), !saysAlready(s, then) { return nudge(s, level: level, cages: cages) + " " + payoff(then) }
            return nudge(s, level: level, cages: cages)
        case .beyond:
            return "This position needs reasoning beyond the hint engine."
        }
    }

    /// The most specific message.
    public static func message(_ d: HintDiagnosis, cages: [Cage] = [], answer: Int? = nil) -> String {
        message(d, level: levels(for: d), cages: cages, answer: answer)
    }

    /// Whether the hint should offer to turn on Auto candidates.
    public static func offersAutoCandidates(_ d: HintDiagnosis) -> Bool {
        switch d {
        case .incomplete, .incompleteCage: return true
        default: return false
        }
    }

    /// The one-tap fix a mistake hint offers once it has named the cell: erase a wrong digit, or put the
    /// missing answer back among the marks.
    public static func fixLabel(_ d: HintDiagnosis, level: Int) -> String? {
        switch d {
        case .mistake(_, .wrongDigit) where level >= mistakeCellLevel: return "Erase it"
        case .mistake where level >= 4: return "Put it back"
        default: return nil
        }
    }
}
