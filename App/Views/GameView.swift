import SwiftUI
import SudokuCore
import SudokuGame

struct GameView: View {
    let key: QueueKey
    /// Set for a daily puzzle: saved in its own slot, and solving it marks the day.
    var daily: DailyKey? = nil
    private var slot: String { daily?.slot ?? key.name }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var session: GameSession?
    @State private var showCageHelper = false
    @State private var showCompletion = false
    @State private var diagnosis: HintDiagnosis?
    @State private var hintLevel = 0
    @State private var showLesson = false
    /// Show me waits until the lesson sheet has closed, so a solving step can present completion.
    @State private var pendingShowMe: Step?
    /// Hint levels already logged for the current diagnosis (each counted once).
    @State private var loggedLevels: Set<String> = []
    @FocusState private var boardFocused: Bool
    @State private var colorMode = false
    @State private var activeColor = 1

    /// How many nudge levels the current hint has; the spotlight comes after them.
    private var nudgeLevels: Int { diagnosis.map(HintText.levels(for:)) ?? 1 }
    private var spotlightOn: Bool { hintStep != nil && hintLevel > nudgeLevels }

    private var hintStep: Step? {
        if case .step(let step, _) = diagnosis { return step }
        return nil
    }
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if let binding = Binding($session) {
                content(binding)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            // Opening a game (new or resumed) starts the clock; pausing only applies while away.
            guard var s = model.resumable(slot: slot) else { return }
            s.setPaused(false)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-auto") { s.setAutoCandidates(true) }   // screenshots
            if ProcessInfo.processInfo.arguments.contains("-nearlysolved") {   // UI tests: one cell left
                let open = (0..<81).filter { s.entries[$0] == 0 }
                for c in open.dropLast() {
                    s.selected = c
                    s.input(s.puzzle.solution[c], settings: GameSettings())
                }
                s.selected = open.last
            }
            #endif
            session = s
        }
        .onReceive(timer) { _ in
            // Only advances the clock; the game is saved on moves and when the app leaves the foreground.
            guard phase == .active, var s = session, !s.isComplete else { return }
            s.tick(1)
            session = s
        }
        .onDisappear {
            // Keep the clock's progress when leaving (moves save themselves; ticks don't).
            if let s = session, !s.isComplete { model.update(s, slot: slot) }
        }
        .onChange(of: phase) { _, new in
            if new != .active, var s = session, !s.isComplete { s.setPaused(true); session = s; model.update(s, slot: slot) }
        }
    }

    @ViewBuilder
    private func content(_ s: Binding<GameSession>) -> some View {
        GeometryReader { geo in
            switch GameLayout.choose(width: geo.size.width, height: geo.size.height) {
            case .stacked:
                StackedGameLayout(regular: regular) {
                    boardArea(s)
                } controls: {
                    controls(s, .row)
                } hint: {
                    hintBar(s)
                }
            case .sideBySide(let board):
                HStack(alignment: .top, spacing: 16) {
                    boardArea(s).frame(width: board, height: board)
                    // Scrolls only when the window is too short for the whole column.
                    ScrollView {
                        VStack(spacing: 16) {
                            controls(s, .column)
                            hintBar(s)
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(width: GameLayout.columnWidth)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .focusable()
        .focused($boardFocused)
        .focusEffectDisabled()
        .onAppear { boardFocused = true }
        .onChange(of: showLesson) { _, open in if !open { boardFocused = true } }
        .onChange(of: showCageHelper) { _, open in if !open { boardFocused = true } }
        .onKeyPress(phases: .down) { press in handleKey(press, s) }
        .regularWidthTypeBoost(regular)
        .navigationTitle("\(daily.map { "\($0.kind) · " } ?? "")\(key.mode.rawValue.capitalized) · \(key.tier.name.capitalized)")
        .navigationBarTitleDisplayMode(.inline)
        // Only the back arrow leaves the game: an edge swipe is too easy to trigger from the left column.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.left") { dismiss() }
                    .accessibilityIdentifier("backButton")
            }
            ToolbarItem(placement: .principal) {
                Text(Self.clock(s.wrappedValue.elapsed)).monospacedDigit().font(.headline).accessibilityIdentifier("clock")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(s.wrappedValue.isPaused ? "Resume" : "Pause", systemImage: s.wrappedValue.isPaused ? "play.fill" : "pause.fill") {
                    s.wrappedValue.setPaused(!s.wrappedValue.isPaused)
                    model.update(s.wrappedValue, slot: slot)
                }
                .accessibilityIdentifier("pauseButton")
                Menu {
                    Button("Check Cell") { s.wrappedValue.checkCell(); changed(s.wrappedValue) }
                    Button("Check Puzzle") { s.wrappedValue.checkPuzzle(); changed(s.wrappedValue) }
                    Button("Reveal Cell") { s.wrappedValue.revealCell(settings: model.settings); changed(s.wrappedValue) }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityIdentifier("gameMenu")
            }
        }
        .sheet(isPresented: $showCageHelper) { CageHelperView(session: s.wrappedValue) }
        .sheet(isPresented: $showLesson, onDismiss: {
            guard let step = pendingShowMe else { return }
            pendingShowMe = nil
            s.wrappedValue.showMe(step)
            diagnosis = nil
            hintLevel = 0
            changed(s.wrappedValue)
        }) {
            if let step = hintStep {
                LessonView(technique: step.technique, example: model.lessons[step.technique],
                           yours: (HintEngine.playerBoard(s.wrappedValue), step)) {
                    pendingShowMe = step
                }
            }
        }
        .sheet(isPresented: $showCompletion) {
            CompletionView(session: s.wrappedValue, mistakesCounted: GameRecordData.recordedMistakes(s.wrappedValue.log) != nil) {
                showCompletion = false
                dismiss()
            }
            .interactiveDismissDisabled()
        }
    }

    private var regular: Bool { sizeClass == .regular }

    @ViewBuilder private func boardArea(_ s: Binding<GameSession>) -> some View {
        ZStack {
            BoardView(session: s.wrappedValue, settings: model.settings,
                      spotlight: spotlightOn ? Set(hintStep?.patternCells ?? []) : [],
                      pattern: spotlightOn ? (hintStep?.patternCandidates ?? []) : [],
                      secondary: spotlightOn ? (hintStep?.groups.dropFirst(hintStep?.technique == .simpleColoring ? 1 : 0).flatMap { $0 } ?? []) : []) { cell in
                s.wrappedValue.selected = cell
                if colorMode {
                    s.wrappedValue.setColor(activeColor, at: cell)
                    changed(s.wrappedValue)
                }
            }
            .opacity(s.wrappedValue.isPaused ? 0 : 1)
            if s.wrappedValue.isPaused {
                Button {
                    s.wrappedValue.setPaused(false)
                    model.update(s.wrappedValue, slot: slot)
                } label: {
                    Label("Resume", systemImage: "play.fill").font(.title2)
                }
                .accessibilityIdentifier("resumeButton")
            }
        }
    }

    @ViewBuilder private func hintBar(_ s: Binding<GameSession>) -> some View {
        if let diagnosis, !s.wrappedValue.isPaused {
            HintBar(diagnosis: diagnosis, level: hintLevel, nudgeLevels: nudgeLevels,
                    cages: s.wrappedValue.puzzle.cages, answer: mistakeCell.map { s.wrappedValue.puzzle.solution[$0] },
                    onMore: { escalateHint(s) },
                    onSpotlight: { escalateHint(s) },
                    onLesson: {
                        logHint("lesson", s)
                        showLesson = true
                    },
                    onAutoCandidates: {
                        s.wrappedValue.setAutoCandidates(true)
                        changed(s.wrappedValue)
                        startHint(s)   // re-diagnose now that every candidate is shown
                    },
                    onClose: { self.diagnosis = nil; hintLevel = 0 },
                    onFix: {
                        guard case .mistake(let cell, let kind) = diagnosis else { return }
                        if kind == .wrongDigit { s.wrappedValue.eraseMistake(cell) } else { s.wrappedValue.restoreAnswerMark(cell) }
                        changed(s.wrappedValue)
                    },
                    onPencil: s.wrappedValue.offersPencil(diagnosis) ? {
                        guard let step = hintStep else { return }
                        s.wrappedValue.showMe(step)
                        self.diagnosis = nil
                        hintLevel = 0
                        changed(s.wrappedValue)
                    } : nil)
        }
    }

    private var mistakeCell: Int? {
        if case .mistake(let cell, _) = diagnosis { return cell }
        return nil
    }

    private func controls(_ s: Binding<GameSession>, _ arrangement: ControlsArrangement) -> some View {
        ControlsView(session: s, settings: model.settings, onChange: { changed(s.wrappedValue) }, showCageHelper: $showCageHelper,
                     colorMode: $colorMode, activeColor: $activeColor,
                     onHint: {
                         // Each tap escalates: technique → digit → place → spotlight → lesson,
                         // or for a mistake: what's wrong → which box → which cell (→ which digit).
                         if hintStep != nil {
                             if hintLevel <= nudgeLevels { escalateHint(s) } else { logHint("lesson", s); showLesson = true }
                             return
                         }
                         if diagnosis?.isMistake == true && hintLevel < nudgeLevels {
                             escalateHint(s)
                             return
                         }
                         startHint(s)
                     },
                     arrangement: arrangement, scale: regular ? 1.3 : 1,
                     shortcutsEnabled: !(showLesson || showCageHelper || showCompletion))
            .disabled(s.wrappedValue.isPaused)
    }

    /// Hardware keyboard: arrows, 1–9, Delete, Space. ⌘ shortcuts are left to the buttons.
    private func handleKey(_ press: KeyPress, _ s: Binding<GameSession>) -> KeyPress.Result {
        guard !s.wrappedValue.isPaused, !s.wrappedValue.isComplete, !press.modifiers.contains(.command) else { return .ignored }
        let key: GameKey
        switch press.key {
        case .upArrow: key = .up
        case .downArrow: key = .down
        case .leftArrow: key = .left
        case .rightArrow: key = .right
        case .delete, .deleteForward: key = .delete
        default: key = .text(press.characters)
        }
        guard let action = KeyCommand.action(for: key) else { return .ignored }
        switch action {
        case .move(let rows, let columns):
            s.wrappedValue.moveSelection(rows: rows, columns: columns)
        case .digit(let d):
            s.wrappedValue.input(d, settings: model.settings)
            changed(s.wrappedValue)
        case .erase:
            s.wrappedValue.erase()
            changed(s.wrappedValue)
        case .toggleInputMode:
            s.wrappedValue.inputMode = s.wrappedValue.inputMode == .normal ? .candidate : .normal
        }
        return .handled
    }

    /// Next hint level: a more specific nudge, then the spotlight.
    private func startHint(_ s: Binding<GameSession>) {
        let d = HintEngine.diagnose(s.wrappedValue)
        diagnosis = d
        hintLevel = 1
        loggedLevels = []
        if case .step = d { logHint("nudge", s) }
        if d.isMistake { logHint("nudge", s) }
    }

    private func escalateHint(_ s: Binding<GameSession>) {
        hintLevel += 1
        if case .mistake(let cell, _) = diagnosis {
            // The exact cell is what Check would show, so it counts as a check; naming the missing
            // digit counts as a reveal.
            if hintLevel == HintText.mistakeCellLevel { s.wrappedValue.pointOutMistake(cell) }
            if hintLevel == 4 { s.wrappedValue.revealMissingAnswer(cell) }
            model.update(s.wrappedValue, slot: slot)
        } else if hintLevel <= nudgeLevels {
            logHint("nudge\(hintLevel)", s, counting: "nudge")
        } else {
            logHint("spotlight", s)
        }
    }

    private func logHint(_ level: String, _ s: Binding<GameSession>, counting stat: String? = nil) {
        guard loggedLevels.insert(level).inserted else { return }
        s.wrappedValue.useHint(stat ?? level)
        model.update(s.wrappedValue, slot: slot)
    }

    private func changed(_ s: GameSession) {
        if hintLevel > 0 && !showLesson { diagnosis = nil; hintLevel = 0 }
        if s.isComplete {
            model.finish(s, slot: slot, daily: daily)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showCompletion = true
        } else {
            model.update(s, slot: slot)
            if let cell = s.selected, model.settings.mistakeHighlighting, s.isWrong(cell) {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
