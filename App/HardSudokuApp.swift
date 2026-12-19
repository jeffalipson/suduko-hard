import SwiftUI
import SudokuGame

@main
struct HardSudokuApp: App {
    @State private var model: AppModel

    init() {
        // Each UI test starts clean, unless it relaunches to check what was saved (-keepState).
        if AppModel.isUITest && !ProcessInfo.processInfo.arguments.contains("-keepState") {
            try? FileManager.default.removeItem(at: Persistence.url)
        }
        _model = State(initialValue: AppModel())
    }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(model)
                .preferredColorScheme(model.settings.appearance.colorScheme)
                .modelContainer(model.container)
                .task { await model.refillLoop() }
                .task { await model.refillMath() }
        }
        .onChange(of: phase) { _, new in
            if new == .background { model.save(); model.scheduleBackgroundRefill() }
            if new == .active { Task { await model.refillLoop() }; Task { await model.refillMath() } }
        }
    }
}

extension Appearance {
    /// nil follows the system setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
