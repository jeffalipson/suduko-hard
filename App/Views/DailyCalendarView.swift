import SwiftUI
import SudokuCore
import SudokuGame

/// Past daily puzzles, a month at a time: which days you solved, your times, and the ones you missed
/// to play now. Catching up doesn't add to the streak, which counts days solved on the day.
struct DailyCalendarView: View {
    @Environment(AppModel.self) private var model
    @State var game: DailyGame
    /// Months back from this one (0 = this month).
    @State private var monthsBack = 0
    @State private var selected: Int?
    @State private var playing: DailyKey?

    private let calendar = Calendar.current

    var body: some View {
        let today = model.today
        let day = selected ?? today
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Picker("Game", selection: $game) {
                    ForEach(DailyGame.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                summary
                month(today: today)
                dayDetail(day, today: today)
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(HomePalette.paper.ignoresSafeArea())
        .navigationTitle("Daily")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $playing) { key in
            if let mode = key.game.mode {
                GameView(key: QueueKey(mode: mode, tier: key.tier), daily: key)
            } else {
                MathdokuGameView(tier: key.tier, daily: key)
            }
        }
    }

    // MARK: Summary

    private var summary: some View {
        let solved = model.dailySolved.keys.compactMap { DailyKey($0) }.filter { $0.game == game }
        return HStack {
            figure("\(model.dailyStreak)", "Streak", id: "calendarStreak")
            figure("\(model.bestDailyStreak)", "Best streak", id: "calendarBestStreak")
            figure("\(solved.filter { !$0.isWeekly }.count)", "Dailies", id: "calendarDailies")
            figure("\(solved.filter(\.isWeekly).count)", "Weeklies", id: "calendarWeeklies")
        }
        .padding(.vertical, 12)
        .background(HomePalette.cell.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
    }

    private func figure(_ value: String, _ label: String, id: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(HomePalette.muted)
        }
        .foregroundStyle(HomePalette.ink)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: Month grid

    /// The first day of the month shown.
    private func monthStart(today: Int) -> Date {
        let now = DailySchedule.date(of: today, calendar: calendar)
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: now))!
        return calendar.date(byAdding: .month, value: -monthsBack, to: first)!
    }

    /// How far back the calendar goes: the month of the first puzzle.
    private func canGoBack(today: Int) -> Bool {
        DailySchedule.day(of: monthStart(today: today), calendar: calendar) > 0
    }

    private func month(today: Int) -> some View {
        let start = monthStart(today: today)
        let firstDay = DailySchedule.day(of: start, calendar: calendar)
        let length = calendar.range(of: .day, in: .month, for: start)!.count
        // Columns run Monday to Sunday, like the weeks of the weekly puzzle.
        let lead = (calendar.component(.weekday, from: start) + 5) % 7
        let cells: [Int?] = Array(repeating: nil, count: lead) + (0..<length).map { firstDay + $0 }
        return VStack(spacing: 10) {
            HStack {
                Button { monthsBack += 1 } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 32) }
                    .disabled(!canGoBack(today: today))
                    .opacity(canGoBack(today: today) ? 1 : 0.25)
                    .accessibilityLabel("Previous month")
                    .accessibilityIdentifier("previousMonth")
                Spacer()
                Text(start.formatted(.dateTime.month(.wide).year()))
                    .font(.system(.headline, design: .rounded))
                    .accessibilityIdentifier("calendarMonth")
                Spacer()
                Button { monthsBack -= 1 } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 32) }
                    .disabled(monthsBack == 0)
                    .opacity(monthsBack == 0 ? 0.25 : 1)
                    .accessibilityLabel("Next month")
                    .accessibilityIdentifier("nextMonth")
            }
            .font(.headline)
            .foregroundStyle(HomePalette.ink)

            let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(["M", "T", "W", "T", "F", "S", "S"].indices, id: \.self) { i in
                    Text(["M", "T", "W", "T", "F", "S", "S"][i]).font(.caption2.weight(.semibold)).foregroundStyle(HomePalette.muted)
                }
                ForEach(cells.indices, id: \.self) { i in
                    if let day = cells[i] { dayCell(day, today: today) } else { Color.clear.frame(height: 44) }
                }
            }
        }
    }

    private func dayCell(_ day: Int, today: Int) -> some View {
        let keys = model.dailyKeys(game, day: day)
        let solved = keys.filter(model.isSolved).count
        let open = day <= today && day >= 0
        let isSelected = day == (selected ?? today)
        let date = DailySchedule.date(of: day, calendar: calendar)
        return Button { selected = day } label: {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(.subheadline, design: .rounded).weight(day == today ? .bold : .regular).monospacedDigit())
                HStack(spacing: 2) {
                    ForEach(keys.indices, id: \.self) { i in
                        Circle()
                            .fill(model.isSolved(keys[i]) ? HomePalette.signal : HomePalette.muted.opacity(open ? 0.3 : 0))
                            .frame(width: 5, height: 5)
                    }
                }
            }
            .foregroundStyle(open ? HomePalette.ink : HomePalette.muted.opacity(0.5))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? HomePalette.cell : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if day == today { RoundedRectangle(cornerRadius: 10).strokeBorder(HomePalette.signal, lineWidth: 1.5) }
            }
        }
        .buttonStyle(.plain)
        .disabled(!open)
        .accessibilityLabel("\(date.formatted(.dateTime.month(.wide).day())), \(solved) of 3 solved")
        .accessibilityIdentifier("calendarDay-\(day)")
    }

    // MARK: Selected day

    private func dayDetail(_ day: Int, today: Int) -> some View {
        let date = DailySchedule.date(of: day, calendar: calendar)
        let weekly = model.weeklyKey(game, day: day)
        return VStack(alignment: .leading, spacing: 8) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(.system(.headline, design: .rounded))
                .foregroundStyle(HomePalette.ink)
            ForEach(model.dailyKeys(game, day: day), id: \.self) { key in row(key, title: key.tier.name.capitalized, today: today) }
            Text("Week of \(DailySchedule.date(of: weekly.day, calendar: calendar).formatted(.dateTime.day().month(.abbreviated)))")
                .font(.subheadline).foregroundStyle(HomePalette.muted)
                .padding(.top, 6)
            row(weekly, title: "Weekly \(weekly.tier.name.capitalized)", today: today)
        }
    }

    private func row(_ key: DailyKey, title: String, today: Int) -> some View {
        let solved = model.solveTime(key)
        let inProgress = model.dailyElapsed(key)
        return HStack {
            Text(title).font(.system(.body, design: .rounded).weight(.semibold))
            Spacer()
            if let solved {
                Label(GameView.clock(solved), systemImage: "checkmark").foregroundStyle(HomePalette.muted)
                if let on = model.dailySolvedOn[key.id], on > key.lastDay + 1 {
                    Text("late").font(.caption).foregroundStyle(HomePalette.muted)
                }
            } else if model.isAvailable(key) {
                Button {
                    if model.prepareDaily(key) { playing = key }
                } label: {
                    Text(inProgress.map { "Resume \(GameView.clock($0))" } ?? "Play")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(HomePalette.paper)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(inProgress == nil ? HomePalette.ink : HomePalette.signal, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calendarPlay-\(key.isWeekly ? "weekly" : key.tier.name)")
            } else {
                Text("Not out yet").foregroundStyle(HomePalette.muted)
            }
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(HomePalette.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(HomePalette.cell.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendarRow-\(key.isWeekly ? "weekly" : key.tier.name)")
    }
}
