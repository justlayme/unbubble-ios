import SwiftUI

/// The days of a chat on a calendar, brighter the more was said, to go to any of them.
struct CalendarView: View {
    let days: ChatDays
    let at: ChatDays.Day?
    /// Where the bookmarked messages are.
    let bookmarks: [Int]
    let pick: (ChatDays.Day) -> Void
    @State private var months: [ChatDays.Month] = []
    @State private var marked: Set<Int> = []
    @State private var scroll = ScrollPosition(idType: Date.self)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Note("The brighter a day, the more messages it has. A small square marks a bookmark.")
                    LazyVStack(alignment: .leading, spacing: 28) {
                        ForEach(months) { month in
                            if textSize.isAccessibilitySize { MonthList(month: month, marked: marked, pick: take) }
                            else { MonthGrid(month: month, busiest: days.busiest, now: at?.id, marked: marked, calendar: days.calendar, pick: take) }
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(maxWidth: 480, alignment: .leading)
                .padding(22)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition($scroll)
            .background(Theme.ground.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .navigationTitle("Go to a day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if years.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu("Year") { ForEach(years, id: \.month) { year in Button(year.name) { scroll.scrollTo(id: year.month, anchor: .top) } } }.accessibilityIdentifier("calendar-year")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            let days = days, bookmarks = bookmarks
            (months, marked) = await Task.detached(priority: .userInitiated) { (days.months(), Set(bookmarks.compactMap { days.day(of: $0)?.id })) }.value
            guard let at, let month = months.last(where: { $0.start <= at.start }) else { return }
            // Its place is known once the months are there.
            try? await Task.sleep(for: .milliseconds(30))
            scroll.scrollTo(id: month.id, anchor: .center)
        }
    }

    /// The first month there is of each year.
    private var years: [(name: String, month: Date)] {
        var years: [(name: String, month: Date)] = []
        for month in months {
            let name = String(days.calendar.component(.year, from: month.start))
            if years.last?.name != name { years.append((name, month.start)) }
        }
        return years
    }

    private func take(_ day: ChatDays.Day) {
        pick(day)
        dismiss()
    }
}

private struct MonthGrid: View {
    let month: ChatDays.Month
    let busiest: Int
    let now: Int?
    let marked: Set<Int>
    let calendar: Calendar
    let pick: (ChatDays.Day) -> Void

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), names = calendar.veryShortStandaloneWeekdaySymbols
        VStack(alignment: .leading, spacing: 10) {
            MonthName(month: month)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<7, id: \.self) { place in
                    Text(names[(place + calendar.firstWeekday - 1) % 7]).font(.caption2.weight(.semibold)).foregroundStyle(Theme.dim).accessibilityHidden(true)
                }
                // Ids of their own: the days of the month are 1 to 31.
                ForEach(-month.blanks..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(month.days) { cell in DayCell(cell: cell, busiest: busiest, isNow: cell.day?.id == now && now != nil, isMarked: cell.day.map { marked.contains($0.id) } ?? false, pick: pick) }
            }
        }
    }
}

private struct MonthName: View {
    let month: ChatDays.Month

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(month.start.formatted(.dateTime.month(.wide).year())).font(.headline)
            Text(month.count == 0 ? "No messages" : month.count == 1 ? "1 message" : "\(month.count.formatted()) messages").font(.footnote).foregroundStyle(Theme.soft)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct DayCell: View {
    let cell: ChatDays.Month.Cell
    let busiest: Int
    let isNow: Bool
    let isMarked: Bool
    let pick: (ChatDays.Day) -> Void

    /// Six shades, with none between the ones a light and a dark number can be read on.
    private static let shades = [0.10, 0.22, 0.36, 0.62, 0.80, 1.0]

    var body: some View {
        if let day = cell.day {
            let share = busiest > 0 ? (Double(day.count) / Double(busiest)).squareRoot() : 0, step = min(5, Int(share * 6))
            Button { pick(day) } label: {
                Text(cell.number.formatted(.number.grouping(.never))).font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(step > 2 ? Theme.ground : Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.ink.opacity(Self.shades[step]))
                    .overlay { if isNow { Rectangle().strokeBorder(Theme.signal, lineWidth: 2.5) } }
                    .overlay(alignment: .topTrailing) { if isMarked { Rectangle().fill(Theme.signal).frame(width: 8, height: 8).padding(1.5).background(Theme.ground).padding(3) } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(Self.words(day, isMarked: isMarked))
            .accessibilityAddTraits(isNow ? .isSelected : [])
            .accessibilityIdentifier("day")
        } else {
            Text(cell.number.formatted(.number.grouping(.never))).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, minHeight: 44).accessibilityHidden(true)
        }
    }

    static func words(_ day: ChatDays.Day, isMarked: Bool) -> String {
        "\(day.start.formatted(date: .complete, time: .omitted)), \(day.count == 1 ? "1 message" : "\(day.count.formatted()) messages")\(isMarked ? ", bookmarked" : "")"
    }
}

/// At the largest text sizes, where seven numbers don't fit beside each other: the days there is
/// something on, one under the other.
private struct MonthList: View {
    let month: ChatDays.Month
    let marked: Set<Int>
    let pick: (ChatDays.Day) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MonthName(month: month).padding(.bottom, 8)
            ForEach(month.days.compactMap(\.day)) { day in
                Button { pick(day) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        if marked.contains(day.id) { SmallLabel(text: "Bookmarked", color: Theme.signal) }
                        Text(day.start.formatted(.dateTime.weekday(.wide).day()))
                        Text(day.count == 1 ? "1 message" : "\(day.count.formatted()) messages").font(.footnote).foregroundStyle(Theme.soft)
                    }
                }
                .buttonStyle(ActionRowStyle())
                .accessibilityLabel(DayCell.words(day, isMarked: marked.contains(day.id)))
                .accessibilityIdentifier("day")
            }
        }
    }
}
